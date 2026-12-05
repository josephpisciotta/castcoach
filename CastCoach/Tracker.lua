-- Tracker: turns the player's spellcast events into per-fight stats.
--
-- A "segment" is one fight. Casting out of combat opens a provisional segment
-- so the opening cast of a pull (which starts before combat does) is counted;
-- provisional segments that never reach combat are thrown away.

local _, ns = ...

local Stats, Spells = ns.Stats, ns.Spells
local GetTime = GetTime

local Tracker = {}
ns.Tracker = Tracker

Tracker.session = Stats.NewBucket()
Tracker.last = nil
Tracker.lastId = nil

local PROVISIONAL_GRACE = 4   -- seconds an out-of-combat cast stays attachable to a pull
local MIN_FIGHT = 4           -- fights shorter than this are not recorded
local GAP_THRESHOLD = 1.5     -- idle stretches at least this long count as a "gap"
local HISTORY_MAX = 60
local MANA = 0                -- Enum.PowerType.Mana

local seg                     -- current segment (provisional or in combat)
local cur                     -- cast or channel in flight
local inCombat = false
local moving = false
local lastMoveStart = -100
local sent = {}               -- castGUID -> time the client sent the cast
local sentSpell = {}          -- spellID -> time
local sentCount = 0
local glow = {}               -- spell name -> active proc highlight
local lastError, lastFail
local lastInstant
local offGCDEvidence = {}
local autoRepeatSince
local segCounter = 0
local lifetime

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function readMana()
	local cur_, max_ = ns.num(UnitPower("player", MANA)), ns.num(UnitPowerMax("player", MANA))
	if cur_ and max_ and max_ > 0 then return cur_ / max_ end
	return nil
end

local function newSegment(now, provisional)
	segCounter = segCounter + 1
	local s = {
		id = segCounter,
		start = now,
		provisional = provisional,
		bucket = Stats.NewBucket(),
		busyUntil = now,
		lastActivity = now,
		moves = {},
	}
	if moving then s.moveSince = now end
	if provisional then s.manaStart = readMana() end
	return s
end

-- Seconds of [a, b] the player spent moving.
local function movingOverlap(s, a, b)
	local total = 0
	for i = 1, #s.moves do
		local m = s.moves[i]
		local lo, hi = math.max(a, m[1]), math.min(b, m[2])
		if hi > lo then total = total + (hi - lo) end
	end
	if s.moveSince then
		local lo = math.max(a, s.moveSince)
		if b > lo then total = total + (b - lo) end
	end
	return total
end

local function noteGap(s, a, b)
	local gap = b - a
	if gap <= 0 then return end
	local B = s.bucket
	if gap >= GAP_THRESHOLD then B.idleGaps = B.idleGaps + 1 end
	if gap > B.longestGap then B.longestGap = gap end
	if gap > 0.3 then B.idleMoving = B.idleMoving + movingOverlap(s, a, b) end
end

-- Adds [a, b] to the running union of "busy" time for the segment.
local function addBusy(s, a, b)
	if b <= a then return end
	local B = s.bucket
	if a > s.busyUntil then
		noteGap(s, s.busyUntil, a)
		B.busy = B.busy + (b - a)
		s.busyUntil = b
	elseif b > s.busyUntil then
		B.busy = B.busy + (b - s.busyUntil)
		s.busyUntil = b
	end
end

local function ensureSegment(now)
	if seg and seg.provisional and not inCombat and (now - seg.lastActivity) > PROVISIONAL_GRACE then
		seg = nil
	end
	if not seg then seg = newSegment(now, not inCombat) end
	seg.lastActivity = now
	return seg
end

-- Cast GUIDs are the precise match; the spell ID is the fallback. (Rejected
-- key-presses during a cast only raise FAILED, which is matched strictly.)
local function sameCast(c, castGUID, spellID)
	if c.guid and ns.usable(castGUID) and castGUID == c.guid then return true end
	return ns.usable(spellID) and spellID == c.spellID
end

local function isEnemy(by)
	if not ns.usable(by) or type(by) ~= "string" or by == "" then return false end
	return ns.playerGUID ~= nil and by ~= ns.playerGUID
end

local function playerInitiated(castGUID, spellID, name, now)
	if ns.usable(castGUID) and sent[castGUID] then return true end
	local t = sentSpell[spellID]
	if t and (now - t) < 2 then return true end
	if Spells.KnownID(spellID) then return true end
	local entry = Spells.Known(name)
	return entry ~= nil and not entry.passive
end

local function classData()
	return ns.Advisor and ns.Advisor:ClassData() or nil
end

---------------------------------------------------------------------------
-- Proc highlights (the game's own "this is glowing" signal)
---------------------------------------------------------------------------
local function consumeGlow(name, now)
	local g = glow[name]
	if g and not g.used then
		g.used = true
		if g.bucket then
			local p = Stats.Proc(g.bucket, name, g.id)
			p.used = p.used + 1
			p.react = p.react + (now - g.t)
		end
	end
end

---------------------------------------------------------------------------
-- Resolving a cast in flight
---------------------------------------------------------------------------
local function completeCast(c, now)
	cur = nil
	local s = c.seg
	local B = s.bucket
	local sp = Stats.Spell(B, c.name, c.spellID)
	sp.casts = sp.casts + 1
	sp.completed = sp.completed + 1
	sp.castTime = sp.castTime + (now - c.t0)
	B.casts = B.casts + 1
	B.completed = B.completed + 1
	addBusy(s, c.t0, now)
	s.lastActivity = now
	s.armed = nil
	consumeGlow(c.name, now)
	ns:Fire("CAST_EVENT", "success", c.name)
end

local function cancelCast(c, t, by)
	cur = nil
	local s = c.seg
	local B = s.bucket
	local sp = Stats.Spell(B, c.name, c.spellID)
	local lost = math.max(0, t - c.t0)
	addBusy(s, c.t0, t)
	s.lastActivity = t

	if isEnemy(by) then
		B.interrupts = B.interrupts + 1
		B.interruptLost = B.interruptLost + lost
		sp.interrupts = sp.interrupts + 1
		ns:Fire("CAST_EVENT", "interrupt", c.name)
	else
		local moved = moving or (t - lastMoveStart) < 0.4
		B.cancels = B.cancels + 1
		B.cancelLost = B.cancelLost + lost
		sp.cancels = sp.cancels + 1
		sp.cancelLost = sp.cancelLost + lost
		if moved then B.moveCancels = B.moveCancels + 1 end
		s.lastCancel = { t = t, lost = lost, name = c.name, moved = moved }
		ns:Fire("CAST_EVENT", "cancel", c.name)
	end
end

local function endChannel(c, now, by)
	cur = nil
	local s = c.seg
	local B = s.bucket
	local sp = Stats.Spell(B, c.name, c.spellID)
	sp.castTime = sp.castTime + (now - c.t0)
	addBusy(s, c.t0, now)
	s.lastActivity = now

	local remaining = c.endT - now
	if remaining > 0.4 then
		if isEnemy(by) then
			B.interrupts = B.interrupts + 1
			B.interruptLost = B.interruptLost + remaining
			sp.interrupts = sp.interrupts + 1
		else
			B.clipped = B.clipped + 1
			B.clipLost = B.clipLost + remaining
			sp.clipped = sp.clipped + 1
			s.lastClip = { t = now, lost = remaining, name = c.name }
		end
	end
end

-- Settles whatever is still in flight before something new begins.
local function resolvePending(now)
	if not cur then return end
	if cur.kind == "channel" then
		endChannel(cur, now, nil)
	else
		cancelCast(cur, cur.stopT or now, nil)
	end
end

---------------------------------------------------------------------------
-- Segment lifecycle
---------------------------------------------------------------------------
local function amendAll(fn)
	if Tracker.last then fn(Tracker.last) end
	fn(Tracker.session)
	if lifetime then fn(lifetime) end
end

-- Applies fn to every bucket the given fight was merged into. Used for data
-- that only becomes readable a moment after combat ends.
function Tracker:Amend(fightId, fn)
	if self.lastId ~= fightId then return false end
	amendAll(fn)
	ns:Fire("STATS_UPDATED")
	return true
end

local function recordMana(fightId, fraction)
	Tracker:Amend(fightId, function(b)
		b.manaEndSum = b.manaEndSum + fraction
		b.manaEndN = b.manaEndN + 1
		if fraction < 0.15 then b.manaLowEnds = b.manaLowEnds + 1 end
	end)
end

local function finalize(s, now)
	local B = s.bucket

	if s.moveSince then
		s.moves[#s.moves + 1] = { s.moveSince, now }
		s.moveSince = nil
	end

	-- A cast that stopped in the last second of the fight was almost
	-- certainly cut short by the target dying, not by the player.
	local lc = s.lastCancel
	if lc and (now - lc.t) <= 1 and not lc.moved then
		local sp = Stats.Spell(B, lc.name)
		B.cancels = B.cancels - 1
		B.cancelLost = B.cancelLost - lc.lost
		sp.cancels = sp.cancels - 1
		sp.cancelLost = sp.cancelLost - lc.lost
		B.aborted = B.aborted + 1
	end
	local clip = s.lastClip
	if clip and (now - clip.t) <= 1 then
		local sp = Stats.Spell(B, clip.name)
		B.clipped = B.clipped - 1
		B.clipLost = B.clipLost - clip.lost
		sp.clipped = sp.clipped - 1
	end

	if cur and cur.seg == s then
		B.aborted = B.aborted + 1
		addBusy(s, cur.t0, now)
		cur = nil
	end

	if autoRepeatSince then
		B.wandTime = B.wandTime + (now - math.max(autoRepeatSince, s.start))
		autoRepeatSince = nil
	end

	local duration = now - s.start
	if s.busyUntil > now then
		B.busy = B.busy - (s.busyUntil - now)
	else
		noteGap(s, s.busyUntil, now)
	end
	B.busy = ns.clamp(B.busy, 0, math.max(duration, 0))
	B.duration = duration
	B.fights = 1
	B.moveTime = movingOverlap(s, s.start, now)

	if duration < MIN_FIGHT or (B.casts == 0 and B.started == 0) then return end

	Stats.Merge(Tracker.session, B)
	if lifetime then Stats.Merge(lifetime, B) end
	Tracker.last = B
	Tracker.lastId = s.id

	if ns.char then
		local history = ns.char.history
		local talents = ns.Talents and ns.Talents:Get()
		history[#history + 1] = Stats.Summary(B, talents and talents.signature or "")
		while #history > HISTORY_MAX do table.remove(history, 1) end
	end

	Spells.LearnCooldowns(B)

	-- Mana is readable again once combat restrictions lift.
	local id = s.id
	local mana = readMana()
	if mana then
		recordMana(id, mana)
	else
		C_Timer.After(0.5, function()
			local later = readMana()
			if later then recordMana(id, later) end
		end)
	end

	ns:Fire("FIGHT_END", B, id)
	ns:Fire("STATS_UPDATED")
end

ns:On("PLAYER_REGEN_DISABLED", function()
	local now = GetTime()
	local manaNow = readMana()
	inCombat = true
	local attach = seg and seg.provisional
		and ((cur and cur.seg == seg) or (now - seg.lastActivity) <= PROVISIONAL_GRACE)
	if attach then
		seg.provisional = false
	else
		if cur then cur = nil end
		seg = newSegment(now, false)
		seg.manaStart = manaNow
	end
	seg.combatStart = now
	ns:Fire("COMBAT_START")
end)

ns:On("PLAYER_REGEN_ENABLED", function()
	local now = GetTime()
	inCombat = false
	local s = seg
	seg = nil
	if s and not s.provisional then finalize(s, now) end
	if cur and cur.seg == s then cur = nil end
	ns:Fire("COMBAT_END")
end)

---------------------------------------------------------------------------
-- Spellcast events (registered for the player only)
---------------------------------------------------------------------------
ns:On("UNIT_SPELLCAST_SENT", function(_, _, castGUID, spellID)
	local now = GetTime()
	if ns.usable(castGUID) then
		sent[castGUID] = now
		sentCount = sentCount + 1
		if sentCount > 60 then
			for guid, t in pairs(sent) do
				if (now - t) > 15 then sent[guid] = nil end
			end
			sentCount = 0
		end
	end
	if ns.usable(spellID) then sentSpell[spellID] = now end
end, "player")

ns:On("UNIT_SPELLCAST_START", function(_, castGUID, spellID)
	if not ns.usable(spellID) then return end
	local name = Spells.Name(spellID)
	if not name then return end

	local _, _, _, startMs, endMs, isTradeskill = UnitCastingInfo("player")
	if ns.usable(isTradeskill) and isTradeskill == true then return end

	local now = GetTime()
	resolvePending(now)
	local s = ensureSegment(now)

	startMs, endMs = ns.num(startMs), ns.num(endMs)
	local expected
	if startMs and endMs and endMs > startMs then expected = (endMs - startMs) / 1000 end
	expected = expected or Spells.BaseCastTime(spellID) or 0

	cur = {
		kind = "cast",
		spellID = spellID,
		name = name,
		guid = ns.usable(castGUID) and castGUID or nil,
		t0 = now,
		endT = now + expected,
		seg = s,
	}

	local B = s.bucket
	local sp = Stats.Spell(B, name, spellID)
	B.started = B.started + 1
	sp.started = sp.started + 1

	local gcd = Spells.GCD(name, spellID)
	if gcd > 0 then addBusy(s, now, now + gcd) end
	lastInstant = nil
	ns:Fire("CAST_EVENT", "start", name)
end, "player")

ns:On("UNIT_SPELLCAST_DELAYED", function(_, castGUID, spellID)
	if not (cur and cur.kind == "cast" and sameCast(cur, castGUID, spellID)) then return end
	local B = cur.seg.bucket
	local sp = Stats.Spell(B, cur.name, cur.spellID)
	B.pushbacks = B.pushbacks + 1
	sp.pushbacks = sp.pushbacks + 1
	local _, _, _, _, endMs = UnitCastingInfo("player")
	endMs = ns.num(endMs)
	if endMs then
		local newEnd = endMs / 1000
		if newEnd > cur.endT then
			B.pushbackLost = B.pushbackLost + (newEnd - cur.endT)
			cur.endT = newEnd
		end
	end
end, "player")

ns:On("UNIT_SPELLCAST_STOP", function(_, castGUID, spellID)
	if not (cur and cur.kind == "cast" and not cur.stopT and sameCast(cur, castGUID, spellID)) then return end
	-- STOP fires for finished and abandoned casts alike. Give SUCCEEDED or
	-- INTERRUPTED a moment to say which it was; silence means a cancel.
	local ref = cur
	ref.stopT = GetTime()
	C_Timer.After(0.2, function()
		if cur == ref then cancelCast(ref, ref.stopT, nil) end
	end)
end, "player")

ns:On("UNIT_SPELLCAST_INTERRUPTED", function(_, castGUID, spellID, interruptedBy)
	if not (cur and cur.kind == "cast" and sameCast(cur, castGUID, spellID)) then return end
	cancelCast(cur, cur.stopT or GetTime(), interruptedBy)
end, "player")

ns:On("UNIT_SPELLCAST_SUCCEEDED", function(_, castGUID, spellID)
	if not ns.usable(spellID) then return end
	local name = Spells.Name(spellID)
	if not name then return end
	local now = GetTime()

	if cur and cur.kind == "cast" and sameCast(cur, castGUID, spellID) then
		completeCast(cur, now)
		return
	end
	if cur and cur.kind == "channel" and cur.name == name then return end

	if Spells.IsAutoRepeat(spellID) then
		if seg and not seg.provisional then
			seg.bucket.wandShots = seg.bucket.wandShots + 1
		end
		return
	end

	if not playerInitiated(castGUID, spellID, name, now) then return end

	local s = ensureSegment(now)
	local B = s.bucket
	local sp = Stats.Spell(B, name, spellID)
	sp.casts = sp.casts + 1
	sp.instants = sp.instants + 1
	B.casts = B.casts + 1
	B.instants = B.instants + 1

	local gcd = Spells.GCD(name, spellID)

	-- Without GetSpellBaseCooldown we infer off-GCD spells: anything that
	-- fires inside the previous instant's global cooldown cannot be on it.
	local li = lastInstant
	if gcd > 0 and li and li.name ~= name and li.gcd > 0 and (now - li.t) < 0.6 * li.gcd
		and type(GetSpellBaseCooldown) ~= "function" then
		offGCDEvidence[name] = (offGCDEvidence[name] or 0) + 1
		if offGCDEvidence[name] >= 2 then
			Spells.LearnOffGCD(name)
			gcd = 0
		end
	end

	if gcd > 0 then addBusy(s, now, now + gcd) end
	lastInstant = { name = name, t = now, seg = s, gcd = gcd }
	consumeGlow(name, now)

	-- "Next spell is instant" buffs (Presence of Mind and friends): remember
	-- what the buff was spent on.
	local data = classData()
	local lname = string.lower(name)
	if s.armed and (now - s.armed.t) <= 30 and lname ~= s.armed.key then
		local normallyCast = (Spells.BaseCastTime(spellID) or 0) > 0
			or (lifetime and lifetime.spells[name] and lifetime.spells[name].started > 0)
			or (data and data.castTimeSpells and data.castTimeSpells[lname])
		if normallyCast then
			local pair = B.pairings[s.armed.buff]
			if not pair then
				pair = {}
				B.pairings[s.armed.buff] = pair
			end
			pair[name] = (pair[name] or 0) + 1
			s.armed = nil
		end
	end
	if data and data.empowerNext and data.empowerNext[lname] then
		s.armed = { buff = name, key = lname, t = now }
	end

	ns:Fire("CAST_EVENT", "instant", name)
end, "player")

ns:On("UNIT_SPELLCAST_FAILED", function(_, castGUID, spellID)
	if not ns.usable(spellID) then return end
	local name = Spells.Name(spellID)
	if not name then return end
	local now = GetTime()

	-- The cast in flight itself failed (out of range or sight as it finished).
	if cur and cur.kind == "cast" and cur.guid and ns.usable(castGUID) and castGUID == cur.guid then
		cancelCast(cur, cur.stopT or now, nil)
		return
	end

	local s = seg
	if not s or s.provisional then return end
	if not playerInitiated(castGUID, spellID, name, now) then return end

	local B = s.bucket
	local sp = Stats.Spell(B, name, spellID)
	local reason = "other"
	if lastError and (now - lastError.t) <= 0.2 then
		reason = lastError.reason
		lastError = nil
	end
	B.fails = B.fails + 1
	sp.fails = sp.fails + 1
	B.failReasons[reason] = (B.failReasons[reason] or 0) + 1
	lastFail = { t = now, bucket = B, reason = reason }
end, "player")

ns:On("UNIT_SPELLCAST_CHANNEL_START", function(_, castGUID, spellID)
	if not ns.usable(spellID) then return end
	local name = Spells.Name(spellID)
	if not name then return end

	local _, _, _, startMs, endMs, isTradeskill = UnitChannelInfo("player")
	if ns.usable(isTradeskill) and isTradeskill == true then return end

	local now = GetTime()
	resolvePending(now)

	-- SUCCEEDED can arrive just before CHANNEL_START; do not count it twice.
	local li = lastInstant
	if li and li.name == name and (now - li.t) < 0.5 then
		local lb = li.seg.bucket
		local lsp = Stats.Spell(lb, name, spellID)
		lsp.casts = lsp.casts - 1
		lsp.instants = lsp.instants - 1
		lb.casts = lb.casts - 1
		lb.instants = lb.instants - 1
	end
	lastInstant = nil

	local s = ensureSegment(now)
	startMs, endMs = ns.num(startMs), ns.num(endMs)
	local expected
	if startMs and endMs and endMs > startMs then expected = (endMs - startMs) / 1000 end
	expected = expected or 0

	cur = {
		kind = "channel",
		spellID = spellID,
		name = name,
		guid = ns.usable(castGUID) and castGUID or nil,
		t0 = now,
		endT = now + expected,
		seg = s,
	}

	local B = s.bucket
	local sp = Stats.Spell(B, name, spellID)
	B.casts = B.casts + 1
	B.channels = B.channels + 1
	sp.casts = sp.casts + 1
	sp.channels = sp.channels + 1

	local gcd = Spells.GCD(name, spellID)
	if gcd > 0 then addBusy(s, now, now + gcd) end
	consumeGlow(name, now)
	ns:Fire("CAST_EVENT", "channel", name)
end, "player")

ns:On("UNIT_SPELLCAST_CHANNEL_UPDATE", function()
	if not (cur and cur.kind == "channel") then return end
	local _, _, _, _, endMs = UnitChannelInfo("player")
	endMs = ns.num(endMs)
	if not endMs then return end
	local newEnd = endMs / 1000
	if newEnd < cur.endT - 0.05 then
		local B = cur.seg.bucket
		B.pushbacks = B.pushbacks + 1
		B.pushbackLost = B.pushbackLost + (cur.endT - newEnd)
		Stats.Spell(B, cur.name, cur.spellID).pushbacks = Stats.Spell(B, cur.name, cur.spellID).pushbacks + 1
	end
	cur.endT = newEnd
end, "player")

ns:On("UNIT_SPELLCAST_CHANNEL_STOP", function(_, _, _, interruptedBy)
	if not (cur and cur.kind == "channel") then return end
	endChannel(cur, GetTime(), interruptedBy)
end, "player")

---------------------------------------------------------------------------
-- Why a cast was rejected
---------------------------------------------------------------------------
local GLOBAL_REASONS = {
	SPELL_FAILED_MOVING = "moving",
	SPELL_FAILED_LINE_OF_SIGHT = "los",
	SPELL_FAILED_OUT_OF_RANGE = "range",
	ERR_OUT_OF_RANGE = "range",
	ERR_SPELL_OUT_OF_RANGE = "range",
	SPELL_FAILED_SPELL_IN_PROGRESS = "busy",
	SPELL_FAILED_NOT_READY = "cooldown",
	ERR_SPELL_COOLDOWN = "cooldown",
	ERR_ABILITY_COOLDOWN = "cooldown",
	SPELL_FAILED_NO_POWER = "resource",
	ERR_OUT_OF_MANA = "resource",
	ERR_OUT_OF_RAGE = "resource",
	ERR_OUT_OF_ENERGY = "resource",
	ERR_OUT_OF_FOCUS = "resource",
	SPELL_FAILED_UNIT_NOT_INFRONT = "facing",
	SPELL_FAILED_NOT_INFRONT = "facing",
	ERR_BADATTACKFACING = "facing",
	SPELL_FAILED_BAD_TARGETS = "target",
	SPELL_FAILED_TARGETS_DEAD = "target",
	ERR_GENERIC_NO_TARGET = "target",
	SPELL_FAILED_SILENCED = "control",
	SPELL_FAILED_STUNNED = "control",
	SPELL_FAILED_PACIFIED = "control",
	SPELL_FAILED_FLEEING = "control",
	SPELL_FAILED_CONFUSED = "control",
}

local KEYWORDS = {
	{ "IN.PROGRESS", "busy" },
	{ "NOT YET RECOVERED", "cooldown" },
	{ "NOT.READY", "cooldown" },
	{ "COOLDOWN", "cooldown" },
	{ "LINE.OF.SIGHT", "los" },
	{ "OUT.OF.RANGE", "range" },
	{ "TOO FAR", "range" },
	{ "OUT_OF_MANA", "resource" },
	{ "OUT_OF_RAGE", "resource" },
	{ "OUT_OF_ENERGY", "resource" },
	{ "NO_POWER", "resource" },
	{ "NOT ENOUGH", "resource" },
	{ "MOVING", "moving" },
	{ "FACING", "facing" },
	{ "IN.?FRONT", "facing" },
	{ "NO.TARGET", "target" },
	{ "INVALID.TARGET", "target" },
	{ "BAD_TARGETS", "target" },
	{ "SILENCED", "control" },
	{ "STUNNED", "control" },
}

local reasonByText

local function classifyError(errorType, message)
	message = ns.str(message)
	if not reasonByText then
		reasonByText = {}
		for global, reason in pairs(GLOBAL_REASONS) do
			local text = rawget(_G, global)
			if type(text) == "string" and text ~= "" then reasonByText[text] = reason end
		end
	end
	if message and reasonByText[message] then return reasonByText[message] end

	local id = ns.usable(errorType) and type(GetGameMessageInfo) == "function"
		and ns.str(ns.try(GetGameMessageInfo, errorType)) or nil
	local haystack = string.upper((id or "") .. " " .. (message or ""))
	for i = 1, #KEYWORDS do
		if string.find(haystack, KEYWORDS[i][1]) then return KEYWORDS[i][2] end
	end
	return nil
end

ns:On("UI_ERROR_MESSAGE", function(errorType, message)
	local reason = classifyError(errorType, message)
	if not reason then return end
	local now = GetTime()
	local lf = lastFail
	if lf and lf.reason == "other" and (now - lf.t) <= 0.2 then
		local reasons = lf.bucket.failReasons
		reasons.other = (reasons.other or 1) - 1
		if reasons.other <= 0 then reasons.other = nil end
		reasons[reason] = (reasons[reason] or 0) + 1
		lf.reason = reason
	else
		lastError = { t = now, reason = reason }
	end
end)

---------------------------------------------------------------------------
-- Movement, procs, auto-repeat
---------------------------------------------------------------------------
ns:On("PLAYER_STARTED_MOVING", function()
	local now = GetTime()
	moving = true
	lastMoveStart = now
	if seg and not seg.moveSince then seg.moveSince = now end
end)

ns:On("PLAYER_STOPPED_MOVING", function()
	local now = GetTime()
	moving = false
	if seg and seg.moveSince then
		seg.moves[#seg.moves + 1] = { seg.moveSince, now }
		seg.moveSince = nil
	end
end)

ns:On("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", function(spellID)
	local name = Spells.Name(spellID)
	if not name then return end
	local g = { t = GetTime(), used = false, id = spellID }
	if seg and not seg.provisional then
		g.bucket = seg.bucket
		g.segId = seg.id
		local p = Stats.Proc(seg.bucket, name, spellID)
		p.shown = p.shown + 1
	end
	glow[name] = g
end)

ns:On("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", function(spellID)
	local name = Spells.Name(spellID)
	if not name then return end
	local g = glow[name]
	glow[name] = nil
	if not g or g.used or not g.bucket then return end
	-- Only a proc that visibly sat there and then lapsed mid-fight is a miss.
	if seg and seg.id == g.segId and (GetTime() - g.t) >= 1.5 then
		local p = Stats.Proc(g.bucket, name, g.id)
		p.expired = p.expired + 1
	end
end)

ns:On("START_AUTOREPEAT_SPELL", function()
	autoRepeatSince = GetTime()
end)

ns:On("STOP_AUTOREPEAT_SPELL", function()
	if autoRepeatSince and seg and not seg.provisional then
		local now = GetTime()
		seg.bucket.wandTime = seg.bucket.wandTime + (now - math.max(autoRepeatSince, seg.start))
	end
	autoRepeatSince = nil
end)

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------
local EMPTY = Stats.NewBucket()

-- scope: "last" | "session" | "lifetime"
function Tracker:Bucket(scope)
	if scope == "last" then return self.last or EMPTY end
	if scope == "lifetime" then return lifetime or EMPTY end
	return self.session
end

function Tracker:InCombat()
	return inCombat
end

-- Live numbers for the fight in progress (nil when not fighting).
function Tracker:Live()
	local s = seg
	if not s or s.provisional then return nil end
	local now = GetTime()
	local elapsed = now - s.start
	if elapsed <= 0 then return nil end
	local busy = s.bucket.busy - math.max(0, s.busyUntil - now)
	if cur and cur.seg == s then
		busy = busy + math.max(0, now - math.max(s.busyUntil, cur.t0))
	end
	return {
		elapsed = elapsed,
		uptime = ns.clamp(busy / elapsed, 0, 1),
		casts = s.bucket.casts,
		cancels = s.bucket.cancels,
		casting = cur and cur.name or nil,
		idleFor = (not cur and now > s.busyUntil) and (now - s.busyUntil) or 0,
	}
end

function Tracker:Reset(everything)
	self.session = Stats.NewBucket()
	self.last = nil
	self.lastId = nil
	if everything and ns.char then
		lifetime = Stats.NewBucket()
		ns.char.lifetime = lifetime
		ns.char.history = {}
	end
	ns:Fire("STATS_UPDATED")
end

ns:Listen("INIT", function()
	lifetime = Stats.Upgrade(ns.char.lifetime)
	ns.char.lifetime = lifetime
end)

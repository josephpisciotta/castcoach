-- Stats: the additive "bucket" every fight is recorded into, plus the derived
-- metrics the UI and the advisor read. Buckets merge, so a session or a
-- lifetime is just the sum of its fights.

local _, ns = ...

local Stats = {}
ns.Stats = Stats

function Stats.NewBucket()
	return {
		fights = 0,
		duration = 0,      -- seconds in combat
		busy = 0,          -- seconds casting, channeling or locked by the GCD
		casts = 0,         -- successful casts of any kind
		started = 0,       -- cast-time spells begun
		completed = 0,     -- cast-time spells finished
		instants = 0,
		channels = 0,
		cancels = 0,       -- casts the player stopped (moved, escape, re-cast)
		cancelLost = 0,    -- seconds of casting thrown away by cancels
		moveCancels = 0,   -- cancels caused by moving
		interrupts = 0,    -- casts stopped by an enemy
		interruptLost = 0,
		aborted = 0,       -- casts cut short because the fight ended
		pushbacks = 0,
		pushbackLost = 0,
		clipped = 0,       -- channels ended early
		clipLost = 0,
		fails = 0,         -- cast attempts the game rejected
		failReasons = {},
		idleGaps = 0,      -- gaps of 1.5s+ with nothing happening
		longestGap = 0,
		idleMoving = 0,    -- idle seconds spent moving
		moveTime = 0,
		wandTime = 0,
		wandShots = 0,
		damage = 0,
		damageDuration = 0, -- combat seconds that have damage data
		manaEndSum = 0,    -- sum of end-of-fight mana fractions
		manaEndN = 0,
		manaLowEnds = 0,   -- fights ended under 15% mana
		spells = {},       -- keyed by spell name
		procs = {},        -- keyed by spell name
		pairings = {},     -- "next cast is instant" buffs -> what they were spent on
	}
end

function Stats.NewSpell(name, spellID)
	return {
		name = name,
		id = spellID,
		casts = 0,
		started = 0,
		completed = 0,
		instants = 0,
		channels = 0,
		cancels = 0,
		cancelLost = 0,
		interrupts = 0,
		pushbacks = 0,
		fails = 0,
		clipped = 0,
		castTime = 0,     -- seconds spent on completed casts and channels
		damage = 0,
	}
end

function Stats.Spell(bucket, name, spellID)
	local s = bucket.spells[name]
	if not s then
		s = Stats.NewSpell(name, spellID)
		bucket.spells[name] = s
	elseif spellID then
		s.id = spellID
	end
	return s
end

function Stats.Proc(bucket, name, spellID)
	local p = bucket.procs[name]
	if not p then
		p = { name = name, id = spellID, shown = 0, used = 0, expired = 0, react = 0 }
		bucket.procs[name] = p
	end
	return p
end

local MAX_FIELDS = { longestGap = true }
local SKIP_FIELDS = { name = true, id = true }

local function mergeFlat(dst, src)
	for k, v in pairs(src) do
		if type(v) == "number" and not SKIP_FIELDS[k] then
			if MAX_FIELDS[k] then
				if v > (dst[k] or 0) then dst[k] = v end
			else
				dst[k] = (dst[k] or 0) + v
			end
		end
	end
end

-- Adds src into dst (dst is mutated and returned).
function Stats.Merge(dst, src)
	mergeFlat(dst, src)

	for reason, n in pairs(src.failReasons or {}) do
		dst.failReasons[reason] = (dst.failReasons[reason] or 0) + n
	end

	for name, s in pairs(src.spells or {}) do
		local d = Stats.Spell(dst, name, s.id)
		mergeFlat(d, s)
	end

	for name, p in pairs(src.procs or {}) do
		local d = Stats.Proc(dst, name, p.id)
		mergeFlat(d, p)
	end

	for buff, targets in pairs(src.pairings or {}) do
		local d = dst.pairings[buff]
		if not d then
			d = {}
			dst.pairings[buff] = d
		end
		for spell, n in pairs(targets) do
			d[spell] = (d[spell] or 0) + n
		end
	end

	return dst
end

-- Repairs a bucket loaded from saved variables written by an older version.
function Stats.Upgrade(bucket)
	if type(bucket) ~= "table" then return Stats.NewBucket() end
	local fresh = Stats.NewBucket()
	for k, v in pairs(fresh) do
		if bucket[k] == nil or type(bucket[k]) ~= type(v) then bucket[k] = v end
	end
	for name, s in pairs(bucket.spells) do
		if type(s) ~= "table" then
			bucket.spells[name] = nil
		else
			for k, v in pairs(Stats.NewSpell(name, s.id)) do
				if s[k] == nil then s[k] = v end
			end
		end
	end
	return bucket
end

local function safeDiv(a, b)
	if not b or b <= 0 then return 0 end
	return a / b
end

-- Everything the UI shows that is a ratio or a rate lives here, so the
-- numbers on screen and the numbers the advisor reasons about cannot drift.
function Stats.Derive(b)
	local d = {}
	d.duration = b.duration
	d.fights = b.fights
	d.casts = b.casts
	d.uptime = ns.clamp(safeDiv(b.busy, b.duration), 0, 1)
	d.idle = math.max(0, b.duration - b.busy)
	d.cpm = safeDiv(b.casts, b.duration) * 60
	d.cancelRate = safeDiv(b.cancels, b.started)
	d.interruptRate = safeDiv(b.interrupts, b.started)
	d.pushbackPerCast = safeDiv(b.pushbacks, b.started)
	d.failPerMin = safeDiv(b.fails, b.duration) * 60
	d.clipRate = safeDiv(b.clipped, b.channels)
	d.moveShare = ns.clamp(safeDiv(b.moveTime, b.duration), 0, 1)
	d.idleMovingShare = ns.clamp(safeDiv(b.idleMoving, b.duration), 0, 1)
	d.wandShare = ns.clamp(safeDiv(b.wandTime, b.duration), 0, 1)
	d.wastedTime = b.cancelLost + b.interruptLost + b.clipLost
	d.hasDamage = b.damageDuration > 0 and b.damage > 0
	d.dps = safeDiv(b.damage, b.damageDuration)
	d.manaEnd = b.manaEndN > 0 and (b.manaEndSum / b.manaEndN) or nil
	d.avgFight = safeDiv(b.duration, b.fights)

	-- Failures that are just key-spam (pressing during a cast or the GCD) are
	-- not mistakes; keep them out of the headline number.
	local realFails = 0
	for reason, n in pairs(b.failReasons) do
		if reason ~= "busy" and reason ~= "cooldown" then realFails = realFails + n end
	end
	d.realFails = realFails

	return d
end

-- Sorted list of spells for display. key: "casts" | "time" | "damage".
function Stats.SpellList(b, key)
	local list = {}
	local totalTime, totalDamage, totalCasts = 0, 0, 0
	for _, s in pairs(b.spells) do
		if s.casts > 0 or s.started > 0 or s.damage > 0 then
			list[#list + 1] = s
			totalTime = totalTime + s.castTime
			totalDamage = totalDamage + s.damage
			totalCasts = totalCasts + s.casts
		end
	end
	key = key or "casts"
	local field = (key == "time" and "castTime") or (key == "damage" and "damage") or "casts"
	table.sort(list, function(x, y)
		if x[field] ~= y[field] then return x[field] > y[field] end
		if x.casts ~= y.casts then return x.casts > y.casts end
		return x.name < y.name
	end)
	return list, { time = totalTime, damage = totalDamage, casts = totalCasts }
end

-- Compact per-fight record kept in the per-character history.
function Stats.Summary(b, signature)
	local d = Stats.Derive(b)
	return {
		t = time(),
		dur = ns.round(b.duration, 1),
		up = ns.round(d.uptime, 3),
		cpm = ns.round(d.cpm, 1),
		casts = b.casts,
		cancels = b.cancels,
		dps = d.hasDamage and ns.round(d.dps, 1) or nil,
		sig = signature,
	}
end

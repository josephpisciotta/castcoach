-- Advisor: turns stats plus the current talent build into recommendations.
--
-- Rules are plain functions of a context (stats, talents, known spells). The
-- generic rules here apply to every class; class modules (Data/*.lua) add
-- rules that key off the trees and talents the character actually has.

local _, ns = ...

local Stats = ns.Stats

local Advisor = {}
ns.Advisor = Advisor

-- Severity: 3 fix first, 2 worth improving, 1 polish, 0 going well.
Advisor.HIGH, Advisor.MEDIUM, Advisor.LOW, Advisor.GOOD = 3, 2, 1, 0

local MIN_DATA = 30   -- seconds of combat before stat-based advice appears

local classModules = {}
local cache = {}

function Advisor:RegisterClass(classFile, data)
	classModules[classFile] = data
end

function Advisor:ClassData()
	return classModules[ns.class]
end

---------------------------------------------------------------------------
-- Context
---------------------------------------------------------------------------
local function buildContext(scope)
	local b = ns.Tracker:Bucket(scope)
	local talents = ns.Talents:Get()
	local data = Advisor:ClassData()

	local ctx = {
		scope = scope,
		b = b,
		d = Stats.Derive(b),
		talents = talents,
		class = ns.class,
		data = data,
		level = ns.num(UnitLevel("player"), 0),
	}

	local _, powerToken = UnitPowerType("player")
	ctx.isCaster = ns.str(powerToken) == "MANA"

	local primary = talents.primary
	if primary then
		ctx.treeIndex = primary.index
		ctx.treeName = primary.name
		ctx.tree = data and data.trees and data.trees[primary.index] or nil
	end

	local byLower = {}
	for name, s in pairs(b.spells) do byLower[string.lower(name)] = s end

	-- Stats row for a spell (case-insensitive), or nil.
	function ctx.spell(name)
		return byLower[string.lower(name)]
	end

	function ctx.casts(name)
		local s = byLower[string.lower(name)]
		return s and s.casts or 0
	end

	-- Rank of a talent, 0 when not taken.
	function ctx.talent(name)
		local t = talents.known[string.lower(name)]
		return t and t.rank or 0
	end

	-- True when the character has the talent or the spell in their book.
	function ctx.has(name)
		return ctx.talent(name) > 0 or ns.Spells.Known(name) ~= nil
	end

	-- Number of successful offensive casts in this bucket.
	function ctx.offensiveCasts()
		local n = 0
		for _, s in pairs(b.spells) do
			if s.casts > 0 and s.id and ns.Spells.IsHarmful(s.id) then n = n + s.casts end
		end
		return n
	end

	return ctx
end

local function joinNames(names)
	local n = #names
	if n == 0 then return "" end
	if n == 1 then return names[1] end
	if n == 2 then return names[1] .. " and " .. names[2] end
	return table.concat(names, ", ", 1, n - 1) .. " and " .. names[n]
end
Advisor.JoinNames = joinNames

---------------------------------------------------------------------------
-- Generic rules
---------------------------------------------------------------------------
local rules = {}

-- Always be casting.
rules[#rules + 1] = function(ctx, add)
	local d, b = ctx.d, ctx.b
	if d.duration < MIN_DATA then return end

	local high, mid, low = 0.6, 0.8, 0.9
	if not ctx.isCaster then high, mid, low = 0.4, 0.55, 0.7 end

	if d.uptime >= low then
		add({
			key = "uptime",
			severity = Advisor.GOOD,
			title = "Strong cast uptime",
			stat = ns.fmtPct(d.uptime),
			text = string.format("You were busy for %s of combat. That rhythm is most of what good casting is.", ns.fmtPct(d.uptime)),
		})
		return
	end

	local severity = (d.uptime < high and Advisor.HIGH) or (d.uptime < mid and Advisor.MEDIUM) or Advisor.LOW
	local text = string.format(
		"You were casting for %s of combat: %s of dead time across %s, with a longest pause of %s.",
		ns.fmtPct(d.uptime), ns.fmtTime(d.idle), ns.fmtTime(d.duration), ns.fmtTime(b.longestGap))
	if ctx.isCaster then
		text = text .. " Press your next spell just before the current one lands, so the game queues it. Every idle second is damage you never get back."
	else
		text = text .. " Some waiting on resources is normal for your class, but keep a button going whenever one is available."
	end
	if d.manaEnd and d.manaEnd > 0.7 and ctx.isCaster then
		text = text .. string.format(" You are finishing fights with about %s mana, so mana is not what is holding you back.", ns.fmtPct(d.manaEnd))
	end
	add({
		key = "uptime",
		severity = severity,
		weight = (1 - d.uptime) * 100,
		title = "Close the gaps between casts",
		stat = ns.fmtPct(d.uptime) .. " uptime",
		text = text,
	})
end

-- Cancelled casts.
rules[#rules + 1] = function(ctx, add)
	local d, b = ctx.d, ctx.b
	if b.started < 10 then return end

	if d.cancelRate <= 0.04 then
		if b.started >= 20 then
			add({
				key = "cancels",
				severity = Advisor.GOOD,
				title = "Clean casting",
				stat = ns.fmtPct(d.cancelRate) .. " cancelled",
				text = string.format("%d of %d casts cancelled. You commit to your casts.", b.cancels, b.started),
			})
		end
		return
	end
	if d.cancelRate <= 0.08 then return end

	local severity = (d.cancelRate > 0.2 and Advisor.HIGH) or (d.cancelRate > 0.12 and Advisor.MEDIUM) or Advisor.LOW
	local text = string.format("%d of %d casts were cancelled (%s), throwing away %s of cast time.",
		b.cancels, b.started, ns.fmtPct(d.cancelRate), ns.fmtTime(b.cancelLost))
	if b.moveCancels >= math.max(2, b.cancels * 0.5) then
		text = text .. string.format(" %d of those were broken by moving. Finish the cast and then move, or take your step during an instant.", b.moveCancels)
	else
		text = text .. " If you are cancelling to switch spells, decide before you press: a finished weaker cast beats half of a better one."
	end
	add({
		key = "cancels",
		severity = severity,
		weight = d.cancelRate * 100 + b.cancelLost,
		title = "Too many cancelled casts",
		stat = ns.fmtPct(d.cancelRate) .. " cancelled",
		text = text,
	})
end

-- Enemy interrupts.
rules[#rules + 1] = function(ctx, add)
	local b = ctx.b
	if b.interrupts < 2 then return end
	add({
		key = "interrupts",
		severity = (b.interrupts >= 5) and Advisor.MEDIUM or Advisor.LOW,
		weight = b.interrupts * 4 + b.interruptLost,
		title = "Enemies are interrupting you",
		stat = ns.plural(b.interrupts, "interrupt"),
		text = string.format("You were interrupted %d times, losing %s. When you know a kick is coming, bait it with a cheap cast you are happy to lose, then commit to the real one.",
			b.interrupts, ns.fmtTime(b.interruptLost)),
	})
end

-- Pushback.
rules[#rules + 1] = function(ctx, add)
	local d, b = ctx.d, ctx.b
	if b.started < 10 or d.pushbackPerCast <= 0.25 then return end
	local text = string.format("You were hit mid-cast %d times across %d casts", b.pushbacks, b.started)
	if b.pushbackLost > 0 then
		text = text .. string.format(", which added about %s to your cast times.", ns.fmtTime(b.pushbackLost))
	else
		text = text .. "."
	end
	local tip = ctx.data and ctx.data.pushbackTip and ctx.data.pushbackTip(ctx)
	text = text .. " " .. (tip or "Control or outrange what is hitting you before you start a long cast.")
	add({
		key = "pushback",
		severity = (d.pushbackPerCast > 0.6) and Advisor.MEDIUM or Advisor.LOW,
		weight = d.pushbackPerCast * 30 + b.pushbackLost,
		title = "Casts are being pushed back",
		stat = string.format("%.1f hits per cast", d.pushbackPerCast),
		text = text,
	})
end

-- Rejected casts, by reason.
rules[#rules + 1] = function(ctx, add)
	local b = ctx.b
	if b.duration < MIN_DATA then return end
	local reasons = b.failReasons

	local n = reasons.resource or 0
	if n >= 3 then
		local tip = ctx.data and ctx.data.manaTip and ctx.data.manaTip(ctx)
		add({
			key = "fail-resource",
			severity = Advisor.MEDIUM,
			weight = n * 3,
			title = ctx.isCaster and "Running out of mana" or "Pressing abilities you cannot afford",
			stat = ns.plural(n, "refused cast"),
			text = string.format("%d casts were refused because you could not pay for them. ", n)
				.. (tip or "Plan the fight so the expensive buttons land while you can afford them."),
		})
	end

	n = reasons.range or 0
	if n >= 4 then
		add({
			key = "fail-range",
			severity = Advisor.LOW,
			weight = n * 2,
			title = "Casting from out of range",
			stat = ns.plural(n, "refused cast"),
			text = string.format("%d casts were refused for range. Close the distance before you press: a refused cast costs you the time it takes to notice.", n),
		})
	end

	n = reasons.los or 0
	if n >= 3 then
		add({
			key = "fail-los",
			severity = Advisor.LOW,
			weight = n * 2,
			title = "Line of sight problems",
			stat = ns.plural(n, "refused cast"),
			text = string.format("%d casts were refused because the target was out of sight. Step into the open before starting a cast.", n),
		})
	end

	n = reasons.moving or 0
	if n >= 4 then
		add({
			key = "fail-moving",
			severity = Advisor.LOW,
			weight = n * 2,
			title = "Pressing cast-time spells on the move",
			stat = ns.plural(n, "refused cast"),
			text = string.format("%d times you pressed a spell with a cast time while still moving. Stop first, or reach for an instant.", n),
		})
	end

	n = reasons.facing or 0
	if n >= 3 then
		add({
			key = "fail-facing",
			severity = Advisor.LOW,
			weight = n * 2,
			title = "Facing the wrong way",
			stat = ns.plural(n, "refused cast"),
			text = string.format("%d casts were refused because the target was not in front of you. Turn with the mouse so you are facing it before the cast.", n),
		})
	end

	local early = (reasons.busy or 0) + (reasons.cooldown or 0)
	if early >= 40 and early / math.max(b.duration, 1) * 60 >= 15 then
		local window = ns.num(tonumber(ns.try(C_CVar.GetCVar, "SpellQueueWindow") or ""), nil)
		local text = string.format("%d key presses arrived while you were still casting or on cooldown.", early)
		if window then
			text = text .. string.format(" The game queues a press made in the last %d ms of a cast, so one well-timed press does more than mashing.", window)
		else
			text = text .. " The game queues a press made just before a cast ends, so one well-timed press does more than mashing."
		end
		add({
			key = "fail-early",
			severity = Advisor.LOW,
			weight = 1,
			title = "Lots of early key presses",
			stat = ns.plural(early, "early press", "early presses"),
			text = text,
		})
	end
end

-- Idle while moving.
rules[#rules + 1] = function(ctx, add)
	local d, b = ctx.d, ctx.b
	if d.duration < 45 or d.idleMovingShare <= 0.12 then return end

	local names = {}
	if ctx.data and ctx.data.movingSpells then
		for _, name in ipairs(ctx.data.movingSpells) do
			if ns.Spells.Known(name) and #names < 3 then names[#names + 1] = name end
		end
	end
	if #names == 0 then
		-- Fall back to offensive instants this character has actually cast.
		local seen = {}
		for name, s in pairs(ns.Tracker:Bucket("lifetime").spells) do
			if s.instants > 0 and s.started == 0 and s.id and ns.Spells.IsHarmful(s.id) then
				seen[#seen + 1] = s
			end
		end
		table.sort(seen, function(x, y) return x.instants > y.instants end)
		for i = 1, math.min(3, #seen) do names[#names + 1] = seen[i].name end
	end

	local text = string.format("You spent %s moving without casting (%s of combat).", ns.fmtTime(b.idleMoving), ns.fmtPct(d.idleMovingShare))
	if #names > 0 then
		text = text .. string.format(" %s %s instant: use %s while you reposition.", joinNames(names), (#names == 1) and "is" or "are", (#names == 1) and "it" or "them")
	else
		text = text .. " Move in short steps between casts rather than in one long run."
	end
	add({
		key = "moving-idle",
		severity = (d.idleMovingShare > 0.25) and Advisor.MEDIUM or Advisor.LOW,
		weight = d.idleMovingShare * 100,
		title = "Dead time while moving",
		stat = ns.fmtTime(b.idleMoving) .. " lost",
		text = text,
	})
end

-- Clipped channels.
rules[#rules + 1] = function(ctx, add)
	local d, b = ctx.d, ctx.b
	if b.channels < 5 or d.clipRate <= 0.3 then return end
	local worst
	for _, s in pairs(b.spells) do
		if s.clipped > 0 and (not worst or s.clipped > worst.clipped) then worst = s end
	end
	add({
		key = "clipping",
		severity = Advisor.MEDIUM,
		weight = d.clipRate * 40 + b.clipLost,
		title = "Channels ending early",
		stat = ns.fmtPct(d.clipRate) .. " clipped",
		text = string.format("%d of %d channels stopped before they finished, dropping %s of channel time%s. Let the last tick land before your next press.",
			b.clipped, b.channels, ns.fmtTime(b.clipLost), worst and (" (mostly " .. worst.name .. ")") or ""),
	})
end

-- Cooldown usage: class-declared throughput cooldowns, plus talented actives.
rules[#rules + 1] = function(ctx, add)
	local b = ctx.b
	if b.duration < 60 then return end

	local candidates, seen = {}, {}
	local function consider(name, spellID, tip, certain)
		local lname = string.lower(name)
		if seen[lname] then return end
		seen[lname] = true
		local cd = ns.Spells.Cooldown(name, spellID)
		if cd and cd >= 45 then
			candidates[#candidates + 1] = { name = name, cd = cd, tip = tip, certain = certain }
		end
	end

	local throughput = ctx.data and ctx.data.throughput
	if throughput then
		for lname, tip in pairs(throughput) do
			local entry = ns.Spells.Known(lname)
			if entry then consider(entry.name, entry.id, tip, true) end
		end
	end
	local ignore = ctx.data and ctx.data.situational or {}
	for _, talent in ipairs(ctx.talents.actives) do
		local lname = string.lower(talent.name)
		if not ignore[lname] and ns.Spells.Known(talent.name) then
			consider(talent.name, talent.spellID, nil, false)
		end
	end

	for _, c in ipairs(candidates) do
		local uses = ctx.casts(c.name)
		local possible = 1 + math.floor(b.duration / c.cd)
		if possible >= 2 and uses < possible * 0.6 then
			local text
			if uses == 0 then
				text = string.format("%s was never used in %s of combat (it could have been used about %d times).", c.name, ns.fmtTime(b.duration), possible)
			else
				text = string.format("%s was used %s in %s of combat; its %s cooldown allows about %d.", c.name, ns.plural(uses, "time"), ns.fmtTime(b.duration), ns.fmtTime(c.cd), possible)
			end
			if c.tip then
				text = text .. " " .. c.tip
			elseif not c.certain then
				text = text .. " You spent talent points to get it, so make sure it has a place in your routine."
			end
			add({
				key = "cd-" .. string.lower(c.name),
				severity = c.certain and Advisor.MEDIUM or Advisor.LOW,
				weight = (possible - uses) * 5,
				title = c.name .. " is sitting unused",
				stat = string.format("%d of ~%d uses", uses, possible),
				text = text,
			})
		end
	end
end

-- Talented active abilities that have never been pressed.
rules[#rules + 1] = function(ctx, add)
	if ns.Tracker:Bucket("session").duration < 180 then return end
	local life = ns.Tracker:Bucket("lifetime").spells
	local ignore = ctx.data and ctx.data.situational or {}
	local unused = {}
	for _, talent in ipairs(ctx.talents.actives) do
		local lname = string.lower(talent.name)
		local row = life[talent.name]
		local cd = ns.Spells.Cooldown(talent.name, talent.spellID)
		if not ignore[lname] and ns.Spells.Known(talent.name) and not (row and row.casts > 0) and not (cd and cd >= 45) then
			unused[#unused + 1] = talent.name
		end
	end
	if #unused == 0 then return end
	table.sort(unused)
	while #unused > 3 do table.remove(unused) end
	add({
		key = "unused-talents",
		severity = Advisor.LOW,
		weight = #unused,
		title = "Talents you have not pressed",
		stat = ns.plural(#unused, "ability", "abilities"),
		text = string.format("You have points in %s but I have not seen %s cast. Put %s on your bars, or move the points somewhere you will use them.",
			joinNames(unused), (#unused == 1) and "it" or "them", (#unused == 1) and "it" or "them"),
	})
end

-- Proc highlights.
rules[#rules + 1] = function(ctx, add)
	for _, p in pairs(ctx.b.procs) do
		if p.shown >= 3 then
			local missed = p.expired / p.shown
			if missed > 0.25 then
				local text = string.format("%s lit up %d times and %d of those lapsed unused.", p.name, p.shown, p.expired)
				if p.used > 0 then
					text = text .. string.format(" When you did use it, you took %.1fs on average.", p.react / p.used)
				end
				text = text .. " A lit button is the game handing you a discount: take it before your next filler."
				add({
					key = "proc-" .. string.lower(p.name),
					severity = (missed > 0.5) and Advisor.MEDIUM or Advisor.LOW,
					weight = missed * 30 + p.expired,
					title = p.name .. " procs are going to waste",
					stat = string.format("%d of %d used", p.used, p.shown),
					text = text,
				})
			elseif p.used >= p.shown * 0.9 then
				add({
					key = "proc-" .. string.lower(p.name),
					severity = Advisor.GOOD,
					title = "Sharp on " .. p.name .. " procs",
					stat = string.format("%d of %d used", p.used, p.shown),
					text = string.format("You used %d of %d %s procs, %.1fs after they appeared on average.", p.used, p.shown, p.name, p.react / math.max(p.used, 1)),
				})
			end
		end
	end
end

-- Wanding with mana to spare.
rules[#rules + 1] = function(ctx, add)
	local d = ctx.d
	if not ctx.isCaster or d.duration < 60 or d.wandShare <= 0.2 then return end
	if d.manaEnd and d.manaEnd < 0.4 then return end
	local text = string.format("You spent %s of combat on auto-repeat", ns.fmtPct(d.wandShare))
	if d.manaEnd then
		text = text .. string.format(" while finishing fights with about %s mana.", ns.fmtPct(d.manaEnd))
	else
		text = text .. "."
	end
	text = text .. " Your spells hit far harder than the wand: use it to finish a nearly dead target or when you are truly out of mana."
	add({
		key = "wand",
		severity = (d.wandShare > 0.4) and Advisor.MEDIUM or Advisor.LOW,
		weight = d.wandShare * 60,
		title = "Wanding with mana to spare",
		stat = ns.fmtPct(d.wandShare) .. " of combat",
		text = text,
	})
end

-- Ending fights empty.
rules[#rules + 1] = function(ctx, add)
	local d, b = ctx.d, ctx.b
	if not ctx.isCaster or not d.manaEnd or b.manaEndN < 3 or d.manaEnd >= 0.15 then return end
	local tip = ctx.data and ctx.data.manaTip and ctx.data.manaTip(ctx)
	add({
		key = "mana-low",
		severity = Advisor.LOW,
		weight = 5,
		title = "Finishing fights on empty",
		stat = ns.fmtPct(d.manaEnd) .. " mana left",
		text = string.format("You end fights with about %s mana on average. ", ns.fmtPct(d.manaEnd))
			.. (tip or "Drink between pulls and save your biggest spells for when they matter."),
	})
end

-- Unspent talent points.
rules[#rules + 1] = function(ctx, add)
	local t = ctx.talents
	if not t.ok or t.unspent <= 0 then return end
	add({
		key = "unspent",
		severity = Advisor.MEDIUM,
		weight = t.unspent * 3,
		static = true,
		title = "Unspent talent points",
		stat = ns.plural(t.unspent, "point"),
		text = string.format("You have %s waiting to be spent. Talents are free power, and my advice sharpens as your build takes shape.", ns.plural(t.unspent, "talent point")),
	})
end

---------------------------------------------------------------------------
-- Evaluation
---------------------------------------------------------------------------
local function evaluate(scope)
	local ctx = buildContext(scope)
	local recs, good = {}, {}

	local function add(rec)
		rec.weight = rec.weight or 0
		if rec.severity == Advisor.GOOD then
			good[#good + 1] = rec
		else
			recs[#recs + 1] = rec
		end
	end

	local function run(list)
		for i = 1, #list do
			local ok, err = pcall(list[i], ctx, add)
			if not ok and ns.debug then ns:Print("rule error: " .. tostring(err)) end
		end
	end

	run(rules)
	if ctx.data and ctx.data.rules then run(ctx.data.rules) end

	table.sort(recs, function(x, y)
		if x.severity ~= y.severity then return x.severity > y.severity end
		if x.weight ~= y.weight then return x.weight > y.weight end
		return x.key < y.key
	end)
	table.sort(good, function(x, y) return x.key < y.key end)

	return {
		ctx = ctx,
		recs = recs,
		good = good,
		enough = ctx.d.duration >= MIN_DATA,
	}
end

function Advisor:Evaluate(scope)
	scope = scope or "session"
	local hit = cache[scope]
	if not hit then
		hit = evaluate(scope)
		cache[scope] = hit
	end
	return hit
end

function Advisor:Invalidate()
	cache = {}
end

-- What the talent build has switched on: shown on the Talents tab so the
-- link between the tree and the advice is visible.
function Advisor:Watching()
	local ctx = buildContext("session")
	local list = {}
	local data = ctx.data

	if data and data.watching then
		local ok, extra = pcall(data.watching, ctx)
		if ok and type(extra) == "table" then
			for _, item in ipairs(extra) do list[#list + 1] = item end
		end
	end

	local covered = {}
	for _, item in ipairs(list) do covered[string.lower(item.talent)] = true end
	local ignore = data and data.situational or {}
	for _, talent in ipairs(ctx.talents.actives) do
		local lname = string.lower(talent.name)
		if not covered[lname] and not ignore[lname] and #list < 12 then
			local cd = ns.Spells.Cooldown(talent.name, talent.spellID)
			list[#list + 1] = {
				talent = talent.name,
				what = (cd and cd >= 45)
					and string.format("Tracking how often you use its %s cooldown.", ns.fmtTime(cd))
					or "Checking that it makes it into your rotation.",
			}
		end
	end
	return list, ctx
end

-- One-line summary for the top of the window.
function Advisor:Headline(scope)
	local result = self:Evaluate(scope)
	local d = result.ctx.d
	if not result.enough then
		return "Fight for a minute or so and I will have something useful to say."
	end
	local where = (scope == "last" and "your last fight") or (scope == "lifetime" and "all recorded combat") or "this session"
	local top = result.recs[1]
	if not top then
		return string.format("You were casting for %s of %s. Nothing stands out to fix.", ns.fmtPct(d.uptime), where)
	end
	return string.format("You were casting for %s of %s. The biggest win available: %s.",
		ns.fmtPct(d.uptime), where, string.lower(string.sub(top.title, 1, 1)) .. string.sub(top.title, 2))
end

function Advisor:PrintTop(n)
	local result = self:Evaluate("session")
	if #result.recs == 0 then
		ns:Print(self:Headline("session"))
		return
	end
	for i = 1, math.min(n or 3, #result.recs) do
		local rec = result.recs[i]
		ns:Print(string.format("%d. %s: %s", i, rec.title, rec.text))
	end
end

ns:Listen("STATS_UPDATED", function() Advisor:Invalidate() end)
ns:Listen("TALENTS_CHANGED", function() Advisor:Invalidate() end)
ns:Listen("SPELLS_SCANNED", function() Advisor:Invalidate() end)

-- A one-line nudge in chat after a fight. Short fights are judged on the
-- session so far, and the same point is not repeated within five minutes.
local ANNOUNCE_REPEAT = 300
local announcedKey, announcedAt

ns:Listen("FIGHT_END", function()
	if not (ns.db and ns.db.announce) then return end
	-- Evaluate after damage and mana have been folded in.
	C_Timer.After(3, function()
		if ns.Tracker:InCombat() then return end
		Advisor:Invalidate()
		local result = Advisor:Evaluate("last")
		if not result.enough then result = Advisor:Evaluate("session") end
		local top = result.recs[1]
		if not (result.enough and top and top.severity >= Advisor.MEDIUM and not top.static) then return end
		local now = GetTime()
		if announcedKey == top.key and announcedAt and now - announcedAt < ANNOUNCE_REPEAT then return end
		announcedKey, announcedAt = top.key, now
		ns:Print(string.format("%s (%s). /cc for details.", top.title, top.stat or ""))
	end)
end)

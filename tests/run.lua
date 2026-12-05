-- CastCoach test suite. Run from the project root:
--
--     luajit tests/run.lua
--
-- LuaJIT is used because it implements Lua 5.1, the dialect WoW runs.

local mock = dofile("tests/wowmock.lua")
mock.install()

local ADDON = "CastCoach"
local DIR = "CastCoach"

---------------------------------------------------------------------------
-- Spell book used by the scenarios
---------------------------------------------------------------------------
local S = {}
local function defineSpells()
	for id in pairs(mock.spells) do mock.spells[id] = nil end
	for i = #mock.spellbook, 1, -1 do mock.spellbook[i] = nil end

	S.Fireball = mock.addSpell(133, { name = "Fireball", cast = 3.0, harmful = true })
	S.Frostbolt = mock.addSpell(116, { name = "Frostbolt", cast = 2.5, harmful = true })
	S.Scorch = mock.addSpell(2948, { name = "Scorch", cast = 1.5, harmful = true })
	S.Pyroblast = mock.addSpell(11366, { name = "Pyroblast", cast = 6.0, harmful = true })
	S.FireBlast = mock.addSpell(2136, { name = "Fire Blast", cast = 0, harmful = true, cooldown = 8 })
	S.ArcaneMissiles = mock.addSpell(5143, { name = "Arcane Missiles", cast = 0, channel = 5, harmful = true })
	S.ArcaneExplosion = mock.addSpell(1449, { name = "Arcane Explosion", cast = 0, harmful = true })
	S.IceLance = mock.addSpell(30455, { name = "Ice Lance", cast = 0, harmful = true })
	S.FrostNova = mock.addSpell(122, { name = "Frost Nova", cast = 0, harmful = true, cooldown = 25 })
	S.Blink = mock.addSpell(1953, { name = "Blink", cast = 0, cooldown = 15 })
	S.Intellect = mock.addSpell(1459, { name = "Arcane Intellect", cast = 0 })
	S.Evocation = mock.addSpell(12051, { name = "Evocation", cast = 0, channel = 8, cooldown = 480 })
	S.Shoot = mock.addSpell(5019, { name = "Shoot", cast = 0, harmful = true, autoRepeat = true })
	S.PoM = mock.addSpell(12043, { name = "Presence of Mind", cast = 0, cooldown = 180, gcd = 0 })
	S.Combustion = mock.addSpell(11129, { name = "Combustion", cast = 0, cooldown = 180, gcd = 0 })
	S.IceBarrier = mock.addSpell(11426, { name = "Ice Barrier", cast = 0, cooldown = 30 })
	S.Ignite = mock.addSpell(12654, { name = "Ignite", cast = 0, harmful = true, passive = true }, false)
	S.Heroic = mock.addSpell(78, { name = "Heroic Strike", cast = 0, harmful = true })
	S.Bloodrage = mock.addSpell(2687, { name = "Bloodrage", cast = 0, cooldown = 60, gcd = 0 })
end

local FIRE_BUILD = {
	{ name = "Arcane", talents = {} },
	{ name = "Fire", talents = {
		{ name = "Improved Fireball", rank = 5, max = 5 },
		{ name = "Ignite", rank = 5, max = 5 },
		{ name = "Improved Scorch", rank = 3, max = 3 },
		{ name = "Burning Soul", rank = 1, max = 2 },
		{ name = "Heating Up", rank = 1, max = 1 },
		{ name = "Pyroblast", rank = 1, max = 1, spellID = 11366, passive = false },
		{ name = "Combustion", rank = 1, max = 1, spellID = 11129, passive = false },
		{ name = "Critical Mass", rank = 14, max = 14 },
	} },
	{ name = "Frost", talents = {
		{ name = "Improved Frostbolt", rank = 5, max = 5 },
		{ name = "Elemental Precision", rank = 3, max = 3 },
		{ name = "Ice Shards", rank = 5, max = 5 },
		{ name = "Frostbite", rank = 3, max = 3 },
		{ name = "Permafrost", rank = 4, max = 4 },
	} },
}

local FROST_BUILD = {
	{ name = "Arcane", talents = {
		{ name = "Arcane Concentration", rank = 5, max = 5 },
		{ name = "Presence of Mind", rank = 1, max = 1, spellID = 12043, passive = false },
		{ name = "Arcane Subtlety", rank = 5, max = 5 },
	} },
	{ name = "Fire", talents = {} },
	{ name = "Frost", talents = {
		{ name = "Improved Frostbolt", rank = 5, max = 5 },
		{ name = "Shatter", rank = 5, max = 5 },
		{ name = "Fingers of Frost", rank = 2, max = 2 },
		{ name = "Ice Barrier", rank = 1, max = 1, spellID = 11426, passive = false },
		{ name = "Winter's Chill", rank = 18, max = 18 },
	} },
}

---------------------------------------------------------------------------
-- Harness
---------------------------------------------------------------------------
local ns
local castCounter = 0

local function fresh(options)
	options = options or {}
	for i = #mock.frames, 1, -1 do mock.frames[i] = nil end
	for i = #mock.timers, 1, -1 do mock.timers[i] = nil end
	for i = #mock.chat, 1, -1 do mock.chat[i] = nil end
	for i = #mock.errors, 1, -1 do mock.errors[i] = nil end
	mock.cast, mock.channel = nil, nil
	mock.inCombat = false
	mock.secretInCombat = options.secrets or false
	mock.meter = { available = true, source = nil }
	mock.messageIDs = { [50] = "ERR_OUT_OF_MANA", [51] = "ERR_SPELL_FAILED_S", [52] = "ERR_SPELL_OUT_OF_RANGE", [53] = "ERR_INV_FULL" }
	mock.player.class = options.class or "MAGE"
	mock.player.className = options.className or "Mage"
	mock.player.powerToken = options.power or "MANA"
	mock.player.mana, mock.player.manaMax = 3000, 3000
	mock.hasBaseCooldownAPI = options.noBaseCooldown ~= true
	mock.rejectFonts = options.rejectFonts
	mock.lazyFonts = options.lazyFonts and {} or nil

	defineSpells()
	if options.talents == false then
		mock.traits = nil
	else
		mock.setTalents(options.talents or FIRE_BUILD, options.unspent or 0)
	end

	if not options.keepSaved then
		rawset(_G, "CastCoachDB", nil)
		rawset(_G, "CastCoachCharDB", nil)
	end
	rawset(_G, "CastCoachFrame", nil)
	rawset(_G, "CastCoachHUD", nil)
	rawset(_G, "SPELL_FAILED_MOVING", "Can't do that while moving")
	rawset(_G, "SPELL_FAILED_SPELL_IN_PROGRESS", "Another action is in progress")

	mock.install()
	ns = mock.loadAddon(DIR, ADDON)
	mock.login(ADDON)
	return ns
end

local function nextGUID()
	castCounter = castCounter + 1
	return "Cast-3-4170-0-" .. castCounter
end

local function wait(seconds) mock.advance(seconds) end

local function enterCombat()
	mock.inCombat = true
	mock.fire("PLAYER_REGEN_DISABLED")
end

local function leaveCombat()
	mock.inCombat = false
	mock.fire("PLAYER_REGEN_ENABLED")
end

local function startCast(id)
	local guid = nextGUID()
	local def = mock.spells[id]
	mock.fire("UNIT_SPELLCAST_SENT", "player", "Target", guid, id)
	mock.cast = { spellID = id, startMs = mock.now * 1000, endMs = (mock.now + def.cast) * 1000 }
	mock.fire("UNIT_SPELLCAST_START", "player", guid, id)
	return guid
end

local function finishCast(id, guid)
	mock.cast = nil
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, id)
	mock.fire("UNIT_SPELLCAST_STOP", "player", guid, id)
end

local function cast(id)
	local guid = startCast(id)
	wait(mock.spells[id].cast)
	finishCast(id, guid)
end

-- how: "move" | "escape" | "kick" | "stoponly"
local function cancel(id, after, how)
	local guid = startCast(id)
	wait(after)
	if how == "move" then mock.fire("PLAYER_STARTED_MOVING") end
	mock.cast = nil
	if how ~= "stoponly" then
		mock.fire("UNIT_SPELLCAST_INTERRUPTED", "player", guid, id, how == "kick" and "Creature-0-4170-0-1-99" or nil)
	end
	mock.fire("UNIT_SPELLCAST_STOP", "player", guid, id)
	if how ~= "stoponly" then
		mock.fire("UNIT_SPELLCAST_INTERRUPTED", "player", guid, id, how == "kick" and "Creature-0-4170-0-1-99" or nil)
	end
	if how == "move" then
		wait(0.5)
		mock.fire("PLAYER_STOPPED_MOVING")
	end
end

local function instant(id, gcd)
	local guid = nextGUID()
	mock.fire("UNIT_SPELLCAST_SENT", "player", "Target", guid, id)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, id)
	local lock = gcd
	if lock == nil then lock = mock.spells[id].gcd end
	if lock > 0 then wait(lock) end
end

-- succeededFirst mimics clients that raise SUCCEEDED before CHANNEL_START.
local function channel(id, duration, succeededFirst)
	local guid = nextGUID()
	local def = mock.spells[id]
	mock.fire("UNIT_SPELLCAST_SENT", "player", "Target", guid, id)
	if succeededFirst then mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, id) end
	mock.channel = { spellID = id, startMs = mock.now * 1000, endMs = (mock.now + def.channel) * 1000 }
	mock.fire("UNIT_SPELLCAST_CHANNEL_START", "player", guid, id)
	if not succeededFirst then mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, id) end
	wait(duration or def.channel)
	mock.channel = nil
	mock.fire("UNIT_SPELLCAST_CHANNEL_STOP", "player", guid, id, nil)
end

local function fail(id, errorType, message, errorFirst)
	local guid = nextGUID()
	if errorFirst then mock.fire("UI_ERROR_MESSAGE", errorType, message) end
	mock.fire("UNIT_SPELLCAST_FAILED", "player", guid, id)
	if not errorFirst then mock.fire("UI_ERROR_MESSAGE", errorType, message) end
end

local function bucket(scope) return ns.Tracker:Bucket(scope or "last") end

local function findRec(scope, key)
	ns.Advisor:Invalidate()
	local result = ns.Advisor:Evaluate(scope)
	for _, rec in ipairs(result.recs) do
		if rec.key == key then return rec end
	end
	for _, rec in ipairs(result.good) do
		if rec.key == key then return rec end
	end
	return nil
end

---------------------------------------------------------------------------
-- Tiny test framework
---------------------------------------------------------------------------
local tests, failures, checks = {}, {}, 0

local function test(name, fn) tests[#tests + 1] = { name = name, fn = fn } end

local function fmt(v)
	if type(v) == "number" then return string.format("%.4f", v) end
	return tostring(v)
end

local function eq(actual, expected, what)
	checks = checks + 1
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", what or "value", fmt(expected), fmt(actual)), 2)
	end
end

local function near(actual, expected, what, tolerance)
	checks = checks + 1
	tolerance = tolerance or 0.02
	if type(actual) ~= "number" or math.abs(actual - expected) > tolerance then
		error(string.format("%s: expected about %s, got %s", what or "value", fmt(expected), fmt(actual)), 2)
	end
end

local function ok(condition, what)
	checks = checks + 1
	if not condition then error((what or "condition") .. " was false", 2) end
end

local function noErrors()
	checks = checks + 1
	if #mock.errors > 0 then
		error("addon raised " .. #mock.errors .. " error(s); first: " .. mock.errors[1], 2)
	end
end

---------------------------------------------------------------------------
-- Packaging
---------------------------------------------------------------------------
test("TOC is valid for WoW Forever and lists every file", function()
	fresh()
	eq(mock.toc["Interface"], "16001", "interface version")
	ok(mock.toc["SavedVariables"] == "CastCoachDB", "account saved variable")
	ok(mock.toc["SavedVariablesPerCharacter"] == "CastCoachCharDB", "character saved variable")
	ok(type(rawget(_G, mock.toc["AddonCompartmentFunc"])) == "function", "compartment function exists")

	local listed = {}
	for _, file in ipairs(mock.files) do listed[file] = true end
	local pipe = io.popen('find "' .. DIR .. '" -name "*.lua"')
	for path in pipe:lines() do
		local relative = string.sub(path, #DIR + 2)
		ok(listed[relative], relative .. " is listed in the TOC")
	end
	pipe:close()

	-- Every texture the code references exists on disk.
	for _, file in ipairs(mock.files) do
		local f = assert(io.open(DIR .. "/" .. file))
		local source = f:read("*a")
		f:close()
		for texture in string.gmatch(source, '"([%w_]+%.tga)"') do
			local handle = io.open(DIR .. "/Media/" .. texture, "rb")
			ok(handle ~= nil, "texture " .. texture .. " exists")
			if handle then handle:close() end
		end
		for font in string.gmatch(source, '"([%w_%-]+%.otf)"') do
			local handle = io.open(DIR .. "/Media/" .. font, "rb")
			ok(handle ~= nil, "font " .. font .. " exists")
			if handle then handle:close() end
		end
	end
	local icon = string.match(mock.toc["IconTexture"], "Media\\(.+)$")
	local handle = io.open(DIR .. "/Media/" .. icon .. ".tga", "rb")
	ok(handle ~= nil, "addon icon exists")
	if handle then handle:close() end
	noErrors()
end)

test("loads, logs in and registers slash commands", function()
	fresh()
	eq(ns.class, "MAGE", "class")
	eq(ns.playerName, "Merlwyn", "player name")
	ok(type(SlashCmdList.CASTCOACH) == "function", "slash handler")
	eq(rawget(_G, "SLASH_CASTCOACH1"), "/castcoach", "slash 1")
	eq(rawget(_G, "SLASH_CASTCOACH2"), "/cc", "slash 2")
	ok(ns.Spells.Known("fireball") ~= nil, "spellbook scanned")
	ok(ns.Spells.Known("Ignite") == nil, "spells outside the book are not known")
	noErrors()
end)

---------------------------------------------------------------------------
-- Tracking
---------------------------------------------------------------------------
test("a fight opened with a pre-cast is measured from the first cast", function()
	fresh()
	cast(S.Fireball)          -- starts out of combat, lands and pulls
	enterCombat()
	for _ = 1, 4 do cast(S.Fireball) end
	instant(S.FireBlast)
	wait(3.0)                 -- dead time
	cast(S.Scorch)
	leaveCombat()

	local b = bucket()
	eq(b.fights, 1, "fights")
	eq(b.casts, 7, "casts")
	eq(b.started, 6, "cast-time spells started")
	eq(b.completed, 6, "completed")
	eq(b.instants, 1, "instants")
	near(b.duration, 21.0, "duration")
	near(b.busy, 18.0, "busy time")
	eq(b.idleGaps, 1, "idle gaps")
	near(b.longestGap, 3.0, "longest gap")
	eq(b.cancels, 0, "cancels")
	near(ns.Stats.Derive(b).uptime, 18 / 21, "uptime")
	eq(b.spells["Fireball"].casts, 5, "fireball casts")
	near(b.spells["Fireball"].castTime, 15.0, "fireball cast time")
	noErrors()
end)

test("a long pre-cast still attaches to the pull", function()
	fresh()
	local guid = startCast(S.Pyroblast)
	wait(6.0)
	finishCast(S.Pyroblast, guid)
	enterCombat()
	cast(S.Fireball)
	cast(S.Fireball)
	leaveCombat()
	local b = bucket()
	eq(b.casts, 3, "casts include the opener")
	near(b.duration, 12.0, "duration includes the opener")
	noErrors()
end)

test("casting out of combat is not recorded", function()
	fresh()
	instant(S.Intellect)
	cast(S.Fireball)
	wait(30)
	enterCombat()
	wait(2)
	leaveCombat()
	eq(ns.Tracker.last, nil, "no fight recorded")
	eq(bucket("session").casts, 0, "session casts")
	noErrors()
end)

test("cancels, movement cancels and enemy interrupts are told apart", function()
	fresh()
	enterCombat()
	cast(S.Fireball)
	cancel(S.Fireball, 1.2, "move")
	cast(S.Fireball)
	cancel(S.Fireball, 2.0, "escape")
	cast(S.Fireball)
	cancel(S.Fireball, 1.0, "kick")
	cast(S.Fireball)
	cancel(S.Scorch, 0.6, "stoponly")
	wait(0.5)                 -- lets the deferred STOP resolve
	cast(S.Fireball)
	cast(S.Fireball)
	leaveCombat()

	local b = bucket()
	eq(b.cancels, 3, "player cancels")
	eq(b.moveCancels, 1, "cancels caused by moving")
	eq(b.interrupts, 1, "enemy interrupts")
	near(b.cancelLost, 1.2 + 2.0 + 0.6, "cast time lost to cancels")
	near(b.interruptLost, 1.0, "cast time lost to interrupts")
	eq(b.completed, 6, "completed")
	eq(b.started, 10, "started")
	eq(b.spells["Scorch"].cancels, 1, "scorch cancel resolved from STOP alone")
	near(ns.Stats.Derive(b).cancelRate, 3 / 10, "cancel rate")
	noErrors()
end)

test("a cast cut short by the target dying is not a cancel", function()
	fresh()
	enterCombat()
	cast(S.Fireball)
	cast(S.Fireball)
	cancel(S.Fireball, 1.5, "escape")
	wait(0.3)
	leaveCombat()
	local b = bucket()
	eq(b.cancels, 0, "cancels")
	eq(b.aborted, 1, "aborted")
	near(b.cancelLost, 0, "cancel time")
	noErrors()
end)

test("key presses during a cast are classified and do not break the cast", function()
	fresh()
	enterCombat()
	local guid = startCast(S.Fireball)
	wait(1.0)
	fail(S.Fireball, 51, "Another action is in progress", false)
	wait(1.0)
	fail(S.Fireball, 51, "Another action is in progress", true)
	wait(1.0)
	finishCast(S.Fireball, guid)
	cast(S.Fireball)
	leaveCombat()

	local b = bucket()
	eq(b.casts, 2, "casts")
	eq(b.cancels, 0, "cancels")
	eq(b.fails, 2, "rejected presses")
	eq(b.failReasons.busy, 2, "classified as busy")
	eq(b.failReasons.other, nil, "nothing left unclassified")
	eq(ns.Stats.Derive(b).realFails, 0, "key spam is not a real failure")
	noErrors()
end)

test("rejected casts are classified by reason", function()
	fresh()
	enterCombat()
	cast(S.Fireball)
	fail(S.Fireball, 50, "Not enough mana", true)
	fail(S.Fireball, 50, "Not enough mana", false)
	fail(S.Fireball, 52, "Out of range.", false)
	fail(S.Fireball, 51, "Can't do that while moving", true)
	fail(S.Fireball, 51, "Target not in line of sight", false)
	mock.fire("UI_ERROR_MESSAGE", 53, "Inventory is full.")   -- unrelated
	cast(S.Fireball)
	leaveCombat()

	local r = bucket().failReasons
	eq(r.resource, 2, "mana")
	eq(r.range, 1, "range")
	eq(r.moving, 1, "moving")
	eq(r.los, 1, "line of sight")
	eq(bucket().fails, 5, "total")
	eq(ns.Stats.Derive(bucket()).realFails, 5, "real failures")
	noErrors()
end)

test("channels: full, clipped, and not double counted", function()
	fresh()
	enterCombat()
	channel(S.ArcaneMissiles)                 -- full 5s
	channel(S.ArcaneMissiles, 2.0)            -- clipped with 3s left
	channel(S.ArcaneMissiles, nil, true)      -- SUCCEEDED before CHANNEL_START
	cast(S.Fireball)
	leaveCombat()

	local b = bucket()
	local am = b.spells["Arcane Missiles"]
	eq(am.casts, 3, "channel casts")
	eq(am.channels, 3, "channels")
	eq(am.instants, 0, "not counted as instants")
	eq(b.channels, 3, "bucket channels")
	eq(b.instants, 0, "bucket instants")
	eq(b.clipped, 1, "clipped")
	near(b.clipLost, 3.0, "channel time lost")
	near(am.castTime, 12.0, "channel time")
	near(b.duration, 15.0, "duration")
	near(b.busy, 15.0, "busy")
	noErrors()
end)

test("hidden procs are ignored and wand shots are kept separate", function()
	fresh()
	enterCombat()
	cast(S.Fireball)
	-- A passive proc: SUCCEEDED with no SENT, not in the spellbook.
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", nextGUID(), S.Ignite)
	mock.fire("START_AUTOREPEAT_SPELL")
	for _ = 1, 4 do
		wait(1.5)
		mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", nextGUID(), S.Shoot)
	end
	mock.fire("STOP_AUTOREPEAT_SPELL")
	cast(S.Fireball)
	leaveCombat()

	local b = bucket()
	eq(b.casts, 2, "only real casts counted")
	eq(b.spells["Ignite"], nil, "proc not recorded")
	eq(b.wandShots, 4, "wand shots")
	near(b.wandTime, 6.0, "wand time")
	noErrors()
end)

test("off-GCD spells do not inflate busy time; Presence of Mind pairing is recorded", function()
	fresh({ talents = FROST_BUILD })
	enterCombat()
	cast(S.Frostbolt)
	instant(S.PoM)                 -- off the GCD, takes no time
	instant(S.Scorch, 1.5)         -- made instant by Presence of Mind
	wait(2.0)
	cast(S.Frostbolt)
	leaveCombat()

	local b = bucket()
	near(b.duration, 2.5 + 1.5 + 2.0 + 2.5, "duration")
	near(b.busy, 2.5 + 1.5 + 2.5, "busy")
	ok(b.pairings["Presence of Mind"] ~= nil, "pairing table")
	eq(b.pairings["Presence of Mind"]["Scorch"], 1, "paired with Scorch")
	noErrors()
end)

test("proc highlights: used and lapsed", function()
	fresh()
	enterCombat()
	cast(S.Fireball)
	mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", S.Pyroblast)
	wait(0.8)
	instant(S.Pyroblast, 1.5)
	mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", S.Pyroblast)
	cast(S.Fireball)
	mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", S.Pyroblast)
	cast(S.Fireball)
	cast(S.Fireball)
	mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", S.Pyroblast)
	leaveCombat()

	local p = bucket().procs["Pyroblast"]
	ok(p ~= nil, "proc row")
	eq(p.shown, 2, "shown")
	eq(p.used, 1, "used")
	eq(p.expired, 1, "lapsed")
	near(p.react, 0.8, "reaction time")
	noErrors()
end)

test("pushback is counted with the time it cost", function()
	fresh()
	enterCombat()
	local guid = startCast(S.Fireball)
	wait(1.0)
	mock.cast.endMs = mock.cast.endMs + 1000
	mock.fire("UNIT_SPELLCAST_DELAYED", "player", guid, S.Fireball)
	wait(1.0)
	mock.cast.endMs = mock.cast.endMs + 500
	mock.fire("UNIT_SPELLCAST_DELAYED", "player", guid, S.Fireball)
	wait(2.5)
	finishCast(S.Fireball, guid)
	cast(S.Fireball)
	leaveCombat()
	local b = bucket()
	eq(b.pushbacks, 2, "pushbacks")
	near(b.pushbackLost, 1.5, "pushback time")
	near(b.spells["Fireball"].castTime, 4.5 + 3.0, "cast time includes pushback")
	noErrors()
end)

test("moving without casting is measured", function()
	fresh()
	enterCombat()
	cast(S.Fireball)
	mock.fire("PLAYER_STARTED_MOVING")
	wait(4.0)
	mock.fire("PLAYER_STOPPED_MOVING")
	cast(S.Fireball)
	wait(2.0)                 -- idle but standing still
	cast(S.Fireball)
	leaveCombat()
	local b = bucket()
	near(b.moveTime, 4.0, "move time")
	near(b.idleMoving, 4.0, "idle while moving")
	eq(b.idleGaps, 2, "gaps")
	noErrors()
end)

---------------------------------------------------------------------------
-- Damage, mana, secrets
---------------------------------------------------------------------------
test("damage is read from the built-in meter after combat", function()
	fresh()
	enterCombat()
	for _ = 1, 5 do cast(S.Fireball) end
	instant(S.FireBlast)
	mock.meter.source = {
		totalAmount = 4200,
		maxAmount = 3600,
		combatSpells = {
			{ spellID = S.Fireball, totalAmount = 3600, amountPerSecond = 218 },
			{ spellID = S.FireBlast, totalAmount = 600, amountPerSecond = 36 },
		},
	}
	leaveCombat()
	eq(bucket().damage, 0, "not yet read")
	wait(1.0)
	local b = bucket()
	eq(b.damage, 4200, "total damage")
	eq(b.spells["Fireball"].damage, 3600, "fireball damage")
	near(ns.Stats.Derive(b).dps, 4200 / 16.5, "dps", 0.5)
	eq(bucket("session").damage, 4200, "merged into the session")
	eq(ns.Damage.status, "ok", "status")

	-- A second fight where the meter shows nothing new must not double count.
	enterCombat()
	for _ = 1, 3 do cast(S.Fireball) end
	leaveCombat()
	wait(1.0)
	eq(bucket("session").damage, 4200, "stale meter data ignored")
	noErrors()
end)

test("secret values in combat never raise and mana is read afterwards", function()
	fresh({ secrets = true })
	enterCombat()
	cast(S.Fireball)
	-- A secret spell ID on an event must be ignored, not indexed.
	mock.fire("UNIT_SPELLCAST_START", "player", nextGUID(), mock.secret())
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", mock.secret(), mock.secret())
	mock.fire("UNIT_SPELLCAST_FAILED", "player", nextGUID(), mock.secret())
	mock.fire("UNIT_SPELLCAST_INTERRUPTED", "player", mock.secret(), S.Fireball, mock.secret())
	mock.fire("UNIT_SPELLCAST_SENT", "player", mock.secret(), mock.secret(), mock.secret())
	mock.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", mock.secret())
	mock.fire("UI_ERROR_MESSAGE", mock.secret(), mock.secret())
	cast(S.Fireball)
	cast(S.Fireball)
	mock.player.mana = 300
	leaveCombat()
	wait(1.0)
	local b = bucket()
	eq(b.casts, 3, "casts")
	eq(b.manaEndN, 1, "mana sampled once")
	near(b.manaEndSum, 0.1, "mana fraction")
	eq(b.manaLowEnds, 1, "ended low")
	noErrors()
end)

---------------------------------------------------------------------------
-- Talents and recommendations
---------------------------------------------------------------------------
test("talents are read from the trait system", function()
	fresh()
	local t = ns.Talents:Get()
	ok(t.ok, "scan succeeded")
	eq(t.signature, "0/31/20", "signature")
	eq(t.primary.name, "Fire", "primary tree")
	eq(ns.Talents:PrimaryIndex(), 2, "primary index")
	eq(ns.Talents:Rank("Improved Scorch"), 3, "talent rank")
	eq(ns.Talents:Rank("Shatter"), 0, "talent not taken")
	eq(t.total, 51, "points spent")
	local actives = {}
	for _, a in ipairs(t.actives) do actives[a.name] = true end
	ok(actives["Combustion"] and actives["Pyroblast"], "active talents found")
	ok(not actives["Ignite"], "passives are not actives")
	noErrors()
end)

-- A repeatable "leveling" session: frost-style casting.
local function frostSession(fights)
	for _ = 1, fights do
		enterCombat()
		for _ = 1, 12 do cast(S.Frostbolt) end
		instant(S.FrostNova)
		for _ = 1, 4 do cast(S.Frostbolt) end
		leaveCombat()
		wait(8)
	end
end

test("the same play gets different advice under different talents", function()
	fresh({ talents = FIRE_BUILD })
	frostSession(5)           -- a little over three minutes of fighting

	local core = findRec("session", "mage-core")
	ok(core ~= nil, "fire build flags frostbolt-only play")
	ok(string.find(core.title, "Fire"), "names the Fire tree: " .. core.title)
	ok(string.find(core.text, "31 points in Fire"), "quotes the talent points")
	ok(findRec("session", "mage-scorch") ~= nil, "Improved Scorch rule is on")
	ok(findRec("session", "mage-icelance-unused") == nil, "no Ice Lance rule without frost procs")

	-- Respec to frost: the talent API changes and the advice follows.
	mock.setTalents(FROST_BUILD)
	mock.fire("TRAIT_CONFIG_UPDATED", 701)
	wait(1)
	eq(ns.Talents:Get().signature, "11/0/31", "new signature")
	ok(findRec("session", "mage-core") == nil, "frost build is happy with frostbolt")
	ok(findRec("session", "mage-scorch") == nil, "Improved Scorch rule is off")
	local lance = findRec("session", "mage-icelance-unused")
	ok(lance ~= nil, "Fingers of Frost switches on the Ice Lance rule")
	ok(string.find(lance.text, "Fingers of Frost"), "names the talent")
	noErrors()
end)

test("the Talents page lists what the build switched on", function()
	fresh({ talents = FIRE_BUILD })
	local list = ns.Advisor:Watching()
	local seen = {}
	for _, item in ipairs(list) do seen[item.talent] = item.what end
	ok(seen["Fire build"], "tree entry")
	ok(seen["Improved Scorch"], "Improved Scorch")
	ok(seen["Heating Up"], "Heating Up")
	ok(seen["Combustion"], "Combustion")
	ok(seen["Burning Soul"], "Burning Soul")
	ok(not seen["Fingers of Frost"], "no frost entries")

	mock.setTalents(FROST_BUILD)
	mock.fire("TRAIT_CONFIG_UPDATED", 701)
	wait(1)
	seen = {}
	for _, item in ipairs(ns.Advisor:Watching()) do seen[item.talent] = item.what end
	ok(seen["Frost build"], "frost tree entry")
	ok(seen["Fingers of Frost"], "Fingers of Frost")
	ok(seen["Presence of Mind"], "Presence of Mind")
	ok(seen["Ice Barrier"], "Ice Barrier")
	ok(not seen["Improved Scorch"], "fire entries gone")
	noErrors()
end)

test("generic advice: uptime, cancels, cooldowns, unspent points", function()
	fresh({ talents = FIRE_BUILD, unspent = 2 })
	for _ = 1, 8 do
		enterCombat()
		for _ = 1, 6 do
			cast(S.Fireball)
			wait(2.5)                        -- habitual pause
		end
		cancel(S.Fireball, 1.5, "move")
		cast(S.Fireball)
		cancel(S.Fireball, 1.0, "move")
		cast(S.Fireball)
		cast(S.Fireball)
		leaveCombat()
		wait(10)
	end

	local d = ns.Stats.Derive(bucket("session"))
	ok(d.uptime < 0.75, "low uptime")
	local uptime = findRec("session", "uptime")
	ok(uptime and uptime.severity >= 2, "uptime flagged")
	ok(string.find(uptime.text, "dead time"), "explains dead time")

	local cancels = findRec("session", "cancels")
	ok(cancels ~= nil, "cancels flagged")
	ok(string.find(cancels.text, "broken by moving"), "attributes cancels to movement")

	local combustion = findRec("session", "cd-combustion")
	ok(combustion ~= nil, "unused Combustion flagged")
	ok(string.find(combustion.text, "never used"), "says it was never used")

	local unspent = findRec("session", "unspent")
	ok(unspent and string.find(unspent.text, "2 talent points"), "unspent points flagged")

	-- Recommendations are ordered most important first.
	local result = ns.Advisor:Evaluate("session")
	for i = 2, #result.recs do
		ok(result.recs[i - 1].severity >= result.recs[i].severity, "sorted by severity")
	end
	ok(string.find(ns.Advisor:Headline("session"), "biggest win"), "headline names the top item")
	noErrors()
end)

test("clean play is praised, not nagged", function()
	fresh({ talents = FIRE_BUILD })
	for _ = 1, 4 do
		enterCombat()
		instant(S.Combustion)
		cast(S.Scorch)
		for _ = 1, 10 do cast(S.Fireball) end
		instant(S.FireBlast)
		leaveCombat()
		wait(6)
	end
	local good = findRec("session", "uptime")
	ok(good and good.severity == 0, "uptime praised")
	ok(findRec("session", "mage-core") == nil, "core spells fine")
	ok(findRec("session", "mage-scorch") == nil, "scorch cast")
	ok(findRec("session", "mage-fireblast") == nil, "fire blast used")
	local clean = findRec("session", "cancels")
	ok(clean and clean.severity == 0, "clean casting praised")
	noErrors()
end)

test("Presence of Mind advice points at the longest spell", function()
	fresh({ talents = FROST_BUILD })
	for _ = 1, 3 do
		enterCombat()
		for _ = 1, 6 do cast(S.Frostbolt) end
		instant(S.PoM)
		instant(S.Scorch, 1.5)
		for _ = 1, 6 do cast(S.Frostbolt) end
		leaveCombat()
		wait(5)
	end
	local rec = findRec("session", "mage-pom")
	ok(rec ~= nil, "PoM pairing flagged")
	ok(string.find(rec.text, "Scorch"), "names what it was spent on")
	ok(string.find(rec.text, "Pyroblast"), "suggests the longest cast")
	noErrors()
end)

test("advice waits for enough data", function()
	fresh()
	enterCombat()
	cast(S.Fireball)
	cast(S.Fireball)
	leaveCombat()
	local result = ns.Advisor:Evaluate("session")
	ok(not result.enough, "not enough data")
	ok(findRec("session", "uptime") == nil, "no stat advice yet")
	ok(string.find(ns.Advisor:Headline("session"), "Fight for a minute"), "headline asks for more data")
	noErrors()
end)

---------------------------------------------------------------------------
-- Other classes and missing APIs
---------------------------------------------------------------------------
test("works for a class with no class module (warrior)", function()
	fresh({
		class = "WARRIOR", className = "Warrior", power = "RAGE",
		talents = {
			{ name = "Arms", talents = { { name = "Deflection", rank = 5, max = 5 } } },
			{ name = "Fury", talents = {
				{ name = "Cruelty", rank = 5, max = 5 },
				{ name = "Bloodrage", rank = 1, max = 1, spellID = 2687, passive = false },
			} },
			{ name = "Protection", talents = {} },
		},
	})
	eq(ns.Advisor:ClassData(), nil, "no class module")
	for _ = 1, 6 do
		enterCombat()
		for _ = 1, 8 do
			instant(S.Heroic)
			wait(1.5)
		end
		leaveCombat()
		wait(5)
	end
	local b = bucket("session")
	eq(b.casts, 48, "abilities counted")
	near(ns.Stats.Derive(b).uptime, 0.5, "uptime", 0.03)
	local uptime = findRec("session", "uptime")
	ok(uptime ~= nil, "uptime advice exists")
	ok(string.find(uptime.text, "resources"), "worded for a non-caster")
	local t = ns.Talents:Get()
	eq(t.signature, "5/6/0", "talent signature")
	eq(t.primary.name, "Fury", "primary tree")
	local watching = ns.Advisor:Watching()
	ok(#watching >= 1 and watching[1].talent == "Bloodrage", "talented active is watched")
	ok(findRec("session", "cd-bloodrage") ~= nil, "unused talented cooldown flagged")
	noErrors()
end)

test("runs when talents cannot be read at all", function()
	fresh({ talents = false })
	ok(not ns.Talents:Get().ok, "no talent data")
	enterCombat()
	for _ = 1, 15 do cast(S.Fireball) end
	leaveCombat()
	ok(findRec("session", "uptime") ~= nil, "generic advice still works")
	ok(findRec("session", "mage-core") == nil, "tree advice stays quiet")
	noErrors()
end)

test("runs without GetSpellBaseCooldown", function()
	fresh({ noBaseCooldown = true, talents = FIRE_BUILD })
	eq(rawget(_G, "GetSpellBaseCooldown"), nil, "API absent")
	near(ns.Spells.GCD("Fireball", S.Fireball), 1.5, "default GCD")
	eq(ns.Spells.GCD("Combustion", S.Combustion), 0, "class data marks off-GCD spells")
	eq(ns.Spells.Cooldown("Combustion", S.Combustion), 180, "class data supplies cooldowns")
	for _ = 1, 6 do
		enterCombat()
		for _ = 1, 10 do cast(S.Fireball) end
		leaveCombat()
		wait(5)
	end
	ok(findRec("session", "cd-combustion") ~= nil, "cooldown advice still works")
	noErrors()
end)

---------------------------------------------------------------------------
-- Persistence
---------------------------------------------------------------------------
test("lifetime stats and history survive a reload", function()
	fresh()
	for _ = 1, 3 do
		enterCombat()
		for _ = 1, 5 do cast(S.Fireball) end
		leaveCombat()
		wait(5)
	end
	eq(#CastCoachCharDB.history, 3, "history entries")
	eq(CastCoachCharDB.lifetime.casts, 15, "lifetime casts")
	near(CastCoachCharDB.history[1].up, 1.0, "history uptime")
	eq(CastCoachCharDB.history[1].sig, "0/31/20", "history records the build")

	fresh({ keepSaved = true })
	eq(bucket("session").casts, 0, "session starts empty")
	eq(bucket("lifetime").casts, 15, "lifetime restored")
	enterCombat()
	for _ = 1, 5 do cast(S.Fireball) end
	leaveCombat()
	eq(bucket("lifetime").casts, 20, "lifetime keeps growing")
	eq(#CastCoachCharDB.history, 4, "history keeps growing")

	SlashCmdList.CASTCOACH("reset")
	eq(bucket("session").casts, 0, "session reset")
	eq(bucket("lifetime").casts, 20, "lifetime kept")
	SlashCmdList.CASTCOACH("reset all")
	eq(bucket("lifetime").casts, 0, "lifetime reset")
	eq(#CastCoachCharDB.history, 0, "history reset")
	noErrors()
end)

test("saved data from an older shape is repaired", function()
	fresh()
	rawset(_G, "CastCoachCharDB", { lifetime = { casts = 4, spells = { Fireball = { name = "Fireball", casts = 4 } } }, history = "bad" })
	fresh({ keepSaved = true })
	local b = bucket("lifetime")
	eq(b.casts, 4, "kept what was valid")
	eq(b.started, 0, "filled in missing counters")
	eq(b.spells["Fireball"].cancels, 0, "filled in missing spell counters")
	eq(type(CastCoachCharDB.history), "table", "history repaired")
	enterCombat()
	for _ = 1, 5 do cast(S.Fireball) end
	leaveCombat()
	eq(bucket("lifetime").spells["Fireball"].casts, 9, "merges into repaired data")
	noErrors()
end)

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------
local function texts(widget, out)
	out = out or {}
	for _, v in pairs(widget) do
		if type(v) == "table" and getmetatable(v) == getmetatable(widget) and v ~= widget.__parent then
			if v.__kind == "FontString" and v.__shown and v.__text ~= "" then out[#out + 1] = v.__text end
		end
	end
	return out
end

test("the window builds and every page renders in every scope and theme", function()
	fresh({ talents = FIRE_BUILD, unspent = 1 })

	-- Empty state first.
	SlashCmdList.CASTCOACH("")
	local frame = rawget(_G, "CastCoachFrame")
	ok(frame ~= nil and frame:IsShown(), "window opens")
	for _, tab in ipairs({ "overview", "spells", "coach", "talents" }) do
		for _, scope in ipairs({ "last", "session", "lifetime" }) do
			ns.db.tab, ns.db.scope = tab, scope
			ns.UI:Refresh()
		end
	end
	noErrors()

	-- With data, including damage.
	for i = 1, 5 do
		enterCombat()
		for _ = 1, 6 do cast(S.Fireball) end
		cancel(S.Fireball, 1.0, "move")
		instant(S.FireBlast)
		channel(S.ArcaneMissiles, 2.0)
		fail(S.Fireball, 50, "Not enough mana", true)
		wait(2.5)
		cast(S.Scorch)
		mock.meter.source = { totalAmount = 5000 * i, combatSpells = { { spellID = S.Fireball, totalAmount = 5000 * i } } }
		leaveCombat()
		wait(5)
	end
	for _, theme in ipairs({ "light", "dark" }) do
		SlashCmdList.CASTCOACH("theme " .. theme)
		eq(ns.db.theme, theme, "theme stored")
		for _, tab in ipairs({ "overview", "spells", "coach", "talents" }) do
			for _, scope in ipairs({ "last", "session", "lifetime" }) do
				ns.db.tab, ns.db.scope = tab, scope
				ns.UI:Refresh()
			end
		end
	end
	wait(1)
	noErrors()

	ok(string.find(frame.greeting.__text, "Merlwyn"), "greets the player: " .. frame.greeting.__text)
	ok(string.find(frame.headline.__text, "You were casting for"), "headline: " .. frame.headline.__text)

	-- Closing and reopening.
	SlashCmdList.CASTCOACH("")
	ok(not frame:IsShown(), "window closes")
	CastCoach_OnAddonCompartmentClick()
	ok(frame:IsShown(), "compartment click opens it")
	noErrors()
end)

test("scale and font commands apply live", function()
	fresh()
	SlashCmdList.CASTCOACH("")
	local frame = rawget(_G, "CastCoachFrame")
	ok(string.find(frame.greeting:GetFont(), "SourceSansPro%-Bold"), "headings use the bundled bold font")
	ok(string.find(frame.headline:GetFont(), "SourceSansPro%-Regular"), "body uses the bundled regular font")
	near(ns.db.scale, 1.15, "default scale")
	near(frame:GetScale(), 1.15, "default scale applied")

	SlashCmdList.CASTCOACH("scale 1.4")
	near(ns.db.scale, 1.4, "scale stored")
	near(frame:GetScale(), 1.4, "scale applied")
	SlashCmdList.CASTCOACH("scale 9")
	near(ns.db.scale, 2, "scale clamped")

	SlashCmdList.CASTCOACH("font game")
	eq(ns.db.font, "game", "font choice stored")
	ok(not string.find(frame.greeting:GetFont(), "SourceSans"), "switches to the game font")
	SlashCmdList.CASTCOACH("font addon")
	ok(string.find(frame.greeting:GetFont(), "SourceSansPro%-Bold"), "switches back")
	noErrors()
end)

test("fonts the client loads lazily are retried until they arrive", function()
	fresh({ lazyFonts = true })
	wait(3)
	SlashCmdList.CASTCOACH("")
	local frame = rawget(_G, "CastCoachFrame")
	eq(ns.Theme:FontSource(), "bundled", "all families loaded after the retry")
	ok(string.find(frame.greeting:GetFont(), "SourceSansPro%-Bold"), "heading font")
	ok(string.find(frame.headline:GetFont(), "SourceSansPro%-Regular"), "body font")
	noErrors()
end)

test("an old saved scale is reset once for the new design", function()
	fresh()
	CastCoachDB.design = nil
	CastCoachDB.scale = 0.8
	fresh({ keepSaved = true })
	near(ns.db.scale, 1.15, "reset to the new default")
	SlashCmdList.CASTCOACH("scale 1.5")
	fresh({ keepSaved = true })
	near(ns.db.scale, 1.5, "a later choice is kept")
	noErrors()
end)

test("falls back to the game font when the client rejects the bundled one", function()
	fresh({ rejectFonts = "%.otf$" })
	SlashCmdList.CASTCOACH("")
	local frame = rawget(_G, "CastCoachFrame")
	local font = frame.greeting:GetFont()
	ok(font ~= nil and not string.find(font, "%.otf$"), "game font in use: " .. tostring(font))
	eq(ns.Theme:FontSource(), "game", "reported font source")
	for _, tab in ipairs({ "overview", "spells", "coach", "talents" }) do
		ns.db.tab = tab
		ns.UI:Refresh()
	end
	noErrors()
end)

test("the combat pill shows live uptime and hides out of combat", function()
	fresh()
	enterCombat()
	local hud = rawget(_G, "CastCoachHUD")
	ok(hud ~= nil and hud:IsShown(), "pill shown in combat")
	cast(S.Fireball)
	cast(S.Fireball)
	wait(0.3)
	near(ns.Tracker:Live().uptime, 6 / 6.3, "live uptime", 0.02)
	ok(string.find(hud.value.__text, "%%"), "pill shows a percentage: " .. hud.value.__text)
	wait(3)
	ok(string.find(hud.detail.__text, "idle"), "pill calls out idling: " .. hud.detail.__text)
	leaveCombat()
	ok(not hud:IsShown(), "pill hidden after combat")

	SlashCmdList.CASTCOACH("hud")
	enterCombat()
	ok(not hud:IsShown(), "pill stays hidden when switched off")
	leaveCombat()
	noErrors()
end)

test("slash commands and chat output", function()
	fresh({ talents = FIRE_BUILD })
	SlashCmdList.CASTCOACH("help")
	ok(#mock.chat >= 5, "help printed")
	for _ = 1, 4 do
		enterCombat()
		for _ = 1, 5 do
			cast(S.Frostbolt)
			wait(3)
		end
		leaveCombat()
		wait(5)
	end
	local before = #mock.chat
	SlashCmdList.CASTCOACH("tips")
	ok(#mock.chat > before, "tips printed")
	local announced = false
	for _, line in ipairs(mock.chat) do
		if string.find(line, "/cc for details") then announced = true end
	end
	ok(announced, "post-fight nudge printed")
	noErrors()
end)

---------------------------------------------------------------------------
-- Run
---------------------------------------------------------------------------
local passed = 0
for _, t in ipairs(tests) do
	local success, err = xpcall(t.fn, function(e) return debug.traceback(tostring(e), 2) end)
	if success then
		passed = passed + 1
		print("  ok    " .. t.name)
	else
		failures[#failures + 1] = t.name
		print("  FAIL  " .. t.name)
		print("        " .. string.gsub(err, "\n", "\n        "))
	end
end

print(string.format("\n%d of %d tests passed, %d checks, API index build %s", passed, #tests, checks, mock.index.build))
if #failures > 0 then os.exit(1) end

-- Spells: spell metadata, the spellbook scan, and cooldown / GCD knowledge.
-- Spells are keyed by name everywhere else in the addon so that ranks of the
-- same spell (and their different spell IDs) fold into one row.

local _, ns = ...

local Spells = {}
ns.Spells = Spells

local nameCache = {}
local known = {}      -- lower-case name -> { id =, name =, passive = }
local knownIDs = {}   -- spellID -> true

local DEFAULT_GCD = 1.5

function Spells.Name(spellID)
	if not ns.usable(spellID) then return nil end
	local cached = nameCache[spellID]
	if cached then return cached end
	local name = ns.str(ns.try(C_Spell.GetSpellName, spellID))
	if name and name ~= "" then
		nameCache[spellID] = name
		return name
	end
	return nil
end

function Spells.Icon(spellID)
	if not spellID then return nil end
	return ns.num(ns.try(C_Spell.GetSpellTexture, spellID))
end

-- Base cast time in seconds (0 for instants), or nil if unknown.
function Spells.BaseCastTime(spellID)
	if not spellID then return nil end
	local info = ns.try(C_Spell.GetSpellInfo, spellID)
	if type(info) ~= "table" then return nil end
	local ms = ns.num(info.castTime)
	if not ms then return nil end
	return math.max(0, ms) / 1000
end

function Spells.IsHarmful(spellID)
	if not spellID then return false end
	return ns.try(C_Spell.IsSpellHarmful, spellID) == true
end

function Spells.IsAutoRepeat(spellID)
	if not spellID then return false end
	return ns.try(C_Spell.IsAutoRepeatSpell, spellID) == true
end

function Spells.IsPassive(spellID)
	if not spellID then return false end
	return ns.try(C_Spell.IsSpellPassive, spellID) == true
end

---------------------------------------------------------------------------
-- Spellbook
---------------------------------------------------------------------------
function Spells.Scan()
	if not (C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines) then return end
	local bank = Enum.SpellBookSpellBank.Player
	local spellType = Enum.SpellBookItemType.Spell

	local newKnown, newIDs = {}, {}
	local lines = ns.num(ns.try(C_SpellBook.GetNumSpellBookSkillLines), 0)
	for i = 1, lines do
		local line = ns.try(C_SpellBook.GetSpellBookSkillLineInfo, i)
		if type(line) == "table" and not line.isGuild then
			local first = (ns.num(line.itemIndexOffset, 0)) + 1
			local last = first + ns.num(line.numSpellBookItems, 0) - 1
			for slot = first, last do
				local item = ns.try(C_SpellBook.GetSpellBookItemInfo, slot, bank)
				if type(item) == "table" and item.itemType == spellType and not item.isOffSpec then
					local name = ns.str(item.name)
					local id = ns.num(item.spellID)
					if name and id then
						newKnown[string.lower(name)] = { id = id, name = name, passive = item.isPassive and true or false }
						newIDs[id] = true
						nameCache[id] = nameCache[id] or name
					end
				end
			end
		end
	end

	known, knownIDs = newKnown, newIDs
	ns:Fire("SPELLS_SCANNED")
end

-- name is matched case-insensitively. Returns the spellbook entry or nil.
function Spells.Known(name)
	if not name then return nil end
	return known[string.lower(name)]
end

function Spells.KnownID(spellID)
	return knownIDs[spellID] == true
end

function Spells.KnownCount()
	local n = 0
	for _ in pairs(known) do n = n + 1 end
	return n
end

function Spells.EachKnown()
	return pairs(known)
end

---------------------------------------------------------------------------
-- Cooldowns and the global cooldown
---------------------------------------------------------------------------
local function classData()
	return ns.Advisor and ns.Advisor:ClassData() or nil
end

-- GetSpellBaseCooldown is an old global that Blizzard's own UI no longer
-- calls, so treat it as optional.
local function baseCooldownAPI(spellID)
	if type(GetSpellBaseCooldown) ~= "function" or not spellID then return nil, nil end
	local cd, gcd = ns.try(GetSpellBaseCooldown, spellID)
	return ns.num(cd), ns.num(gcd)
end

-- Cooldown in seconds for a spell, or nil when nothing is known about it.
function Spells.Cooldown(name, spellID)
	local cdMS = baseCooldownAPI(spellID)
	if cdMS and cdMS > 0 then return cdMS / 1000 end

	local lname = name and string.lower(name)
	if lname and ns.char then
		local learned = ns.char.learned.cooldown[lname]
		if learned then return learned end
	end

	local data = classData()
	if lname and data and data.cooldowns and data.cooldowns[lname] then
		return data.cooldowns[lname]
	end
	return nil
end

-- Seconds of global cooldown a spell triggers (0 when it is off the GCD).
function Spells.GCD(name, spellID)
	local lname = name and string.lower(name)
	local data = classData()
	if lname and data and data.offGCD and data.offGCD[lname] then return 0 end
	if lname and ns.char and ns.char.learned.offGCD[lname] then return 0 end

	local cdMS, gcdMS = baseCooldownAPI(spellID)
	if cdMS and gcdMS then
		if gcdMS <= 0 then return 0 end
		return ns.clamp(gcdMS / 1000, 1, DEFAULT_GCD)
	end
	return DEFAULT_GCD
end

function Spells.LearnOffGCD(name)
	if name and ns.char then
		ns.char.learned.offGCD[string.lower(name)] = true
	end
end

-- Out of combat the game will tell us the real cooldown of anything that is
-- currently recovering. Remember it so cooldown-usage maths works even when
-- GetSpellBaseCooldown is unavailable.
function Spells.LearnCooldowns(bucket)
	if not (ns.char and C_Spell.GetSpellCooldown) then return end
	for name, s in pairs(bucket.spells) do
		if s.id and s.casts > 0 then
			local info = ns.try(C_Spell.GetSpellCooldown, s.id)
			if type(info) == "table" then
				local duration = ns.num(info.duration)
				if duration and duration >= 5 then
					ns.char.learned.cooldown[string.lower(name)] = ns.round(duration, 1)
				end
			end
		end
	end
end

ns:Listen("LOGIN", function()
	Spells.Scan()
end)

local scanQueued = false
ns:On("SPELLS_CHANGED", function()
	if scanQueued then return end
	scanQueued = true
	C_Timer.After(0.5, function()
		scanQueued = false
		Spells.Scan()
	end)
end)

-- A strict stand-in for the WoW Forever client, for running the addon under
-- plain LuaJIT.
--
-- "Strict" means it only offers what the real client offers: every namespaced
-- function, widget method, event and enum value is checked against
-- tests/api_index.lua (generated from Blizzard's API documentation for the
-- target build). Calling anything else raises an error, which fails the test.

local index = dofile("tests/api_index.lua")

local mock = {
	index = index,
	now = 1000,
	timers = {},
	frames = {},
	chat = {},
	errors = {},
	spells = {},      -- spellID -> definition
	spellbook = {},   -- ordered spellIDs
	player = {
		name = "Merlwyn",
		class = "MAGE",
		className = "Mage",
		guid = "Player-5555-0A1B2C3D",
		level = 42,
		mana = 3000,
		manaMax = 3000,
		powerToken = "MANA",
	},
	cast = nil,       -- { startMs, endMs, spellID } while casting
	channel = nil,
	traits = nil,     -- talent configuration (see mock.setTalents)
	meter = { available = true, source = nil },
	cvars = { SpellQueueWindow = "400" },
	secretInCombat = false,
	inCombat = false,
	hasBaseCooldownAPI = true,
}

---------------------------------------------------------------------------
-- Secret values: indexing, arithmetic and concatenation raise, as in game.
---------------------------------------------------------------------------
local secretMeta = {}
local function forbidden() error("attempt to use a secret value", 2) end
for _, event in ipairs({ "__index", "__newindex", "__add", "__sub", "__mul", "__div", "__mod", "__unm", "__concat", "__lt", "__le", "__call", "__len" }) do
	secretMeta[event] = forbidden
end
function mock.secret()
	return setmetatable({}, secretMeta)
end
local function isSecret(v)
	return type(v) == "table" and getmetatable(v) == secretMeta
end

---------------------------------------------------------------------------
-- Widgets
---------------------------------------------------------------------------
local Widget = {}

local function newWidget(kind, name, parent)
	local w = {
		__kind = kind,
		__name = name,
		__parent = parent,
		__scripts = {},
		__events = {},
		__shown = true,
		__width = 0,
		__height = 0,
		__points = {},
		__text = "",
		__fontSize = 12,
	}
	return setmetatable(w, Widget)
end

local impl = {}

function impl:SetScript(script, fn) self.__scripts[script] = fn end
function impl:GetScript(script) return self.__scripts[script] end
function impl:HookScript(script, fn) self.__scripts[script] = fn end

function impl:RegisterEvent(event)
	if not index.events[event] then error("unknown event: " .. tostring(event), 2) end
	self.__events[event] = true
	return true
end
function impl:RegisterUnitEvent(event, ...)
	if not index.events[event] then error("unknown event: " .. tostring(event), 2) end
	local units = {}
	for i = 1, select("#", ...) do units[select(i, ...)] = true end
	self.__events[event] = units
	return true
end
function impl:UnregisterEvent(event) self.__events[event] = nil end

local function fireShown(self, shown)
	if self.__shown == shown then return end
	self.__shown = shown
	local script = self.__scripts[shown and "OnShow" or "OnHide"]
	if script then script(self) end
end
function impl:Show() fireShown(self, true) end
function impl:Hide() fireShown(self, false) end
function impl:SetShown(shown) fireShown(self, shown and true or false) end
function impl:IsShown() return self.__shown end
function impl:IsVisible() return self.__shown end

local function sizeChanged(self)
	local script = self.__scripts.OnSizeChanged
	if script then script(self, self.__width, self.__height) end
end
function impl:SetSize(w, h)
	assert(type(w) == "number" and type(h) == "number", "SetSize needs numbers")
	self.__width, self.__height = w, h
	sizeChanged(self)
end
function impl:SetWidth(w)
	assert(type(w) == "number", "SetWidth needs a number")
	self.__width = w
	sizeChanged(self)
end
function impl:SetHeight(h)
	assert(type(h) == "number", "SetHeight needs a number")
	self.__height = h
	sizeChanged(self)
end
function impl:GetWidth() return self.__width end
function impl:GetHeight() return self.__height end
function impl:GetSize() return self.__width, self.__height end

local POINTS = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 1, CENTER = 1, RIGHT = 1, BOTTOMLEFT = 1, BOTTOM = 1, BOTTOMRIGHT = 1 }
function impl:SetPoint(point, relativeTo, relativePoint, x, y)
	if not POINTS[point] then error("bad anchor point: " .. tostring(point), 2) end
	if type(relativePoint) == "string" and not POINTS[relativePoint] then
		error("bad relative point: " .. tostring(relativePoint), 2)
	end
	self.__points[#self.__points + 1] = { point, relativeTo, relativePoint, x or 0, y or 0 }
end
function impl:SetAllPoints() self.__points = { { "TOPLEFT" }, { "BOTTOMRIGHT" } } end
function impl:ClearAllPoints() self.__points = {} end
function impl:GetPoint(i)
	local p = self.__points[i or 1]
	if not p then return nil end
	return p[1], p[2], p[3] or p[1], p[4] or 0, p[5] or 0
end

function impl:SetText(text)
	if isSecret(text) then error("secret text", 2) end
	assert(text == nil or type(text) == "string" or type(text) == "number", "SetText needs a string")
	self.__text = tostring(text or "")
end
function impl:GetText() return self.__text end
function impl:SetFont(path, size, flags)
	assert(type(path) == "string" and path ~= "", "SetFont needs a font path")
	assert(type(size) == "number" and size > 0, "SetFont needs a size")
	-- mock.rejectFonts simulates a client that cannot load addon font files.
	if mock.rejectFonts and string.find(path, mock.rejectFonts) then return false end
	-- mock.lazyFonts: each file is refused the first time it is requested.
	if mock.lazyFonts and not mock.lazyFonts[path] then
		mock.lazyFonts[path] = true
		return false
	end
	self.__font, self.__fontSize = path, size
	return true
end
function impl:SetScale(scale)
	assert(type(scale) == "number" and scale > 0, "SetScale needs a positive number")
	self.__scale = scale
end
function impl:GetScale() return self.__scale or 1 end
function impl:GetFont() return self.__font or "Fonts\\FRIZQT__.TTF", self.__fontSize, "" end
function impl:GetStringWidth() return #self.__text * self.__fontSize * 0.5 end
function impl:GetStringHeight()
	local line = self.__fontSize * 1.25
	if self.__width > 0 then
		local lines = math.max(1, math.ceil(self:GetStringWidth() / self.__width))
		return lines * line
	end
	return line
end

function impl:SetTexture(texture)
	assert(texture == nil or type(texture) == "string" or type(texture) == "number", "SetTexture needs a path or file id")
	self.__texture = texture
	return true
end
function impl:SetVertexColor(r, g, b, a)
	assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "SetVertexColor needs numbers")
	self.__color = { r, g, b, a }
end
function impl:SetTextColor(r, g, b, a)
	assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "SetTextColor needs numbers")
	self.__color = { r, g, b, a }
end
function impl:SetTextureSliceMargins(l, t, r, b)
	assert(type(l) == "number" and type(t) == "number" and type(r) == "number" and type(b) == "number", "slice margins need numbers")
end
function impl:SetTextureSliceMode(mode)
	assert(type(mode) == "number", "slice mode must be an enum value")
end

function impl:CreateTexture(name, layer, template, sublevel)
	local LAYERS = { BACKGROUND = 1, BORDER = 1, ARTWORK = 1, OVERLAY = 1, HIGHLIGHT = 1 }
	if layer and not LAYERS[layer] then error("bad draw layer: " .. tostring(layer), 2) end
	return newWidget("Texture", name, self)
end
function impl:CreateFontString(name, layer)
	return newWidget("FontString", name, self)
end

function impl:SetScrollChild(child) self.__child = child end
function impl:SetVerticalScroll(offset)
	assert(type(offset) == "number", "SetVerticalScroll needs a number")
	self.__scroll = offset
end
function impl:GetVerticalScroll() return self.__scroll or 0 end

function impl:GetName() return self.__name end
function impl:GetParent() return self.__parent end

-- Any other documented widget method is accepted as a no-op; anything that
-- is not a documented widget method is an error.
Widget.__index = function(self, key)
	local fn = impl[key]
	if fn then
		if not index.methods[key] then error("mock implements undocumented widget method " .. key) end
		return fn
	end
	if index.methods[key] then
		return function() return nil end
	end
	if type(key) == "string" and string.sub(key, 1, 2) == "__" then return nil end
	return nil
end

-- Reading an unknown field must stay nil (addons store their own fields),
-- but *calling* an unknown method should fail loudly. Lua reports that as
-- "attempt to call method 'X' (a nil value)", which the tests surface.

local FRAME_TYPES = { Frame = 1, Button = 1, ScrollFrame = 1, StatusBar = 1, EditBox = 1, Slider = 1, CheckButton = 1 }

local function CreateFrame(frameType, name, parent, template)
	if not FRAME_TYPES[frameType] then error("unsupported frame type in mock: " .. tostring(frameType), 2) end
	local w = newWidget(frameType, name, parent)
	mock.frames[#mock.frames + 1] = w
	if name then rawset(_G, name, w) end
	return w
end

---------------------------------------------------------------------------
-- Clock, timers, events
---------------------------------------------------------------------------
function mock.advance(seconds)
	local target = mock.now + seconds
	while true do
		local best, bestIndex
		for i, timer in ipairs(mock.timers) do
			if timer.at <= target and (not best or timer.at < best.at) then best, bestIndex = timer, i end
		end
		if not best then break end
		table.remove(mock.timers, bestIndex)
		if best.at > mock.now then mock.now = best.at end
		best.fn()
	end
	mock.now = target
	-- OnUpdate for visible frames
	for _, f in ipairs(mock.frames) do
		local onUpdate = f.__scripts.OnUpdate
		if onUpdate and f.__shown then onUpdate(f, seconds) end
	end
end

function mock.fire(event, ...)
	if not index.events[event] then error("test fired unknown event: " .. tostring(event), 2) end
	local unit = ...
	for _, f in ipairs(mock.frames) do
		local registration = f.__events[event]
		if registration and (registration == true or registration[unit]) then
			local handler = f.__scripts.OnEvent
			if handler then handler(f, event, ...) end
		end
	end
end

---------------------------------------------------------------------------
-- Spell data
---------------------------------------------------------------------------
-- def: { name, cast (seconds), harmful, passive, autoRepeat, cooldown (s), gcd (s, default 1.5), icon }
function mock.addSpell(id, def, inBook)
	def.id = id
	if def.gcd == nil then def.gcd = 1.5 end
	mock.spells[id] = def
	if inBook ~= false then mock.spellbook[#mock.spellbook + 1] = id end
	return id
end

local function spellByIdentifier(identifier)
	if isSecret(identifier) then error("secret spell identifier", 3) end
	if type(identifier) == "number" then return mock.spells[identifier] end
	if type(identifier) == "string" then
		for _, def in pairs(mock.spells) do
			if def.name == identifier then return def end
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Talents (trait system)
---------------------------------------------------------------------------
-- trees: { { name = "Arcane", talents = { { name, rank, max, spellID, passive } } }, ... }
local talentSpellIDs, nextTalentSpellID = {}, 800000
function mock.setTalents(trees, unspent)
	local t = { configID = 701, treeID = 51, groups = {}, nodes = {}, entries = {}, definitions = {}, unspent = unspent or 0 }
	local nodeID, entryID, defID = 9000, 20000, 30000
	for i, tree in ipairs(trees) do
		local groupID = 400 + i
		local spent = 0
		for _, talent in ipairs(tree.talents or {}) do
			nodeID, entryID, defID = nodeID + 1, entryID + 1, defID + 1
			local spellID = talent.spellID
			if not spellID then
				-- One stable spell ID per talent name, as in the real client.
				spellID = talentSpellIDs[talent.name]
				if not spellID then
					nextTalentSpellID = nextTalentSpellID + 1
					spellID = nextTalentSpellID
					talentSpellIDs[talent.name] = spellID
				end
				mock.addSpell(spellID, { name = talent.name, cast = 0, passive = talent.passive ~= false }, false)
			end
			t.nodes[#t.nodes + 1] = nodeID
			t.nodes[nodeID] = {
				ID = nodeID,
				activeRank = talent.rank,
				currentRank = talent.rank,
				ranksPurchased = talent.rank,
				maxRanks = talent.max or talent.rank,
				activeEntry = talent.rank > 0 and { entryID = entryID, rank = talent.rank } or nil,
				groupIDs = { 77, groupID },
				entryIDs = { entryID },
			}
			t.entries[entryID] = { definitionID = defID, maxRanks = talent.max or talent.rank }
			t.definitions[defID] = { spellID = spellID }
			spent = spent + talent.rank
		end
		t.groups[i] = { groupID = groupID, treeID = t.treeID, skillLineID = i, orderIndex = i, displayName = tree.name, icon = 136000 + i, spent = spent }
	end
	mock.traits = t
end

---------------------------------------------------------------------------
-- Global environment
---------------------------------------------------------------------------
local G = {}

G.CreateFrame = CreateFrame
G.UIParent = newWidget("Frame", "UIParent")
G.UISpecialFrames = {}
G.SlashCmdList = {}
G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) mock.chat[#mock.chat + 1] = msg end }
G.GameFontNormalLarge = newWidget("Font", "GameFontNormalLarge")
G.ChatFontNormal = setmetatable({ __kind = "Font", __scripts = {}, __events = {}, __points = {}, __text = "", __fontSize = 12, __font = "Fonts\\ARIALN.TTF", __width = 0, __height = 0 }, Widget)

G.strtrim = function(s) return (string.gsub(s, "^%s*(.-)%s*$", "%1")) end
G.tinsert = table.insert
G.date = os.date
G.time = os.time
G.geterrorhandler = function()
	return function(err) mock.errors[#mock.errors + 1] = tostring(err) end
end

G.GetTime = function() return mock.now end
G.issecretvalue = isSecret

G.UnitClass = function(unit) return mock.player.className, mock.player.class, 8 end
G.UnitName = function(unit) return mock.player.name, nil end
G.UnitGUID = function(unit) return mock.player.guid end
G.UnitLevel = function(unit) return mock.player.level end
G.UnitPowerType = function(unit) return 0, mock.player.powerToken end
G.UnitPower = function(unit, powerType)
	if mock.secretInCombat and mock.inCombat then return mock.secret() end
	if powerType == 0 and mock.player.powerToken == "MANA" then return mock.player.mana end
	return 0
end
G.UnitPowerMax = function(unit, powerType)
	if powerType == 0 and mock.player.powerToken == "MANA" then return mock.player.manaMax end
	return 0
end
G.UnitCastingInfo = function(unit)
	local c = mock.cast
	if not c then return nil end
	local def = mock.spells[c.spellID]
	return def.name, def.name, def.icon or 1, c.startMs, c.endMs, c.tradeskill or false, "cast-guid", false, c.spellID
end
G.UnitChannelInfo = function(unit)
	local c = mock.channel
	if not c then return nil end
	local def = mock.spells[c.spellID]
	return def.name, def.name, def.icon or 1, c.startMs, c.endMs, false, false, c.spellID
end
G.GetGameMessageInfo = function(messageType)
	return mock.messageIDs and mock.messageIDs[messageType] or nil
end
G.GetSpellBaseCooldown = function(spellID)
	local def = mock.spells[spellID]
	if not def then return nil end
	return (def.cooldown or 0) * 1000, (def.gcd or 0) * 1000
end

G.C_Timer = {
	After = function(seconds, fn)
		assert(type(seconds) == "number" and type(fn) == "function", "C_Timer.After(seconds, fn)")
		mock.timers[#mock.timers + 1] = { at = mock.now + seconds, fn = fn }
	end,
}

G.C_CVar = {
	GetCVar = function(name) return mock.cvars[name] end,
}

G.C_Spell = {
	GetSpellName = function(id) local d = spellByIdentifier(id); return d and d.name or nil end,
	GetSpellTexture = function(id) local d = spellByIdentifier(id); return d and (d.icon or 135812) or nil end,
	GetSpellInfo = function(id)
		local d = spellByIdentifier(id)
		if not d then return nil end
		return { name = d.name, iconID = d.icon or 135812, originalIconID = d.icon or 135812, castTime = (d.cast or 0) * 1000, minRange = 0, maxRange = 30, spellID = d.id }
	end,
	IsSpellHarmful = function(id) local d = spellByIdentifier(id); return d and d.harmful == true or false end,
	IsSpellPassive = function(id) local d = spellByIdentifier(id); return d and d.passive == true or false end,
	IsAutoRepeatSpell = function(id) local d = spellByIdentifier(id); return d and d.autoRepeat == true or false end,
	GetSpellCooldown = function(id)
		local d = spellByIdentifier(id)
		if not d then return nil end
		if mock.inCombat and mock.secretInCombat then
			return { startTime = mock.secret(), duration = mock.secret(), isEnabled = true, modRate = 1 }
		end
		local remaining = d.cooldownUntil and (d.cooldownUntil > mock.now)
		return { startTime = remaining and (d.cooldownUntil - d.cooldown) or 0, duration = remaining and d.cooldown or 0, isEnabled = true, modRate = 1 }
	end,
}

G.C_SpellBook = {
	GetNumSpellBookSkillLines = function() return 1 end,
	GetSpellBookSkillLineInfo = function(i)
		if i ~= 1 then return nil end
		return { name = "Spells", iconID = 1, itemIndexOffset = 0, numSpellBookItems = #mock.spellbook, isGuild = false, shouldHide = false }
	end,
	GetSpellBookItemInfo = function(slot, bank)
		assert(bank == index.enums.SpellBookSpellBank.Player, "expected the player spell bank")
		local id = mock.spellbook[slot]
		local d = id and mock.spells[id]
		if not d then return nil end
		return { actionID = id, spellID = id, itemType = index.enums.SpellBookItemType.Spell, name = d.name, subName = "", iconID = d.icon or 1, isPassive = d.passive == true, isOffSpec = false, skillLineIndex = 1 }
	end,
}

G.C_SpecializationInfo = {
	GetActiveSpecGroup = function() return 1 end,
	GetCombatConfigIDForSpecGroup = function(group) return mock.traits and mock.traits.configID or nil end,
}

G.C_ClassTalents = {
	GetActiveConfigID = function() return mock.traits and mock.traits.configID or nil end,
}

G.C_Traits = {
	GetConfigInfo = function(configID)
		local t = mock.traits
		if not t or configID ~= t.configID then return nil end
		return { ID = t.configID, type = 1, name = "Talents", treeIDs = { t.treeID }, usesSharedActionBars = false }
	end,
	GetTreeNodes = function(treeID)
		local t = mock.traits
		local out = {}
		if t and treeID == t.treeID then
			for i, id in ipairs(t.nodes) do out[i] = id end
		end
		return out
	end,
	GetNodeInfo = function(configID, nodeID) return mock.traits and mock.traits.nodes[nodeID] or nil end,
	GetEntryInfo = function(configID, entryID) return mock.traits and mock.traits.entries[entryID] or nil end,
	GetDefinitionInfo = function(definitionID) return mock.traits and mock.traits.definitions[definitionID] or nil end,
	GetGroupDisplayInfoByTreeID = function(treeID)
		local out = {}
		if mock.traits then
			for i, g in ipairs(mock.traits.groups) do out[i] = g end
		end
		return out
	end,
	GetGroupCurrencyInfo = function(configID, groupIDs)
		local out = {}
		for _, groupID in ipairs(groupIDs) do
			for _, g in ipairs(mock.traits.groups) do
				if g.groupID == groupID then
					out[#out + 1] = { traitNodeGroupID = groupID, currencyInfos = { { traitCurrencyID = 1, quantity = 0, spent = g.spent } } }
				end
			end
		end
		return out
	end,
	GetTreeCurrencyInfo = function(configID, treeID, excludeStaged)
		return { { traitCurrencyID = 1, quantity = mock.traits.unspent, spent = 0 } }
	end,
}

G.C_DamageMeter = {
	IsDamageMeterAvailable = function() return mock.meter.available, "" end,
	GetCombatSessionSourceFromType = function(sessionType, meterType, guid)
		assert(sessionType == index.enums.DamageMeterSessionType.Current, "expected the current session")
		assert(meterType == index.enums.DamageMeterType.DamageDone, "expected damage done")
		assert(guid == mock.player.guid, "expected the player GUID")
		if mock.inCombat then return { totalAmount = mock.secret(), combatSpells = {} } end
		return mock.meter.source
	end,
	GetAvailableCombatSessions = function() return {} end,
	GetCombatSessionSourceFromID = function() return nil end,
}

G.Enum = index.enums

-- Verify the mock itself only offers documented API.
local UNDOCUMENTED_OK = {
	CreateFrame = true, UIParent = true, UISpecialFrames = true, SlashCmdList = true, DEFAULT_CHAT_FRAME = true,
	GameFontNormalLarge = true, ChatFontNormal = true, strtrim = true, tinsert = true, date = true, time = true,
	geterrorhandler = true, GetSpellBaseCooldown = true, Enum = true,
}
for name, value in pairs(G) do
	if type(value) == "table" and string.sub(name, 1, 2) == "C_" then
		for fn in pairs(value) do
			if not index.globals[name .. "." .. fn] then error("mock offers undocumented API " .. name .. "." .. fn) end
		end
	elseif type(value) == "function" and not UNDOCUMENTED_OK[name] and not index.globals[name] then
		error("mock offers undocumented global " .. name)
	end
end

-- Globals the addon is allowed to probe for and find missing.
local OPTIONAL = {
	GetSpellBaseCooldown = true,
	CastCoachDB = true, CastCoachCharDB = true, CastCoachFrame = true, CastCoachHUD = true,
}
-- Localised error strings are looked up with rawget, which bypasses this.

function mock.install()
	for name, value in pairs(G) do rawset(_G, name, value) end
	if not mock.hasBaseCooldownAPI then rawset(_G, "GetSpellBaseCooldown", nil) end
	setmetatable(_G, {
		__index = function(_, key)
			if OPTIONAL[key] then return nil end
			error("addon read an undefined global: " .. tostring(key), 2)
		end,
	})
end

-- Loads the addon exactly as the client would: files in TOC order, each
-- called with (addonName, sharedTable).
function mock.loadAddon(dir, addonName)
	local ns = {}
	local toc = assert(io.open(dir .. "/" .. addonName .. ".toc"))
	local files = {}
	mock.toc = {}
	for line in toc:lines() do
		line = string.gsub(line, "\r", "")
		local key, value = string.match(line, "^## ([%w%-]+):%s*(.-)%s*$")
		if key then
			mock.toc[key] = value
		elseif line ~= "" and string.sub(line, 1, 1) ~= "#" then
			files[#files + 1] = (string.gsub(line, "\\", "/"))
		end
	end
	toc:close()
	for _, file in ipairs(files) do
		local chunk = assert(loadfile(dir .. "/" .. file))
		chunk(addonName, ns)
	end
	mock.ns = ns
	mock.files = files
	return ns
end

-- Convenience: the login sequence.
function mock.login(addonName)
	mock.fire("ADDON_LOADED", addonName, false)
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
	mock.advance(5)
end

return mock

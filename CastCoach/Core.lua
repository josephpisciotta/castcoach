-- CastCoach: casting stats and talent-aware coaching.
-- Built for WoW Forever (1.60.x, interface 16001), which runs the modern UI
-- codebase: the combat log is closed to addons, so everything here is derived
-- from the player's own UNIT_SPELLCAST_* events (never secret for the player),
-- the trait-based talent API, and the built-in damage meter after each fight.

local ADDON, ns = ...

ns.name = ADDON
ns.version = "1.1.0"

---------------------------------------------------------------------------
-- Secret-value safety
-- Forever inherits Midnight's "secret values". Anything that might be secret
-- is funnelled through these helpers before it is compared, indexed or used
-- in arithmetic. issecretvalue must be called before any comparison.
---------------------------------------------------------------------------
local issecretvalue = issecretvalue

function ns.usable(v)
	if issecretvalue and issecretvalue(v) then return false end
	return v ~= nil
end

function ns.num(v, default)
	if issecretvalue and issecretvalue(v) then return default end
	if type(v) == "number" then return v end
	return default
end

function ns.str(v, default)
	if issecretvalue and issecretvalue(v) then return default end
	if type(v) == "string" then return v end
	return default
end

-- Calls fn(...) and swallows errors; used for APIs that may be missing or
-- restricted on some builds. Returns nil on failure.
function ns.try(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, a, b, c, d, e, f, g, h, i = pcall(fn, ...)
	if ok then return a, b, c, d, e, f, g, h, i end
	return nil
end

---------------------------------------------------------------------------
-- Small utilities
---------------------------------------------------------------------------
function ns.clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

function ns.round(v, places)
	local m = 10 ^ (places or 0)
	return math.floor(v * m + 0.5) / m
end

function ns.lower(s)
	return type(s) == "string" and string.lower(s) or s
end

-- 83 -> "1m 23s", 12.4 -> "12.4s"
function ns.fmtTime(sec)
	sec = sec or 0
	if sec < 60 then
		if sec < 10 then return string.format("%.1fs", sec) end
		return string.format("%ds", math.floor(sec + 0.5))
	end
	local m = math.floor(sec / 60)
	local s = math.floor(sec - m * 60 + 0.5)
	if s == 60 then m = m + 1; s = 0 end
	if m >= 60 then
		local h = math.floor(m / 60)
		return string.format("%dh %dm", h, m - h * 60)
	end
	return string.format("%dm %02ds", m, s)
end

-- 1234567 -> "1.23M", 15234 -> "15.2k"
function ns.fmtNum(n)
	n = n or 0
	if n >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if n >= 1e4 then return string.format("%.1fk", n / 1e3) end
	return string.format("%d", math.floor(n + 0.5))
end

function ns.fmtPct(frac)
	return string.format("%d%%", math.floor((frac or 0) * 100 + 0.5))
end

function ns.plural(n, one, many)
	if n == 1 then return "1 " .. one end
	return string.format("%d %s", n, many or (one .. "s"))
end

---------------------------------------------------------------------------
-- Event dispatch (game events) and internal messages
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
local handlers = {}
ns.eventFrame = frame

local function dispatch(list, ...)
	for i = 1, #list do
		local ok, err = pcall(list[i], ...)
		if not ok then
			local handler = geterrorhandler and geterrorhandler()
			if handler then handler(err) end
		end
	end
end

-- Registers fn for a game event. Pass unit to use a unit-filtered
-- registration (cheaper, and it means handlers never see other units).
function ns:On(event, fn, unit)
	local list = handlers[event]
	if not list then
		list = {}
		handlers[event] = list
		if unit then
			pcall(frame.RegisterUnitEvent, frame, event, unit)
		else
			pcall(frame.RegisterEvent, frame, event)
		end
	end
	list[#list + 1] = fn
end

frame:SetScript("OnEvent", function(_, event, ...)
	local list = handlers[event]
	if list then dispatch(list, ...) end
end)

local listeners = {}

function ns:Listen(message, fn)
	local list = listeners[message]
	if not list then
		list = {}
		listeners[message] = list
	end
	list[#list + 1] = fn
end

function ns:Fire(message, ...)
	local list = listeners[message]
	if list then dispatch(list, ...) end
end

function ns:Print(msg)
	local chat = DEFAULT_CHAT_FRAME
	if chat and chat.AddMessage then
		chat:AddMessage("|cff1ed760CastCoach|r  " .. tostring(msg))
	end
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local DEFAULTS = {
	theme = "dark",
	scale = 1.15,
	font = "bundled",
	hud = true,
	scope = "session",
	tab = "overview",
	announce = true,
}

local function applyDefaults(dst, src)
	for k, v in pairs(src) do
		if dst[k] == nil then dst[k] = v end
	end
end

ns:On("ADDON_LOADED", function(name)
	if name ~= ADDON then return end

	if type(CastCoachDB) ~= "table" then CastCoachDB = {} end
	if type(CastCoachCharDB) ~= "table" then CastCoachCharDB = {} end
	-- The 1.1 redesign is sized differently; start everyone at its default
	-- scale once, then leave their choice alone.
	if CastCoachDB.design ~= 2 then
		CastCoachDB.design = 2
		CastCoachDB.scale = nil
		CastCoachDB.pos = nil
	end
	applyDefaults(CastCoachDB, DEFAULTS)

	local char = CastCoachCharDB
	if type(char.history) ~= "table" then char.history = {} end
	if type(char.learned) ~= "table" then char.learned = {} end
	if type(char.learned.cooldown) ~= "table" then char.learned.cooldown = {} end
	if type(char.learned.offGCD) ~= "table" then char.learned.offGCD = {} end

	ns.db = CastCoachDB
	ns.char = char
	ns:Fire("INIT")
end)

ns:On("PLAYER_LOGIN", function()
	local _, classFile = UnitClass("player")
	ns.class = ns.str(classFile, "UNKNOWN")
	ns.playerName = ns.str(UnitName("player"), "adventurer")
	ns.playerGUID = ns.str(UnitGUID("player"), nil)
	ns:Fire("LOGIN")
end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function help()
	ns:Print("commands:")
	ns:Print("  /cc  -  open or close the window")
	ns:Print("  /cc hud  -  toggle the in-combat pill")
	ns:Print("  /cc theme dark||light  -  switch palette")
	ns:Print("  /cc scale 1.2  -  make everything bigger or smaller (0.6 to 2)")
	ns:Print("  /cc font  -  switch between the addon font and the game font")
	ns:Print("  /cc reset  -  clear this session's stats")
	ns:Print("  /cc reset all  -  clear lifetime stats for this character")
	ns:Print("  /cc tips  -  print the top tips to chat")
end

-- Opens or closes the window. A failure is reported in chat instead of
-- disappearing into the game's (usually hidden) error handler.
local function toggleWindow()
	if not ns.UI then return end
	local ok, err = pcall(ns.UI.Toggle, ns.UI)
	if not ok then ns:Print("could not open the window: " .. tostring(err)) end
end

local function slash(msg)
	msg = string.lower(strtrim(msg or ""))
	local cmd, rest = string.match(msg, "^(%S*)%s*(.-)$")

	if cmd == "" or cmd == "show" or cmd == "toggle" then
		toggleWindow()
	elseif cmd == "hud" then
		ns.db.hud = not ns.db.hud
		ns:Fire("SETTINGS")
		ns:Print("combat pill " .. (ns.db.hud and "on" or "off"))
	elseif cmd == "theme" then
		if rest == "light" or rest == "dark" then
			ns.db.theme = rest
		else
			ns.db.theme = (ns.db.theme == "dark") and "light" or "dark"
		end
		ns:Fire("SETTINGS")
		ns:Print("theme: " .. ns.db.theme)
	elseif cmd == "scale" then
		local value = tonumber(rest)
		if value then
			ns.db.scale = ns.clamp(value, 0.6, 2)
			ns:Fire("SETTINGS")
		end
		ns:Print(string.format("scale: %.2f (use /cc scale 0.6 to 2)", ns.db.scale or 1))
	elseif cmd == "font" then
		if rest == "game" or rest == "addon" then
			ns.db.font = (rest == "game") and "game" or "bundled"
		else
			ns.db.font = (ns.db.font == "game") and "bundled" or "game"
		end
		ns:Fire("SETTINGS")
		if ns.Theme then ns.Theme:RetryFonts() end
		ns:Print("font: " .. ((ns.db.font == "game") and "game" or "addon") .. (ns.Theme and ("  (" .. ns.Theme:FontReport() .. ")") or ""))
	elseif cmd == "reset" then
		if ns.Tracker then ns.Tracker:Reset(rest == "all") end
		ns:Print(rest == "all" and "lifetime stats cleared" or "session stats cleared")
	elseif cmd == "tips" then
		if ns.Advisor then ns.Advisor:PrintTop(3) end
	elseif cmd == "debug" then
		ns.debug = not ns.debug
		ns:Print("debug " .. (ns.debug and "on" or "off"))
		ns:Print(string.format("version %s, font %s, theme %s, scale %.2f, window %s",
			tostring(ns.version), ns.Theme and ns.Theme:FontReport() or "?", tostring(ns.db.theme), ns.db.scale or 1,
			(ns.UI and ns.UI:IsShown()) and "open" or "closed"))
	else
		help()
	end
end

SLASH_CASTCOACH1 = "/castcoach"
SLASH_CASTCOACH2 = "/cc"
SlashCmdList["CASTCOACH"] = slash

-- Minimap addon-compartment entry (declared in the TOC).
function CastCoach_OnAddonCompartmentClick()
	toggleWindow()
end

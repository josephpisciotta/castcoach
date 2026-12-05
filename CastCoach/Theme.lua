-- Theme: the look of a modern music app. Near-black surfaces, white type in
-- a bold sans, one bright green accent, fully rounded chips and buttons.
-- Everything is sized generously, because the game's interface is usually
-- scaled down on high-resolution displays.

local ADDON, ns = ...

local Theme = {}
ns.Theme = Theme

local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"

local function hex(h, a)
	local r = tonumber(string.sub(h, 1, 2), 16) / 255
	local g = tonumber(string.sub(h, 3, 4), 16) / 255
	local b = tonumber(string.sub(h, 5, 6), 16) / 255
	return { r, g, b, a or 1 }
end

local PALETTES = {
	dark = {
		bg = hex("121212"),
		surface = hex("1C1C1C"),
		raised = hex("2A2A2A"),
		border = hex("2A2A2A"),
		text = hex("FFFFFF"),
		soft = hex("E2E2E2"),
		muted = hex("B3B3B3"),
		faint = hex("9A9A9A"),
		accent = hex("1ED760"),
		onAccent = hex("000000"),
		good = hex("1ED760"),
		warn = hex("FFA42B"),
		bad = hex("F3727F"),
		track = hex("4D4D4D"),
		chip = hex("2A2A2A"),
		chipHover = hex("3A3A3A"),
		chipText = hex("FFFFFF"),
		chipOn = hex("FFFFFF"),
		chipOnText = hex("000000"),
	},
	light = {
		bg = hex("FFFFFF"),
		surface = hex("F2F2F2"),
		raised = hex("E2E2E2"),
		border = hex("E2E2E2"),
		text = hex("121212"),
		soft = hex("2A2A2A"),
		muted = hex("4D4D4D"),
		faint = hex("6A6A6A"),
		accent = hex("12843B"),
		onAccent = hex("FFFFFF"),
		good = hex("12843B"),
		warn = hex("A35A00"),
		bad = hex("C8102E"),
		track = hex("CFCFCF"),
		chip = hex("E2E2E2"),
		chipHover = hex("D2D2D2"),
		chipText = hex("121212"),
		chipOn = hex("121212"),
		chipOnText = hex("FFFFFF"),
	},
}

local palette = PALETTES.dark
local registry = {}

---------------------------------------------------------------------------
-- Fonts
---------------------------------------------------------------------------
-- Source Sans (SIL Open Font License) ships with the addon. If the client
-- refuses a bundled file, or the player prefers it ("/cc font"), the game's
-- own fonts are used instead.
local BUNDLED = {
	display = MEDIA .. "SourceSansPro-Bold.otf",
	strong = MEDIA .. "SourceSansPro-Semibold.otf",
	body = MEDIA .. "SourceSansPro-Regular.otf",
}

local function fontPath(fontObject, fallback)
	if fontObject and fontObject.GetFont then
		local path = fontObject:GetFont()
		if type(path) == "string" and path ~= "" then return path end
	end
	return fallback
end

-- Resolved lazily: the game's font objects exist by the time we build UI.
local gameFonts
local function resolveGameFonts()
	if not gameFonts then
		local heading = fontPath(GameFontNormalLarge, "Fonts\\FRIZQT__.TTF")
		gameFonts = {
			display = heading,
			strong = heading,
			body = fontPath(ChatFontNormal, "Fonts\\ARIALN.TTF"),
		}
	end
	return gameFonts
end

-- Families the client refused to load from the addon folder.
local broken = {}
local texts = {}

local function wantBundled()
	return not (ns.db and ns.db.font == "game")
end

-- The client loads font files on first use and refuses the request that
-- triggers the load, so a refused family is tried again a little later.
local MAX_RETRIES = 5
local retries, retryQueued = 0, false
local function scheduleRetry()
	if retryQueued or retries >= MAX_RETRIES then return end
	retryQueued = true
	retries = retries + 1
	C_Timer.After(0.5 * retries, function()
		retryQueued = false
		Theme:ApplyFonts(true)
	end)
end

local function applyFont(fs, family, size)
	if wantBundled() and not broken[family] then
		local ok = fs:SetFont(BUNDLED[family], size, "")
		if ok ~= false then return end
		broken[family] = true
		scheduleRetry()
	end
	local game = resolveGameFonts()
	fs:SetFont(game[family] or game.body, size, "")
end

-- "bundled" when every family comes from the addon, "game" when none does,
-- otherwise "mixed".
function Theme:FontSource()
	if not wantBundled() then return "game" end
	local failed, total = 0, 0
	for family in pairs(BUNDLED) do
		total = total + 1
		if broken[family] then failed = failed + 1 end
	end
	if failed == 0 then return "bundled" end
	return (failed == total) and "game" or "mixed"
end

-- One line per family for "/cc debug".
function Theme:FontReport()
	local parts = {}
	for _, family in ipairs({ "display", "strong", "body" }) do
		parts[#parts + 1] = family .. " " .. ((wantBundled() and not broken[family]) and "addon" or "game")
	end
	return table.concat(parts, ", ")
end

---------------------------------------------------------------------------
-- Colour
---------------------------------------------------------------------------
function Theme:Get(token)
	return palette[token] or palette.text
end

function Theme:RGBA(token, alpha)
	local c = palette[token] or palette.text
	return c[1], c[2], c[3], alpha or c[4]
end

-- "|cffRRGGBB" escape for inline coloured text.
function Theme:Code(token)
	local c = palette[token] or palette.text
	return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

local function paint(entry)
	local r, g, b, a = Theme:RGBA(entry.token, entry.alpha)
	if entry.kind == "text" then
		entry.obj:SetTextColor(r, g, b, a)
	else
		entry.obj:SetVertexColor(r, g, b, a)
	end
end

-- Colours obj from a palette token and keeps it in sync when the theme
-- changes. Re-registering the same object just changes its token.
function Theme:Tint(obj, token, alpha, kind)
	local entry = registry[obj]
	if not entry then
		entry = { obj = obj }
		registry[obj] = entry
	end
	entry.token = token
	entry.alpha = alpha
	entry.kind = kind or "texture"
	paint(entry)
end

function Theme:Apply(name)
	palette = PALETTES[name] or PALETTES.dark
	for _, entry in pairs(registry) do paint(entry) end
end

-- Re-applies fonts to every text. retry gives refused files another chance.
local lastWanted
function Theme:ApplyFonts(retry)
	local wanted = wantBundled()
	if retry then broken = {} end
	if wanted == lastWanted and not retry then return end
	lastWanted = wanted
	for fs, info in pairs(texts) do applyFont(fs, info.family, info.size) end
end

---------------------------------------------------------------------------
-- Building blocks
---------------------------------------------------------------------------
local function sliced(parent, layer, file, margin, sublevel)
	local tex = parent:CreateTexture(nil, layer, nil, sublevel or 0)
	tex:SetTexture(MEDIA .. file)
	tex:SetTextureSliceMargins(margin, margin, margin, margin)
	tex:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched)
	tex:SetAllPoints(parent)
	return tex
end

-- A rounded card: a filled surface, no outline.
function Theme:Card(parent, fillToken)
	local card = CreateFrame("Frame", nil, parent)
	card.fill = sliced(card, "BACKGROUND", "card.tga", 12, 0)
	self:Tint(card.fill, fillToken or "surface")
	return card
end

-- Decorates an existing frame as a rounded panel with a hairline edge.
function Theme:Panel(frame, fillToken, borderToken)
	frame.fill = sliced(frame, "BACKGROUND", "card.tga", 12, 0)
	frame.border = sliced(frame, "BORDER", "ring.tga", 12, 0)
	self:Tint(frame.fill, fillToken or "bg")
	self:Tint(frame.border, borderToken or "border")
	return frame
end

-- A rounded highlight behind a row, shown while the mouse is over it.
function Theme:Hover(frame, token)
	local tex = sliced(frame, "BACKGROUND", "card.tga", 12, 0)
	self:Tint(tex, token or "raised")
	tex:Hide()
	frame:EnableMouse(true)
	frame:SetScript("OnEnter", function() tex:Show() end)
	frame:SetScript("OnLeave", function() tex:Hide() end)
	return tex
end

-- A fully rounded shape for chips and the combat readout.
function Theme:Pill(parent, layer, token, alpha)
	local tex = parent:CreateTexture(nil, layer or "BACKGROUND")
	tex:SetTexture(MEDIA .. "pill.tga")
	tex:SetTextureSliceMargins(15, 15, 15, 15)
	tex:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched)
	self:Tint(tex, token or "chip", alpha)
	return tex
end

-- A thin rounded bar (used for tracks and fills).
function Theme:Bar(parent, layer, token, alpha, sublevel)
	local tex = parent:CreateTexture(nil, layer or "ARTWORK", nil, sublevel or 0)
	tex:SetTexture(MEDIA .. "bar.tga")
	tex:SetTextureSliceMargins(3, 3, 3, 3)
	tex:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched)
	self:Tint(tex, token or "track", alpha)
	return tex
end

function Theme:Dot(parent, size, token)
	local tex = parent:CreateTexture(nil, "ARTWORK")
	tex:SetTexture(MEDIA .. "dot.tga")
	tex:SetSize(size or 10, size or 10)
	self:Tint(tex, token or "accent")
	return tex
end

-- family: "display" (bold) | "strong" (semibold) | "body" (regular, default)
function Theme:Text(parent, size, token, family, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	family = BUNDLED[family] and family or "body"
	size = size or 15
	texts[fs] = { family = family, size = size }
	applyFont(fs, family, size)
	fs:SetJustifyH(justify or "LEFT")
	fs:SetJustifyV("TOP")
	fs:SetWordWrap(true)
	self:Tint(fs, token or "text", nil, "text")
	return fs
end

-- A chip: a pill that is always visible and inverts when selected.
-- variant "accent" selects in green instead of white.
function Theme:Button(parent, label, onClick, variant)
	local button = CreateFrame("Button", nil, parent)
	button.bg = self:Pill(button, "BACKGROUND", "chip")
	button.bg:SetAllPoints(button)
	button.text = self:Text(button, 15, "chipText", "strong", "CENTER")
	button.text:SetPoint("CENTER", button, "CENTER", 0, 0)
	button.text:SetText(label)
	button:SetSize(math.max(34, button.text:GetStringWidth() + 36), 34)

	local onFill = (variant == "accent") and "accent" or "chipOn"
	local onText = (variant == "accent") and "onAccent" or "chipOnText"

	local function repaint(self)
		if self.selected then
			Theme:Tint(self.bg, onFill)
			Theme:Tint(self.text, onText, nil, "text")
		else
			Theme:Tint(self.bg, self.hovering and "chipHover" or "chip")
			Theme:Tint(self.text, "chipText", nil, "text")
		end
	end

	function button:SetSelected(selected)
		self.selected = selected and true or false
		repaint(self)
	end

	button:SetScript("OnEnter", function(self)
		self.hovering = true
		repaint(self)
	end)
	button:SetScript("OnLeave", function(self)
		self.hovering = false
		repaint(self)
	end)
	button:SetScript("OnClick", function(self)
		if onClick then onClick(self) end
	end)
	return button
end

-- A vertically scrolling region with a slim thumb. Returns the scroll frame;
-- put content in scroll.child and call scroll:SetContentHeight(h).
function Theme:Scroll(parent)
	local scroll = CreateFrame("ScrollFrame", nil, parent)
	local child = CreateFrame("Frame", nil, scroll)
	child:SetSize(10, 10)
	scroll:SetScrollChild(child)
	scroll.child = child

	local thumb = self:Bar(scroll, "OVERLAY", "muted", 0.6)
	thumb:SetWidth(6)
	thumb:Hide()
	scroll.thumb = thumb

	local function update(self)
		local view = self:GetHeight()
		local content = self.contentHeight or view
		local range = math.max(0, content - view)
		local offset = ns.clamp(self.offset or 0, 0, range)
		self.offset = offset
		self:SetVerticalScroll(offset)
		if range <= 0 or view <= 0 then
			self.thumb:Hide()
			return
		end
		local thumbHeight = math.max(32, view * view / content)
		local travel = view - thumbHeight
		self.thumb:ClearAllPoints()
		self.thumb:SetHeight(thumbHeight)
		self.thumb:SetPoint("TOPRIGHT", self, "TOPRIGHT", 2, -(travel * offset / range))
		self.thumb:Show()
	end

	function scroll:SetContentHeight(height)
		self.contentHeight = height
		self.child:SetHeight(math.max(height, 1))
		update(self)
	end

	function scroll:ScrollToTop()
		self.offset = 0
		update(self)
	end

	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		self.offset = (self.offset or 0) - delta * 56
		update(self)
	end)
	scroll:SetScript("OnSizeChanged", function(self, width)
		self.child:SetWidth(math.max(width or 1, 1))
		update(self)
	end)
	return scroll
end

-- Asks for each font once at load, so the files are ready by the time the
-- window is first opened.
local function preloadFonts()
	local holder = CreateFrame("Frame", nil, UIParent)
	holder:SetSize(1, 1)
	holder:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
	holder:Hide()
	for _, family in ipairs({ "display", "strong", "body" }) do
		Theme:Text(holder, 14, "text", family)
	end
end

-- Called when the player asks for the addon font again: start retries over.
function Theme:RetryFonts()
	retries = 0
	self:ApplyFonts(true)
end

ns:Listen("INIT", function()
	Theme:Apply(ns.db.theme)
	preloadFonts()
end)

ns:Listen("SETTINGS", function()
	Theme:Apply(ns.db.theme)
	Theme:ApplyFonts()
end)

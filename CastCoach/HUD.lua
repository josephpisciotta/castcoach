-- HUD: a small pill shown during combat with live cast uptime, so the one
-- number that matters most is visible while it can still be changed.

local _, ns = ...

local Theme = ns.Theme

local HUD = {}
ns.HUD = HUD

local pill
local elapsedSince = 0

local function update()
	local live = ns.Tracker:Live()
	if not live then
		pill.value:SetText("-")
		pill.detail:SetText("")
		return
	end

	pill.value:SetText(ns.fmtPct(live.uptime))
	if live.idleFor >= 1.5 then
		Theme:Tint(pill.dot, "warn")
		Theme:Tint(pill.detail, "warn", nil, "text")
		pill.detail:SetText(string.format("idle %.1fs", live.idleFor))
	else
		Theme:Tint(pill.dot, "good")
		Theme:Tint(pill.detail, "muted", nil, "text")
		pill.detail:SetText(live.casting or ns.plural(live.casts, "cast"))
	end
end

local function build()
	pill = CreateFrame("Frame", "CastCoachHUD", UIParent)
	pill:SetSize(236, 40)
	pill:SetScale(ns.clamp(ns.db.scale or 1, 0.6, 2))
	pill:SetPoint("TOP", UIParent, "TOP", 0, -140)
	pill:SetFrameStrata("MEDIUM")
	pill:SetClampedToScreen(true)
	pill:EnableMouse(true)
	pill:SetMovable(true)
	pill:RegisterForDrag("LeftButton")
	pill:SetScript("OnDragStart", function(self) self:StartMoving() end)
	pill:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relativePoint, x, y = self:GetPoint(1)
		ns.db.hudPos = { point, relativePoint, x, y }
	end)
	pill:SetScript("OnMouseUp", function(_, button)
		if button == "RightButton" and ns.UI then ns.UI:Toggle() end
	end)

	pill.bg = Theme:Pill(pill, "BACKGROUND", "bg", 0.96)
	pill.bg:SetAllPoints(pill)

	pill.dot = Theme:Dot(pill, 10, "good")
	pill.dot:SetPoint("LEFT", pill, "LEFT", 16, 0)

	pill.value = Theme:Text(pill, 20, "text", "display")
	pill.value:SetPoint("LEFT", pill, "LEFT", 36, 0)
	pill.value:SetWordWrap(false)

	pill.detail = Theme:Text(pill, 15, "muted", "strong", "RIGHT")
	pill.detail:SetPoint("RIGHT", pill, "RIGHT", -16, 0)
	pill.detail:SetWidth(132)
	pill.detail:SetWordWrap(false)

	local pos = ns.db.hudPos
	if type(pos) == "table" and pos[1] and pos[2] then
		pill:ClearAllPoints()
		pill:SetPoint(pos[1], UIParent, pos[2], pos[3] or 0, pos[4] or 0)
	end

	pill:SetScript("OnUpdate", function(_, elapsed)
		elapsedSince = elapsedSince + elapsed
		if elapsedSince < 0.2 then return end
		elapsedSince = 0
		update()
	end)
	pill:Hide()
end

local function refresh()
	if not ns.db then return end
	local want = ns.db.hud and ns.Tracker:InCombat()
	if pill then pill:SetScale(ns.clamp(ns.db.scale or 1, 0.6, 2)) end
	if want then
		if not pill then build() end
		update()
		pill:Show()
	elseif pill then
		pill:Hide()
	end
end

ns:Listen("COMBAT_START", refresh)
ns:Listen("COMBAT_END", refresh)
ns:Listen("SETTINGS", refresh)

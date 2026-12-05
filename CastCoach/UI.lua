-- UI: the main window. Four pages (Overview, Spells, Coach, Talents) over a
-- scope switch (last fight, session, all time).

local _, ns = ...

local Theme, Stats, Advisor = ns.Theme, ns.Stats, ns.Advisor

local UI = {}
ns.UI = UI

local W, H = 980, 700
local PAD = 32
local CONTENT_W = W - PAD * 2
local PAGE_TOP = 160
local PAGE_H = H - PAGE_TOP - 28
local QUESTION_MARK_ICON = 134400

local TABS = {
	{ key = "overview", label = "Overview" },
	{ key = "spells", label = "Spells" },
	{ key = "coach", label = "Coach" },
	{ key = "talents", label = "Talents" },
}

local SCOPES = {
	{ key = "last", label = "Last fight" },
	{ key = "session", label = "Session" },
	{ key = "lifetime", label = "All time" },
}

local SEVERITY = {
	[3] = { label = "Fix first", token = "bad" },
	[2] = { label = "Worth improving", token = "warn" },
	[1] = { label = "Polish", token = "muted" },
	[0] = { label = "Going well", token = "good" },
}

local FAIL_LABEL = {
	resource = "not enough mana",
	range = "out of range",
	los = "line of sight",
	moving = "while moving",
	facing = "wrong facing",
	target = "no valid target",
	control = "silenced or stunned",
	other = "other",
}

local frame
local pages = {}
local tabButtons, scopeButtons = {}, {}

local function greeting()
	local hour = tonumber(date("%H")) or 12
	local part = (hour < 5 and "Good evening") or (hour < 12 and "Good morning") or (hour < 18 and "Good afternoon") or "Good evening"
	return part .. ", " .. (ns.playerName or "adventurer")
end

local function scope()
	return ns.db.scope or "session"
end

---------------------------------------------------------------------------
-- Overview
---------------------------------------------------------------------------
local START_W = 540

local function buildOverview(page)
	local gap = 14
	local cardW = (CONTENT_W - gap * 3) / 4
	local cardH = 108

	page.cards = {}
	local labels = {
		"Cast uptime", "Casts per minute", "Cancelled casts", "Longest pause",
		"Cast time lost", "Refused casts", "Damage per second", "Time in combat",
	}
	for i = 1, 8 do
		local col = (i - 1) % 4
		local row = math.floor((i - 1) / 4)
		local card = Theme:Card(page)
		card:SetSize(cardW, cardH)
		card:SetPoint("TOPLEFT", page, "TOPLEFT", col * (cardW + gap), -row * (cardH + gap))

		card.label = Theme:Text(card, 14, "muted", "strong")
		card.label:SetPoint("TOPLEFT", card, "TOPLEFT", 18, -14)
		card.label:SetText(labels[i])

		card.value = Theme:Text(card, 34, "text", "display")
		card.value:SetPoint("TOPLEFT", card, "TOPLEFT", 18, -36)

		card.sub = Theme:Text(card, 14, "muted")
		card.sub:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 18, 13)
		card.sub:SetWidth(cardW - 30)
		card.sub:SetWordWrap(false)

		page.cards[i] = card
	end

	local top = -(cardH * 2 + gap * 2)
	local lowerH = PAGE_H - (cardH * 2 + gap * 2)

	-- Start here: the top recommendations.
	local start = Theme:Card(page)
	start:SetPoint("TOPLEFT", page, "TOPLEFT", 0, top)
	start:SetSize(START_W, lowerH)
	start.label = Theme:Text(start, 20, "text", "display")
	start.label:SetPoint("TOPLEFT", start, "TOPLEFT", 20, -16)
	start.label:SetText("Start here")
	start.rows = {}
	for i = 1, 3 do
		local row = CreateFrame("Frame", nil, start)
		row:SetSize(START_W - 40, 56)
		row:SetPoint("TOPLEFT", start, "TOPLEFT", 20, -56 - (i - 1) * 66)
		row.dot = Theme:Dot(row, 10, "bad")
		row.dot:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -7)
		row.title = Theme:Text(row, 17, "text", "strong")
		row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 22, 0)
		row.title:SetWidth(START_W - 40 - 22)
		row.title:SetWordWrap(false)
		row.detail = Theme:Text(row, 14, "muted")
		row.detail:SetPoint("TOPLEFT", row, "TOPLEFT", 22, -25)
		row.detail:SetWidth(START_W - 40 - 22)
		row.detail:SetWordWrap(false)
		start.rows[i] = row
	end
	start.empty = Theme:Text(start, 16, "soft")
	start.empty:SetPoint("TOPLEFT", start, "TOPLEFT", 20, -58)
	start.empty:SetWidth(START_W - 40)
	start.empty:SetSpacing(4)
	page.start = start

	-- Recent fights: uptime per fight.
	local recentW = CONTENT_W - START_W - gap
	local recent = Theme:Card(page)
	recent:SetPoint("TOPLEFT", start, "TOPRIGHT", gap, 0)
	recent:SetSize(recentW, lowerH)
	recent.label = Theme:Text(recent, 20, "text", "display")
	recent.label:SetPoint("TOPLEFT", recent, "TOPLEFT", 20, -16)
	recent.label:SetText("Recent fights")
	recent.caption = Theme:Text(recent, 14, "muted")
	recent.caption:SetPoint("BOTTOMLEFT", recent, "BOTTOMLEFT", 20, 16)
	recent.caption:SetWidth(recentW - 40)
	recent.chart = CreateFrame("Frame", nil, recent)
	recent.chart:SetPoint("TOPLEFT", recent, "TOPLEFT", 20, -58)
	recent.chart:SetPoint("BOTTOMRIGHT", recent, "BOTTOMRIGHT", -20, 66)
	recent.chartWidth = recentW - 40
	recent.bars = {}
	page.recent = recent
end

local function refreshOverview(page)
	local b = ns.Tracker:Bucket(scope())
	local d = Stats.Derive(b)
	local has = b.duration > 0
	local cards = page.cards

	local function set(i, value, sub)
		cards[i].value:SetText(has and value or "-")
		cards[i].sub:SetText(has and sub or "")
	end

	set(1, ns.fmtPct(d.uptime), ns.fmtTime(d.idle) .. " idle")
	set(2, string.format("%.1f", d.cpm), ns.plural(b.casts, "cast"))
	set(3, ns.fmtPct(d.cancelRate), string.format("%d of %d casts", b.cancels, b.started))
	set(4, ns.fmtTime(b.longestGap), ns.plural(b.idleGaps, "gap") .. " over 1.5s")
	set(5, ns.fmtTime(d.wastedTime), "cancels, interrupts, clips")

	local topReason, topCount = nil, 0
	for reason, n in pairs(b.failReasons) do
		if reason ~= "busy" and reason ~= "cooldown" and n > topCount then topReason, topCount = reason, n end
	end
	set(6, tostring(d.realFails), topReason and ("mostly " .. (FAIL_LABEL[topReason] or topReason)) or "none to speak of")

	if d.hasDamage then
		set(7, ns.fmtNum(d.dps), ns.fmtNum(b.damage) .. " total")
	else
		set(7, "-", "arrives after each fight")
	end
	set(8, ns.fmtTime(b.duration), ns.plural(b.fights, "fight"))

	-- Start here
	local result = Advisor:Evaluate(scope())
	local start = page.start
	local shown = 0
	for i = 1, 3 do
		local row = start.rows[i]
		local rec = result.recs[i]
		if rec then
			local meta = SEVERITY[rec.severity] or SEVERITY[1]
			Theme:Tint(row.dot, meta.token)
			row.title:SetText(rec.title)
			row.detail:SetText((rec.stat and (rec.stat .. "  ·  ") or "") .. meta.label)
			row:Show()
			shown = shown + 1
		else
			row:Hide()
		end
	end
	if shown == 0 then
		if result.enough then
			start.empty:SetText("Nothing stands out. Your casting is clean: keep the rhythm going.")
		else
			start.empty:SetText("Nothing to report yet. Go and fight something for a minute (a target dummy works) and this fills in.")
		end
		start.empty:Show()
	else
		start.empty:Hide()
	end

	-- Recent fights
	local recent = page.recent
	local history = ns.char.history
	local count = math.min(#history, 24)
	local chartW = recent.chartWidth
	local chartH = math.max(recent.chart:GetHeight(), 60)
	local slot = chartW / 24
	local sum = 0
	for i = 1, 24 do
		local bar = recent.bars[i]
		local entry = (i <= count) and history[#history - count + i] or nil
		if entry then
			if not bar then
				bar = Theme:Bar(recent.chart, "ARTWORK", "accent")
				recent.bars[i] = bar
			end
			local up = ns.clamp(entry.up or 0, 0, 1)
			sum = sum + up
			bar:ClearAllPoints()
			bar:SetSize(math.max(slot - 4, 4), math.max(chartH * up, 6))
			bar:SetPoint("BOTTOMLEFT", recent.chart, "BOTTOMLEFT", (i - 1) * slot, 0)
			Theme:Tint(bar, "accent", (i == count) and 1 or 0.5)
			bar:Show()
		elseif bar then
			bar:Hide()
		end
	end
	if count > 0 then
		recent.caption:SetText(string.format("Cast uptime per fight. Average %s over the last %s.", ns.fmtPct(sum / count), ns.plural(count, "fight")))
	else
		recent.caption:SetText("Cast uptime per fight will chart here.")
	end
end

---------------------------------------------------------------------------
-- Spells
---------------------------------------------------------------------------
local SPELL_COLUMNS = {
	{ label = "Spell", x = 12, width = 258, justify = "LEFT" },
	{ label = "Share of casts", x = 290, width = 176, justify = "LEFT" },
	{ label = "Casts", x = 478, width = 64, justify = "RIGHT" },
	{ label = "Avg cast", x = 556, width = 90, justify = "RIGHT" },
	{ label = "Cancelled", x = 660, width = 104, justify = "RIGHT" },
	{ label = "Damage", x = 778, width = 116, justify = "RIGHT" },
}
local SHARE_W = 176
local ROW_H, ROW_PITCH = 44, 46

local function buildSpells(page)
	page.headers = {}
	for i, column in ipairs(SPELL_COLUMNS) do
		local header = Theme:Text(page, 14, "faint", "strong", column.justify)
		header:SetPoint("TOPLEFT", page, "TOPLEFT", column.x, -2)
		header:SetWidth(column.width)
		header:SetWordWrap(false)
		header:SetText(column.label)
		page.headers[i] = header
	end

	local rule = page:CreateTexture(nil, "ARTWORK")
	rule:SetTexture("Interface\\Buttons\\WHITE8x8")
	rule:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -30)
	rule:SetSize(CONTENT_W, 1)
	Theme:Tint(rule, "border")

	page.scroll = Theme:Scroll(page)
	page.scroll:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -38)
	page.scroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 34)

	page.note = Theme:Text(page, 14, "faint")
	page.note:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 0, 4)
	page.note:SetWidth(CONTENT_W)
	page.note:SetWordWrap(false)

	page.empty = Theme:Text(page, 16, "soft")
	page.empty:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -56)
	page.empty:SetWidth(CONTENT_W)
	page.empty:SetText("No spells recorded yet. Everything you cast in combat will be listed here.")

	page.rows = {}
end

local function spellRow(page, index)
	local row = page.rows[index]
	if row then return row end

	local parent = page.scroll.child
	row = CreateFrame("Frame", nil, parent)
	row:SetSize(CONTENT_W - 10, ROW_H)
	row:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(index - 1) * ROW_PITCH)
	Theme:Hover(row)

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(30, 30)
	row.icon:SetPoint("LEFT", row, "LEFT", 12, 0)
	row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	row.name = Theme:Text(row, 16, "text", "strong")
	row.name:SetPoint("LEFT", row, "LEFT", 54, 0)
	row.name:SetWidth(216)
	row.name:SetWordWrap(false)

	row.track = Theme:Bar(row, "ARTWORK", "track", nil, 0)
	row.track:SetPoint("LEFT", row, "LEFT", SPELL_COLUMNS[2].x, 0)
	row.track:SetSize(SHARE_W, 6)
	row.fill = Theme:Bar(row, "ARTWORK", "accent", nil, 1)
	row.fill:SetPoint("LEFT", row, "LEFT", SPELL_COLUMNS[2].x, 0)
	row.fill:SetSize(6, 6)

	row.cells = {}
	for i = 3, #SPELL_COLUMNS do
		local column = SPELL_COLUMNS[i]
		local cell = Theme:Text(row, 16, "soft", "body", "RIGHT")
		cell:SetPoint("LEFT", row, "LEFT", column.x, 0)
		cell:SetWidth(column.width)
		cell:SetWordWrap(false)
		row.cells[i] = cell
	end

	page.rows[index] = row
	return row
end

local function refreshSpells(page)
	local b = ns.Tracker:Bucket(scope())
	local d = Stats.Derive(b)
	local list, totals = Stats.SpellList(b, d.hasDamage and "damage" or "casts")

	local maxCasts = 1
	for _, s in ipairs(list) do
		if s.casts > maxCasts then maxCasts = s.casts end
	end

	for i, s in ipairs(list) do
		local row = spellRow(page, i)
		row.icon:SetTexture(ns.Spells.Icon(s.id) or QUESTION_MARK_ICON)
		row.name:SetText(s.name)
		row.fill:SetWidth(math.max(6, SHARE_W * s.casts / maxCasts))

		row.cells[3]:SetText(tostring(s.casts))
		local timed = s.completed + s.channels
		row.cells[4]:SetText((timed > 0 and s.castTime > 0) and string.format("%.2fs", s.castTime / timed) or "instant")
		if s.started > 0 then
			row.cells[5]:SetText(s.cancels > 0 and string.format("%d (%s)", s.cancels, ns.fmtPct(s.cancels / s.started)) or "0")
		else
			row.cells[5]:SetText("-")
		end
		Theme:Tint(row.cells[5], (s.started > 0 and s.cancels / s.started > 0.15) and "bad" or "soft", nil, "text")
		if s.damage > 0 and totals.damage > 0 then
			row.cells[6]:SetText(string.format("%s  %s", ns.fmtNum(s.damage), ns.fmtPct(s.damage / totals.damage)))
		else
			row.cells[6]:SetText("-")
		end
		row:Show()
	end
	for i = #list + 1, #page.rows do page.rows[i]:Hide() end

	page.scroll:SetContentHeight(#list * ROW_PITCH)
	if #list == 0 then page.empty:Show() else page.empty:Hide() end

	if d.hasDamage then
		page.note:SetText("Damage comes from the built-in damage meter and is added a moment after each fight.")
	elseif ns.Damage.status == "unavailable" then
		page.note:SetText("Damage is unavailable: the built-in damage meter is switched off or not available on this character.")
	else
		page.note:SetText("Damage appears a moment after each fight. If it stays empty, enable the built-in damage meter in Options.")
	end
end

---------------------------------------------------------------------------
-- Coach
---------------------------------------------------------------------------
local function buildCoach(page)
	page.scroll = Theme:Scroll(page)
	page.scroll:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
	page.scroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 0)
	page.cards = {}

	page.empty = Theme:Text(page, 17, "soft")
	page.empty:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -8)
	page.empty:SetWidth(CONTENT_W)
	page.empty:SetSpacing(5)
end

local COACH_PAD = 22
local COACH_TITLE_Y = 48

local function coachCard(page, index)
	local card = page.cards[index]
	if card then return card end

	local width = CONTENT_W - 14
	card = Theme:Card(page.scroll.child)
	card:SetWidth(width)

	card.dot = Theme:Dot(card, 10, "bad")
	card.dot:SetPoint("TOPLEFT", card, "TOPLEFT", COACH_PAD, -23)

	card.level = Theme:Text(card, 14, "muted", "strong")
	card.level:SetPoint("TOPLEFT", card, "TOPLEFT", COACH_PAD + 20, -19)

	card.stat = Theme:Text(card, 15, "text", "strong", "RIGHT")
	card.stat:SetPoint("TOPRIGHT", card, "TOPRIGHT", -COACH_PAD, -19)
	card.stat:SetWidth(320)
	card.stat:SetWordWrap(false)

	card.title = Theme:Text(card, 21, "text", "display")
	card.title:SetPoint("TOPLEFT", card, "TOPLEFT", COACH_PAD, -COACH_TITLE_Y)
	card.title:SetWidth(width - COACH_PAD * 2)

	card.body = Theme:Text(card, 16, "soft")
	card.body:SetWidth(width - COACH_PAD * 2)
	card.body:SetSpacing(5)

	page.cards[index] = card
	return card
end

local function refreshCoach(page)
	local result = Advisor:Evaluate(scope())
	local items = {}
	for _, rec in ipairs(result.recs) do items[#items + 1] = rec end
	for _, rec in ipairs(result.good) do items[#items + 1] = rec end

	local y = 0
	for i, rec in ipairs(items) do
		local card = coachCard(page, i)
		local meta = SEVERITY[rec.severity] or SEVERITY[1]
		Theme:Tint(card.dot, meta.token)
		card.level:SetText(meta.label)
		Theme:Tint(card.level, meta.token, nil, "text")
		card.stat:SetText(rec.stat or "")
		Theme:Tint(card.stat, meta.token, nil, "text")
		card.title:SetText(rec.title)
		card.body:SetText(rec.text)

		local titleH = math.max(card.title:GetStringHeight() or 22, 22)
		local bodyH = math.max(card.body:GetStringHeight() or 18, 18)
		card.body:ClearAllPoints()
		card.body:SetPoint("TOPLEFT", card, "TOPLEFT", COACH_PAD, -(COACH_TITLE_Y + titleH + 10))
		local height = COACH_TITLE_Y + titleH + 10 + bodyH + COACH_PAD
		card:SetHeight(height)
		card:ClearAllPoints()
		card:SetPoint("TOPLEFT", page.scroll.child, "TOPLEFT", 0, -y)
		card:Show()
		y = y + height + 12
	end
	for i = #items + 1, #page.cards do page.cards[i]:Hide() end
	page.scroll:SetContentHeight(math.max(y - 12, 1))

	if #items == 0 then
		if result.enough then
			page.empty:SetText("Nothing to fix here. I will speak up when something changes.")
		else
			page.empty:SetText("I need about thirty seconds of combat before I can say anything useful. Advice here is built from your own casts and shaped by the talents you have chosen.")
		end
		page.empty:Show()
	else
		page.empty:Hide()
	end
end

---------------------------------------------------------------------------
-- Talents
---------------------------------------------------------------------------
local BUILD_W = 340
local WATCH_W = CONTENT_W - BUILD_W - 14
local WATCH_ROW_W = WATCH_W - 36 - 12

local function buildTalents(page)
	local build = Theme:Card(page)
	build:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
	build:SetSize(BUILD_W, PAGE_H)
	build.label = Theme:Text(build, 20, "text", "display")
	build.label:SetPoint("TOPLEFT", build, "TOPLEFT", 20, -16)
	build.label:SetText("Your build")
	build.signature = Theme:Text(build, 40, "accent", "display")
	build.signature:SetPoint("TOPLEFT", build, "TOPLEFT", 20, -52)
	build.summary = Theme:Text(build, 15, "muted")
	build.summary:SetPoint("TOPLEFT", build, "TOPLEFT", 20, -108)
	build.summary:SetWidth(BUILD_W - 40)
	build.summary:SetSpacing(4)
	build.trees = {}
	for i = 1, 4 do
		local row = CreateFrame("Frame", nil, build)
		row:SetSize(BUILD_W - 40, 48)
		row:SetPoint("TOPLEFT", build, "TOPLEFT", 20, -196 - (i - 1) * 58)
		row.name = Theme:Text(row, 16, "text", "strong")
		row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
		row.points = Theme:Text(row, 16, "soft", "strong", "RIGHT")
		row.points:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
		row.track = Theme:Bar(row, "ARTWORK", "track", nil, 0)
		row.track:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -28)
		row.track:SetSize(BUILD_W - 40, 6)
		row.fill = Theme:Bar(row, "ARTWORK", "accent", nil, 1)
		row.fill:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -28)
		row.fill:SetSize(6, 6)
		build.trees[i] = row
	end
	page.build = build

	local watch = Theme:Card(page)
	watch:SetPoint("TOPLEFT", build, "TOPRIGHT", 14, 0)
	watch:SetSize(WATCH_W, PAGE_H)
	watch.label = Theme:Text(watch, 20, "text", "display")
	watch.label:SetPoint("TOPLEFT", watch, "TOPLEFT", 20, -16)
	watch.label:SetText("What your talents switch on")
	watch.scroll = Theme:Scroll(watch)
	watch.scroll:SetPoint("TOPLEFT", watch, "TOPLEFT", 20, -58)
	watch.scroll:SetPoint("BOTTOMRIGHT", watch, "BOTTOMRIGHT", -16, 16)
	watch.rows = {}
	watch.empty = Theme:Text(watch, 16, "soft")
	watch.empty:SetPoint("TOPLEFT", watch, "TOPLEFT", 20, -60)
	watch.empty:SetWidth(WATCH_W - 40)
	watch.empty:SetSpacing(4)
	page.watch = watch
end

local function refreshTalents(page)
	local talents = ns.Talents:Get()
	local build = page.build

	if talents.ok and #talents.trees > 0 then
		local parts = {}
		local maxPoints = 1
		for i, tree in ipairs(talents.trees) do
			parts[i] = tostring(tree.points)
			if tree.points > maxPoints then maxPoints = tree.points end
		end
		build.signature:SetText(table.concat(parts, " / "))
		if talents.primary then
			local text = string.format("%s is your main tree, with %s spent in total.", talents.primary.name, ns.plural(talents.total, "point"))
			if talents.unspent > 0 then
				text = text .. string.format(" %s unspent.", ns.plural(talents.unspent, "point"))
			end
			build.summary:SetText(text)
		else
			build.summary:SetText("No talent points spent yet. Advice stays general until you pick a direction.")
		end
		for i = 1, 4 do
			local row = build.trees[i]
			local tree = talents.trees[i]
			if tree then
				local isPrimary = talents.primary and talents.primary.index == i
				row.name:SetText(tree.name)
				row.points:SetText(tostring(tree.points))
				row.fill:SetWidth(math.max(6, (BUILD_W - 40) * tree.points / maxPoints))
				if tree.points > 0 then row.fill:Show() else row.fill:Hide() end
				Theme:Tint(row.fill, isPrimary and "accent" or "faint")
				row:Show()
			else
				row:Hide()
			end
		end
	else
		build.signature:SetText("-")
		build.summary:SetText("I could not read your talents yet. They load a few seconds after login; opening the talent window once also does it.")
		for i = 1, 4 do build.trees[i]:Hide() end
	end

	local watch = page.watch
	local list = Advisor:Watching()
	local width = WATCH_ROW_W
	local y = 0
	for i, item in ipairs(list) do
		local row = watch.rows[i]
		if not row then
			row = CreateFrame("Frame", nil, watch.scroll.child)
			row.dot = Theme:Dot(row, 8, "accent")
			row.dot:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -7)
			row.talent = Theme:Text(row, 17, "text", "strong")
			row.talent:SetPoint("TOPLEFT", row, "TOPLEFT", 20, 0)
			row.talent:SetWidth(width - 20)
			row.talent:SetWordWrap(false)
			row.what = Theme:Text(row, 15, "muted")
			row.what:SetPoint("TOPLEFT", row, "TOPLEFT", 20, -26)
			row.what:SetWidth(width - 20)
			row.what:SetSpacing(3)
			watch.rows[i] = row
		end
		row.talent:SetText(item.talent)
		row.what:SetText(item.what)
		local height = 26 + math.max(row.what:GetStringHeight() or 18, 18) + 18
		row:SetSize(width, height)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", watch.scroll.child, "TOPLEFT", 0, -y)
		row:Show()
		y = y + height
	end
	for i = #list + 1, #watch.rows do watch.rows[i]:Hide() end
	watch.scroll:SetContentHeight(math.max(y, 1))

	if #list == 0 then
		watch.empty:SetText("Nothing yet. As you spend points, the talents that change how you should cast will appear here, along with what I start watching for.")
		watch.empty:Show()
	else
		watch.empty:Hide()
	end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local BUILDERS = { overview = buildOverview, spells = buildSpells, coach = buildCoach, talents = buildTalents }
local REFRESHERS = { overview = refreshOverview, spells = refreshSpells, coach = refreshCoach, talents = refreshTalents }

local function selectTab(key)
	if not BUILDERS[key] then key = "overview" end
	ns.db.tab = key
	for _, tab in ipairs(TABS) do
		tabButtons[tab.key]:SetSelected(tab.key == key)
		pages[tab.key]:SetShown(tab.key == key)
	end
	UI:Refresh()
end

local function selectScope(key)
	ns.db.scope = key
	for _, s in ipairs(SCOPES) do
		scopeButtons[s.key]:SetSelected(s.key == key)
	end
	UI:Refresh()
end

-- The player's chosen scale, reduced if the window would not fit on screen.
local function windowScale()
	local scale = ns.clamp(ns.db.scale or 1, 0.6, 2)
	local screenW, screenH = UIParent:GetWidth(), UIParent:GetHeight()
	if screenW and screenH and screenW > 0 and screenH > 0 then
		scale = math.min(scale, (screenW - 40) / W, (screenH - 40) / H)
	end
	return math.max(scale, 0.4)
end

local function build()
	frame = CreateFrame("Frame", "CastCoachFrame", UIParent)
	frame:SetSize(W, H)
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
	frame:SetFrameStrata("HIGH")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relativePoint, x, y = self:GetPoint(1)
		ns.db.pos = { point, relativePoint, x, y }
	end)
	frame:Hide()
	Theme:Panel(frame, "bg", "border")
	frame:SetScale(windowScale())

	local pos = ns.db.pos
	if type(pos) == "table" and pos[1] and pos[2] then
		frame:ClearAllPoints()
		frame:SetPoint(pos[1], UIParent, pos[2], pos[3] or 0, pos[4] or 0)
	end
	tinsert(UISpecialFrames, "CastCoachFrame")

	frame.greeting = Theme:Text(frame, 34, "text", "display")
	frame.greeting:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -26)
	frame.greeting:SetWidth(CONTENT_W - 110)
	frame.greeting:SetWordWrap(false)

	frame.headline = Theme:Text(frame, 16, "muted")
	frame.headline:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -70)
	frame.headline:SetWidth(CONTENT_W)
	frame.headline:SetWordWrap(false)

	local close = Theme:Button(frame, "Close", function() frame:Hide() end)
	close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -28)

	-- Page chips on the left, time-range chips on the right.
	local x = PAD
	for _, tab in ipairs(TABS) do
		local key = tab.key
		local button = Theme:Button(frame, tab.label, function() selectTab(key) end)
		button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -108)
		x = x + button:GetWidth() + 8
		tabButtons[key] = button
	end

	local rx = -PAD
	for i = #SCOPES, 1, -1 do
		local key = SCOPES[i].key
		local button = Theme:Button(frame, SCOPES[i].label, function() selectScope(key) end, "accent")
		button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", rx, -108)
		rx = rx - button:GetWidth() - 8
		scopeButtons[key] = button
	end

	for _, tab in ipairs(TABS) do
		local page = CreateFrame("Frame", nil, frame)
		page:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -PAGE_TOP)
		page:SetSize(CONTENT_W, PAGE_H)
		page:Hide()
		BUILDERS[tab.key](page)
		pages[tab.key] = page
	end

	frame:SetScript("OnShow", function() UI:Refresh() end)

	for _, s in ipairs(SCOPES) do
		scopeButtons[s.key]:SetSelected(s.key == scope())
	end
	selectTab(ns.db.tab or "overview")
end

function UI:Refresh()
	if not frame or not frame:IsShown() then return end
	frame.greeting:SetText(greeting())
	frame.headline:SetText(Advisor:Headline(scope()))
	local key = ns.db.tab or "overview"
	local page = pages[key]
	if page and REFRESHERS[key] then REFRESHERS[key](page) end
end

function UI:Toggle()
	if not ns.db then return end
	if not frame then build() end
	if frame:IsShown() then
		frame:Hide()
	else
		frame:Show()
	end
end

function UI:IsShown()
	return frame ~= nil and frame:IsShown()
end

local queued = false
local function queueRefresh()
	if queued or not UI:IsShown() then return end
	queued = true
	C_Timer.After(0.1, function()
		queued = false
		UI:Refresh()
	end)
end

ns:Listen("STATS_UPDATED", queueRefresh)
ns:Listen("TALENTS_CHANGED", queueRefresh)
ns:Listen("SPELLS_SCANNED", queueRefresh)
ns:Listen("SETTINGS", function()
	if frame then frame:SetScale(windowScale()) end
	queueRefresh()
end)

-- Talents: reads the player's current talent build.
--
-- WoW Forever stores talents in the trait system: one tree per class whose
-- display groups are the classic three trees (for a mage: Arcane, Fire,
-- Frost). This mirrors how Blizzard's own Forever talent frame reads them
-- (Blizzard_PlayerSpells/Camelot/ClassTalents).

local _, ns = ...

local Talents = {}
ns.Talents = Talents

local EMPTY = {
	ok = false,
	trees = {},
	known = {},
	actives = {},
	total = 0,
	unspent = 0,
	signature = "",
}

local current = EMPTY

local function activeConfigID()
	local id
	if C_SpecializationInfo and C_SpecializationInfo.GetCombatConfigIDForSpecGroup and C_SpecializationInfo.GetActiveSpecGroup then
		local group = ns.num(ns.try(C_SpecializationInfo.GetActiveSpecGroup))
		if group then
			id = ns.num(ns.try(C_SpecializationInfo.GetCombatConfigIDForSpecGroup, group))
		end
	end
	if not id and C_ClassTalents and C_ClassTalents.GetActiveConfigID then
		id = ns.num(ns.try(C_ClassTalents.GetActiveConfigID))
	end
	return id
end

local function talentName(definition)
	if type(definition) ~= "table" then return nil, nil end
	local spellID = ns.num(definition.spellID)
	local name = ns.str(definition.overrideName)
	if (not name or name == "") and spellID then
		name = ns.Spells.Name(spellID)
	end
	return name, spellID
end

local function scan()
	if not (C_Traits and C_Traits.GetConfigInfo and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo) then
		return nil
	end

	local configID = activeConfigID()
	if not configID then return nil end

	local config = ns.try(C_Traits.GetConfigInfo, configID)
	if type(config) ~= "table" or type(config.treeIDs) ~= "table" then return nil end
	local treeID = ns.num(config.treeIDs[1])
	if not treeID then return nil end

	local result = {
		ok = true,
		configID = configID,
		treeID = treeID,
		trees = {},
		known = {},
		actives = {},
		total = 0,
		unspent = 0,
	}

	-- The three classic trees are display groups on the single trait tree.
	local groupIndex = {}
	local groupIDs = {}
	local displayInfos = C_Traits.GetGroupDisplayInfoByTreeID and ns.try(C_Traits.GetGroupDisplayInfoByTreeID, treeID)
	if type(displayInfos) == "table" then
		local ordered = {}
		for _, info in ipairs(displayInfos) do
			if type(info) == "table" and ns.num(info.groupID) then ordered[#ordered + 1] = info end
		end
		table.sort(ordered, function(a, b)
			return ns.num(a.orderIndex, 0) < ns.num(b.orderIndex, 0)
		end)
		for i, info in ipairs(ordered) do
			result.trees[i] = {
				index = i,
				groupID = info.groupID,
				name = ns.str(info.displayName, "Tree " .. i),
				icon = ns.num(info.icon),
				points = 0,
			}
			groupIndex[info.groupID] = i
			groupIDs[i] = info.groupID
		end
	end

	-- Walk every node: record what is purchased and which tree it sits in.
	local nodeIDs = ns.try(C_Traits.GetTreeNodes, treeID)
	local summed = {}
	if type(nodeIDs) == "table" then
		for _, nodeID in ipairs(nodeIDs) do
			local node = ns.try(C_Traits.GetNodeInfo, configID, nodeID)
			if type(node) == "table" then
				local rank = ns.num(node.activeRank, 0)
				local entryID = type(node.activeEntry) == "table" and ns.num(node.activeEntry.entryID) or nil
				if rank > 0 and entryID then
					local treeIdx
					if type(node.groupIDs) == "table" then
						for _, gid in ipairs(node.groupIDs) do
							if groupIndex[gid] then
								treeIdx = groupIndex[gid]
								break
							end
						end
					end

					local entry = ns.try(C_Traits.GetEntryInfo, configID, entryID)
					local definitionID = type(entry) == "table" and ns.num(entry.definitionID) or nil
					local definition = definitionID and ns.try(C_Traits.GetDefinitionInfo, definitionID) or nil
					local name, spellID = talentName(definition)

					local purchased = ns.num(node.ranksPurchased, rank)
					result.total = result.total + purchased
					if treeIdx then
						summed[treeIdx] = (summed[treeIdx] or 0) + purchased
					end

					if name then
						local passive = spellID and ns.Spells.IsPassive(spellID) or false
						local record = {
							name = name,
							spellID = spellID,
							rank = rank,
							maxRank = ns.num(node.maxRanks, rank),
							tree = treeIdx,
							passive = passive,
						}
						result.known[string.lower(name)] = record
						if spellID and not passive then
							result.actives[#result.actives + 1] = record
						end
					end
				end
			end
		end
	end

	-- Points per tree: prefer the game's own per-group currency (what the
	-- talent frame headers show); fall back to the node walk.
	local fromCurrency = false
	if #groupIDs > 0 and C_Traits.GetGroupCurrencyInfo then
		local infos = ns.try(C_Traits.GetGroupCurrencyInfo, configID, groupIDs)
		if type(infos) == "table" then
			for _, info in ipairs(infos) do
				local idx = type(info) == "table" and groupIndex[info.traitNodeGroupID]
				local currency = idx and type(info.currencyInfos) == "table" and info.currencyInfos[1]
				local spent = type(currency) == "table" and ns.num(currency.spent)
				if idx and spent then
					result.trees[idx].points = spent
					fromCurrency = true
				end
			end
		end
	end
	if not fromCurrency then
		for idx, points in pairs(summed) do
			if result.trees[idx] then result.trees[idx].points = points end
		end
	end

	-- Unspent points.
	if C_Traits.GetTreeCurrencyInfo then
		local currencies = ns.try(C_Traits.GetTreeCurrencyInfo, configID, treeID, false)
		if type(currencies) == "table" and type(currencies[1]) == "table" then
			result.unspent = ns.num(currencies[1].quantity, 0)
		end
	end

	-- Primary tree and a "12/0/31" style signature.
	local parts = {}
	local treeTotal = 0
	for i, tree in ipairs(result.trees) do
		parts[i] = tostring(tree.points)
		treeTotal = treeTotal + tree.points
		if tree.points > 0 and (not result.primary or tree.points > result.primary.points) then
			result.primary = tree
		end
	end
	if treeTotal > result.total then result.total = treeTotal end
	result.signature = table.concat(parts, "/")

	-- Fingerprint of the exact build, so swapping talents inside one tree
	-- (same point totals) still counts as a change.
	local names = {}
	for lname, record in pairs(result.known) do
		names[#names + 1] = lname .. ":" .. record.rank
	end
	table.sort(names)
	result.fingerprint = result.signature .. "|" .. result.unspent .. "|" .. table.concat(names, ",")

	return result
end

function Talents:Refresh()
	local ok, result = pcall(scan)
	local previous = current.fingerprint
	if ok and result then
		current = result
	else
		current = EMPTY
		if not ok and ns.debug then ns:Print("talent scan failed: " .. tostring(result)) end
	end
	if current.fingerprint ~= previous then
		ns:Fire("TALENTS_CHANGED", current)
	end
	return current
end

function Talents:Get()
	return current
end

-- Rank of a talent by (English) name, 0 when not taken.
function Talents:Rank(name)
	local t = current.known[string.lower(name)]
	return t and t.rank or 0
end

function Talents:Has(name)
	return self:Rank(name) > 0
end

-- Index (1..3) of the tree with the most points, or nil with no points spent.
function Talents:PrimaryIndex()
	return current.primary and current.primary.index or nil
end

local queued = false
local function queueRefresh()
	if queued then return end
	queued = true
	C_Timer.After(0.3, function()
		queued = false
		Talents:Refresh()
	end)
end

ns:Listen("LOGIN", function()
	Talents:Refresh()
	-- Trait data can arrive a moment after login.
	C_Timer.After(3, function() Talents:Refresh() end)
end)

ns:On("TRAIT_CONFIG_UPDATED", queueRefresh)
ns:On("TRAIT_TREE_CHANGED", queueRefresh)
ns:On("PLAYER_TALENT_UPDATE", queueRefresh)
ns:On("ACTIVE_TALENT_GROUP_CHANGED", queueRefresh)
ns:On("ACTIVE_COMBAT_CONFIG_CHANGED", queueRefresh)
ns:On("PLAYER_ENTERING_WORLD", queueRefresh)

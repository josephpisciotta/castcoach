-- Damage: per-spell damage for the fight that just ended.
--
-- Addons cannot read the combat log on Forever, but the built-in damage meter
-- exposes its totals through C_DamageMeter, and those stop being secret once
-- combat ends. So damage arrives a beat after each fight, never live.

local _, ns = ...

local Damage = {}
ns.Damage = Damage

Damage.status = "waiting"   -- "waiting" | "ok" | "unavailable" | "empty"

local lastTotal

local function readSession()
	if not (C_DamageMeter and C_DamageMeter.GetCombatSessionSourceFromType) then
		return nil, "unavailable"
	end
	if C_DamageMeter.IsDamageMeterAvailable then
		local available = ns.try(C_DamageMeter.IsDamageMeterAvailable)
		if ns.usable(available) and available == false then return nil, "unavailable" end
	end
	if not ns.playerGUID then return nil, "unavailable" end

	local sessionType = Enum.DamageMeterSessionType.Current
	local meterType = Enum.DamageMeterType.DamageDone
	local source = ns.try(C_DamageMeter.GetCombatSessionSourceFromType, sessionType, meterType, ns.playerGUID)

	-- If the "current" segment has already been filed away, read the most
	-- recent stored session instead.
	local empty = type(source) ~= "table"
		or (ns.usable(source.totalAmount) and ns.num(source.totalAmount, 0) <= 0)
	if empty and C_DamageMeter.GetAvailableCombatSessions and C_DamageMeter.GetCombatSessionSourceFromID then
		local sessions = ns.try(C_DamageMeter.GetAvailableCombatSessions)
		local latest = type(sessions) == "table" and sessions[#sessions] or nil
		local sessionID = type(latest) == "table" and ns.num(latest.sessionID) or nil
		if sessionID then
			local stored = ns.try(C_DamageMeter.GetCombatSessionSourceFromID, sessionID, meterType, ns.playerGUID)
			if type(stored) == "table" then source = stored end
		end
	end
	if type(source) ~= "table" then return nil, "empty" end

	local total = source.totalAmount
	if not ns.usable(total) then return nil, "secret" end
	total = ns.num(total, 0)

	local spells = {}
	if type(source.combatSpells) == "table" then
		for _, entry in ipairs(source.combatSpells) do
			if type(entry) == "table" then
				local spellID = entry.spellID
				local amount = entry.totalAmount
				if not ns.usable(spellID) or not ns.usable(amount) then return nil, "secret" end
				local name = ns.Spells.Name(spellID)
				amount = ns.num(amount, 0)
				if name and amount > 0 then
					local row = spells[name]
					if not row then
						row = { id = spellID, amount = 0 }
						spells[name] = row
					end
					row.amount = row.amount + amount
				end
			end
		end
	end

	if total <= 0 then return nil, "empty" end
	return { total = total, spells = spells }, "ok"
end

local function apply(fightId, duration, data)
	ns.Tracker:Amend(fightId, function(b)
		b.damage = b.damage + data.total
		b.damageDuration = b.damageDuration + duration
		for name, row in pairs(data.spells) do
			local sp = ns.Stats.Spell(b, name, row.id)
			sp.damage = sp.damage + row.amount
		end
	end)
end

local function attempt(fightId, duration, triesLeft)
	-- A new fight started before the meter could be read: leave it.
	if ns.Tracker.lastId ~= fightId or ns.Tracker:InCombat() then return end

	local data, status = readSession()
	if data then
		-- The meter keeps showing the previous fight until a new one has
		-- damage in it; an identical total means there is nothing new.
		if lastTotal and data.total == lastTotal then
			Damage.status = "empty"
			return
		end
		lastTotal = data.total
		Damage.status = "ok"
		apply(fightId, duration, data)
		return
	end

	if status == "secret" and triesLeft > 0 then
		C_Timer.After(1.5, function() attempt(fightId, duration, triesLeft - 1) end)
		return
	end
	Damage.status = (status == "secret") and "waiting" or status
end

ns:Listen("FIGHT_END", function(bucket, fightId)
	local duration = bucket.duration
	C_Timer.After(0.8, function() attempt(fightId, duration, 2) end)
end)

ns:On("DAMAGE_METER_RESET", function()
	lastTotal = nil
end)

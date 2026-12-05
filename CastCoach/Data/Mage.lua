-- Mage knowledge for the advisor.
--
-- Everything is keyed by English spell and talent names and only switches on
-- when the character actually has the talent or spell, so a rule that names
-- something this build (or this version of the game) lacks stays silent.

local _, ns = ...

local Advisor = ns.Advisor
local Spells = ns.Spells

local M = {}

-- Order matches the talent frame: tree 1, 2, 3.
M.trees = { "arcane", "fire", "frost" }

-- Spells that do not trigger the global cooldown.
M.offGCD = {
	["presence of mind"] = true,
	["arcane power"] = true,
	["combustion"] = true,
	["cold snap"] = true,
	["counterspell"] = true,
	["icy veins"] = true,
}

-- Fallback cooldowns in seconds, used when the game will not report them.
M.cooldowns = {
	["arcane power"] = 180,
	["combustion"] = 180,
	["presence of mind"] = 180,
	["icy veins"] = 180,
	["evocation"] = 480,
	["cold snap"] = 600,
	["ice block"] = 300,
	["ice barrier"] = 30,
	["counterspell"] = 30,
	["blast wave"] = 45,
	["frost nova"] = 25,
	["blink"] = 15,
	["cone of cold"] = 10,
	["fire blast"] = 8,
}

-- Buffs that make the next cast-time spell instant.
M.empowerNext = {
	["presence of mind"] = true,
}

-- Spells that normally have a cast time (used to spot when one went off
-- instantly because of a buff).
M.castTimeSpells = {
	["fireball"] = true,
	["frostbolt"] = true,
	["pyroblast"] = true,
	["scorch"] = true,
	["arcane blast"] = true,
	["frostfire bolt"] = true,
	["flamestrike"] = true,
	["polymorph"] = true,
}

-- Damage cooldowns that should be used close to on cooldown.
M.throughput = {
	["arcane power"] = "Line it up with the start of a fight or a burn phase, and keep casting your hardest spell for its whole duration.",
	["combustion"] = "Press it when you are about to chain your biggest fire spells: it is wasted on a target that is nearly dead.",
	["presence of mind"] = "It is a free instant cast of your longest spell: use it early so it comes back sooner.",
	["icy veins"] = "Use it at the start of a fight so the faster casts cover as many spells as possible.",
}

-- Talented or baseline actives that are situational by design: never nag
-- about these sitting unused.
M.situational = {
	["ice block"] = true,
	["cold snap"] = true,
	["counterspell"] = true,
	["blink"] = true,
	["evocation"] = true,
	["polymorph"] = true,
	["blast wave"] = true,
	["dragon's breath"] = true,
	["ice barrier"] = true,
	["mana shield"] = true,
	["slow fall"] = true,
	["remove lesser curse"] = true,
	["detect magic"] = true,
	["amplify magic"] = true,
	["dampen magic"] = true,
}

-- Instants worth pressing while repositioning, best first.
M.movingSpells = { "Fire Blast", "Ice Lance", "Cone of Cold", "Arcane Explosion", "Frost Nova" }

local AOE = {
	["arcane explosion"] = true,
	["blizzard"] = true,
	["flamestrike"] = true,
	["cone of cold"] = true,
	["blast wave"] = true,
	["frost nova"] = true,
	["dragon's breath"] = true,
}

-- What should carry a single-target fight in each tree.
local CORE = {
	arcane = { "Arcane Blast", "Arcane Missiles", "Frostbolt", "Fireball" },
	fire = { "Fireball", "Scorch", "Frostfire Bolt", "Pyroblast" },
	frost = { "Frostbolt", "Frostfire Bolt", "Ice Lance" },
}

local TREE_LABEL = { arcane = "Arcane", fire = "Fire", frost = "Frost" }

local function knownOf(names)
	local out = {}
	for _, name in ipairs(names) do
		if Spells.Known(name) then out[#out + 1] = name end
	end
	return out
end

---------------------------------------------------------------------------
-- Hooks used by the generic rules
---------------------------------------------------------------------------
function M.pushbackTip(ctx)
	local tips = {}
	if ctx.has("Ice Barrier") then
		tips[#tips + 1] = string.format("Ice Barrier soaks the hits that cause pushback; you cast it %s.", ns.plural(ctx.casts("Ice Barrier"), "time"))
	end
	if ctx.tree == "fire" then
		local talent = ctx.talents.known["burning soul"]
		if not talent then
			tips[#tips + 1] = "Burning Soul in the Fire tree removes most pushback on fire spells, and you have no points in it."
		elseif talent.rank < talent.maxRank then
			tips[#tips + 1] = string.format("Burning Soul is at rank %d of %d: finishing it removes more pushback on fire spells.", talent.rank, talent.maxRank)
		end
	end
	if ctx.has("Frost Nova") then
		tips[#tips + 1] = "Frost Nova and a step back buys an uninterrupted cast."
	end
	if #tips == 0 then return nil end
	return table.concat(tips, " ")
end

function M.manaTip(ctx)
	local tips = {}
	if ctx.has("Evocation") and ctx.casts("Evocation") == 0 then
		tips[#tips + 1] = "Evocation was never used: it refills most of your mana on a long cooldown."
	end
	for lname, entry in Spells.EachKnown() do
		if string.find(lname, "^conjure mana") then
			tips[#tips + 1] = "Keep a mana gem conjured and use it early, so it is ready again later."
			break
		end
	end
	if ctx.talent("Arcane Concentration") > 0 then
		tips[#tips + 1] = "Arcane Concentration makes a spell free now and then: spend those on your most expensive cast."
	end
	tips[#tips + 1] = "Finish nearly dead targets with your wand rather than a full-price spell."
	return table.concat(tips, " ")
end

---------------------------------------------------------------------------
-- Mage rules
---------------------------------------------------------------------------
M.rules = {}
local rules = M.rules

-- Core spells should carry the fight for the tree you are specced into.
rules[#rules + 1] = function(ctx, add)
	if not ctx.tree or ctx.d.duration < 45 then return end
	local offensive = ctx.offensiveCasts()
	if offensive < 15 then return end

	local aoe, top = 0, nil
	for name, s in pairs(ctx.b.spells) do
		if s.casts > 0 and s.id and Spells.IsHarmful(s.id) then
			if AOE[string.lower(name)] then aoe = aoe + s.casts end
			if not top or s.casts > top.casts then top = s end
		end
	end
	-- AoE farming is a legitimate way to play: do not second-guess it.
	if aoe / offensive > 0.4 then return end

	local core = knownOf(CORE[ctx.tree])
	if #core == 0 then return end
	local coreCasts = 0
	for _, name in ipairs(core) do coreCasts = coreCasts + ctx.casts(name) end
	local share = coreCasts / offensive
	if share >= 0.5 then return end

	local lead = {}
	for i = 1, math.min(2, #core) do lead[i] = core[i] end
	local text = string.format("With %d points in %s, %s should carry your single-target fights, but they were only %s of your offensive casts.",
		ctx.talents.primary.points, TREE_LABEL[ctx.tree], Advisor.JoinNames(lead), ns.fmtPct(share))
	if top then
		text = text .. string.format(" Your most-cast spell was %s (%d).", top.name, top.casts)
	end
	text = text .. " Your talents multiply those spells, so that is where your damage is."
	add({
		key = "mage-core",
		severity = (share < 0.3) and Advisor.HIGH or Advisor.MEDIUM,
		weight = (0.5 - share) * 100,
		title = "Lean on your " .. TREE_LABEL[ctx.tree] .. " spells",
		stat = ns.fmtPct(share) .. " core casts",
		text = text,
	})
end

-- Ice Lance only shines on frozen targets.
rules[#rules + 1] = function(ctx, add)
	if not Spells.Known("Ice Lance") or ctx.d.duration < 60 then return end
	local offensive = ctx.offensiveCasts()
	local lances = ctx.casts("Ice Lance")
	local frozenSynergy = ctx.talent("Fingers of Frost") > 0 or ctx.talent("Shatter") > 0

	if offensive >= 15 and lances / offensive > 0.35 and not frozenSynergy then
		add({
			key = "mage-icelance-spam",
			severity = Advisor.MEDIUM,
			weight = lances,
			title = "Ice Lance is doing too much work",
			stat = ns.fmtPct(lances / offensive) .. " of casts",
			text = string.format("Ice Lance was %s of your offensive casts. It only hits hard on a frozen target, and you have neither Shatter nor Fingers of Frost. Cast Frostbolt and keep Ice Lance for moving or for a target held in Frost Nova.", ns.fmtPct(lances / offensive)),
		})
	elseif frozenSynergy and lances == 0 and ctx.d.duration >= 180 then
		local source = (ctx.talent("Fingers of Frost") > 0) and "Fingers of Frost" or "Shatter"
		add({
			key = "mage-icelance-unused",
			severity = Advisor.MEDIUM,
			weight = 10,
			title = "You are not using Ice Lance",
			stat = "0 casts",
			text = string.format("You have %s, which makes Ice Lance hit as if the target were frozen, but you have not cast it. Fire it whenever the proc is up, and after Frost Nova.", source),
		})
	end
end

-- Improved Scorch only pays off if Scorch is actually cast.
rules[#rules + 1] = function(ctx, add)
	local rank = ctx.talent("Improved Scorch")
	if rank == 0 or ctx.d.duration < 120 or ctx.d.avgFight < 40 then return end
	if ctx.casts("Scorch") > 0 then return end
	add({
		key = "mage-scorch",
		severity = Advisor.MEDIUM,
		weight = 12,
		title = "Improved Scorch is not being applied",
		stat = "0 Scorch casts",
		text = string.format("You have Improved Scorch (rank %d) but cast no Scorch in %s of combat. In longer fights, open with Scorch to stack the fire vulnerability, then refresh it before it falls off.", rank, ns.fmtTime(ctx.d.duration)),
	})
end

-- Heating Up: instant Pyroblast after critical strikes.
rules[#rules + 1] = function(ctx, add)
	if ctx.talent("Heating Up") == 0 or not Spells.Known("Pyroblast") or ctx.d.duration < 180 then return end
	if ctx.b.procs["Pyroblast"] then return end   -- the proc rule covers it
	local pyro = ctx.spell("Pyroblast")
	if pyro and pyro.instants > 0 then return end
	add({
		key = "mage-heatingup",
		severity = Advisor.LOW,
		weight = 8,
		title = "No instant Pyroblasts yet",
		stat = "Heating Up",
		text = "You have Heating Up, but I have not seen an instant Pyroblast. After your critical strikes, watch for Pyroblast to light up and fire it before the buff lapses.",
	})
end

-- Missile Barrage: Arcane Missiles procs.
rules[#rules + 1] = function(ctx, add)
	if ctx.talent("Missile Barrage") == 0 or not Spells.Known("Arcane Missiles") or ctx.d.duration < 180 then return end
	if ctx.b.procs["Arcane Missiles"] or ctx.casts("Arcane Missiles") > 0 then return end
	add({
		key = "mage-barrage",
		severity = Advisor.LOW,
		weight = 8,
		title = "Missile Barrage is going unused",
		stat = "0 Arcane Missiles",
		text = "You have Missile Barrage but have not cast Arcane Missiles. When the proc appears, Arcane Missiles is the strongest thing you can press.",
	})
end

-- Presence of Mind is worth the most on the longest cast.
rules[#rules + 1] = function(ctx, add)
	local pairs_ = ctx.b.pairings["Presence of Mind"]
	if not pairs_ then return end

	local usedOn, usedCount, total = nil, 0, 0
	for name, n in pairs(pairs_) do
		total = total + n
		if n > usedCount then usedOn, usedCount = name, n end
	end
	if not usedOn or total < 2 then return end

	local best, bestTime = nil, 0
	for lname in pairs(M.castTimeSpells) do
		local entry = Spells.Known(lname)
		if entry and lname ~= "polymorph" and lname ~= "flamestrike" then
			local t = Spells.BaseCastTime(entry.id) or 0
			if t > bestTime then best, bestTime = entry.name, t end
		end
	end
	local usedEntry = Spells.Known(usedOn)
	local usedTime = usedEntry and Spells.BaseCastTime(usedEntry.id) or 0
	if not best or best == usedOn or bestTime - usedTime < 0.5 then return end

	add({
		key = "mage-pom",
		severity = Advisor.LOW,
		weight = 6,
		title = "Aim Presence of Mind at a bigger spell",
		stat = string.format("%d of %d on %s", usedCount, total, usedOn),
		text = string.format("You spent Presence of Mind on %s (%.1fs cast) %s. It saves the most time on your longest spell: %s (%.1fs).",
			usedOn, usedTime, ns.plural(usedCount, "time"), best, bestTime),
	})
end

-- Fire Blast is free damage for a fire mage.
rules[#rules + 1] = function(ctx, add)
	if ctx.tree ~= "fire" or not Spells.Known("Fire Blast") or ctx.d.duration < 120 then return end
	if ctx.casts("Fire Blast") > 0 then return end
	add({
		key = "mage-fireblast",
		severity = Advisor.LOW,
		weight = 5,
		title = "Fire Blast is not on your bars",
		stat = "0 casts",
		text = "Fire Blast is instant and on a short cooldown. As a fire mage, weave it in while moving and use it to finish targets that are almost dead.",
	})
end

---------------------------------------------------------------------------
-- What the current build has switched on (Talents tab)
---------------------------------------------------------------------------
function M.watching(ctx)
	local list = {}
	local function watch(talent, what)
		list[#list + 1] = { talent = talent, what = what }
	end

	if ctx.tree then
		local core = knownOf(CORE[ctx.tree])
		if #core > 0 then
			watch(TREE_LABEL[ctx.tree] .. " build", "Judging " .. Advisor.JoinNames(core) .. " as the spells that should carry your fights.")
		end
	end
	if ctx.talent("Improved Scorch") > 0 then
		watch("Improved Scorch", "Expecting Scorch to be kept up in longer fights.")
	end
	if ctx.talent("Heating Up") > 0 then
		watch("Heating Up", "Counting instant Pyroblast procs and how many you let lapse.")
	end
	if ctx.talent("Missile Barrage") > 0 then
		watch("Missile Barrage", "Watching whether Arcane Missiles procs get used.")
	end
	if ctx.talent("Fingers of Frost") > 0 then
		watch("Fingers of Frost", "Expecting Ice Lance when the proc is up.")
	elseif ctx.talent("Shatter") > 0 then
		watch("Shatter", "Expecting Ice Lance and Frostbolt into frozen targets.")
	end
	if ctx.has("Presence of Mind") then
		watch("Presence of Mind", "Checking which spell you spend the instant cast on, and how often.")
	end
	for _, name in ipairs({ "Arcane Power", "Combustion", "Icy Veins" }) do
		if ctx.has(name) then
			watch(name, "Tracking uses against its cooldown.")
		end
	end
	if ctx.has("Ice Barrier") then
		watch("Ice Barrier", "Weighing its use against how often you are pushed back.")
	end
	if ctx.talent("Burning Soul") > 0 then
		watch("Burning Soul", "Factoring its pushback protection into cast-time advice.")
	end
	if ctx.talent("Arcane Concentration") > 0 then
		watch("Arcane Concentration", "Folding free casts into mana advice.")
	end
	return list
end

Advisor:RegisterClass("MAGE", M)

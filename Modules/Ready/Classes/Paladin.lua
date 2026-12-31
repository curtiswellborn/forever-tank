-- ForeverTank - Tank checklist: paladin
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Righteous Fury, an aura (skipping one another paladin already runs, since two of the same
-- aura don't stack), a seal in combat (optionally a second one to swap to), and a blessing.

local _, ns = ...
local FT = ns.FT
local Ready = ns.Ready

if Ready.class ~= "PALADIN" then
	return
end

local GetTime, ipairs, pairs = GetTime, ipairs, pairs

local RIGHTEOUS_FURY = { id = 25780, en = "Righteous Fury" }

local AURAS = {
	devotion = { id = 465, en = "Devotion Aura" },
	retribution = { id = 7294, en = "Retribution Aura" },
	concentration = { id = 19746, en = "Concentration Aura" },
	shadow = { id = 19876, en = "Shadow Resistance Aura" },
	frost = { id = 19888, en = "Frost Resistance Aura" },
	fire = { id = 19891, en = "Fire Resistance Aura" },
	sanctity = { id = 20218, en = "Sanctity Aura" },
}
local AURA_ORDER = { "devotion", "retribution", "concentration", "shadow", "frost", "fire", "sanctity" }

local SEALS = {
	righteousness = { id = 21084, en = "Seal of Righteousness" },
	fury = { id = 20163, en = "Seal of Fury" }, -- Forever only
	crusader = { id = 21082, en = "Seal of the Crusader" },
	justice = { id = 20164, en = "Seal of Justice" },
	light = { id = 20165, en = "Seal of Light" },
	wisdom = { id = 20166, en = "Seal of Wisdom" },
	command = { id = 20375, en = "Seal of Command" },
}
local SEAL_ORDER = { "righteousness", "fury", "crusader", "justice", "light", "wisdom", "command" }
local SEAL_WARN = 5 -- seconds; seals last 30

local HOLY_SHIELD = { id = 20925, en = "Holy Shield" } -- protection talent: 10 seconds or 4 blocks

-- Each blessing with its Greater version. Salvation isn't here: the Salvation check removes it.
local BLESSINGS = {
	kings = { { id = 20217, en = "Blessing of Kings" }, { id = 25898, en = "Greater Blessing of Kings" } },
	sanctuary = { { id = 20911, en = "Blessing of Sanctuary" }, { id = 25899, en = "Greater Blessing of Sanctuary" } },
	might = { { id = 19740, en = "Blessing of Might" }, { id = 25782, en = "Greater Blessing of Might" } },
	wisdom = { { id = 19742, en = "Blessing of Wisdom" }, { id = 25894, en = "Greater Blessing of Wisdom" } },
	light = { { id = 19977, en = "Blessing of Light" }, { id = 25890, en = "Greater Blessing of Light" } },
}
local BLESSING_ORDER = { "kings", "sanctuary", "might", "wisdom", "light" }
local SALVATION = { { id = 1038, en = "Blessing of Salvation" }, { id = 25895, en = "Greater Blessing of Salvation" } }

local function db()
	return FT.db.profile.ready.paladin
end

---------------------------------------------------------------------------
-- Aura: the first one on the player's list that no other paladin already runs
---------------------------------------------------------------------------

local function AuraList()
	local list, seen = {}, {}
	for _, key in ipairs({ db().aura1, db().aura2, db().aura3 }) do
		if AURAS[key] and not seen[key] then
			seen[key] = true
			list[#list + 1] = key
		end
	end
	return list
end

-- Auras on the player that another paladin runs: key -> true.
local function CoveredAuras()
	local covered = {}
	for key, spell in pairs(AURAS) do
		local entry = Ready:Aura(Ready:Name(spell))
		if entry and not entry.mine then
			covered[key] = true
		end
	end
	return covered
end

-- The aura to run.
local function WantedAura()
	local covered = CoveredAuras()
	for _, key in ipairs(AuraList()) do
		if not covered[key] and Ready:Knows(AURAS[key]) then
			return key
		end
	end
	-- Everything on the list is covered or unknown: keep the first choice.
	local first = AuraList()[1]
	return first and Ready:Knows(AURAS[first]) and first or nil
end

---------------------------------------------------------------------------
-- Seals
---------------------------------------------------------------------------

local function MyBuff(spell)
	local entry = spell and Ready:Aura(Ready:Name(spell))
	return entry and entry.mine and entry or nil
end

-- A short buff wanted only in combat (seals, Holy Shield).
local function CombatBuffState(spell, warn, nagWhenMissing, otherSpell)
	local entry = MyBuff(spell)
	if entry then
		local remaining = entry.expires > 0 and (entry.expires - GetTime()) or nil
		if remaining and remaining <= warn then
			return "expiring", remaining, { mine = true }
		end
		return "ok", remaining, { mine = true }
	end
	if not nagWhenMissing or not Ready:InCombat() or (otherSpell and MyBuff(otherSpell)) then
		return "idle"
	end
	return "missing"
end

local function SealState(key, otherKey, nagWhenMissing)
	return CombatBuffState(SEALS[key], SEAL_WARN, nagWhenMissing, otherKey and SEALS[otherKey])
end

-- Right-click on a seal icon: pick another seal, or swap the two. Picking the seal the other
-- icon shows swaps them too.
local function SealMenu(field)
	local other = field == "seal" and "seal2" or "seal"
	return function(_, button)
		local d = db()
		local current = d[field]
		local entries = {}
		if SEALS[d.seal] and SEALS[d.seal2] and d.seal ~= d.seal2 then
			entries[#entries + 1] = {
				icon = Ready:Icon(SEALS[d[other]]),
				text = "Swap the two seals",
				pick = function()
					d.seal, d.seal2 = d.seal2, d.seal
					Ready:SettingsChanged()
				end,
			}
		end
		for _, key in ipairs(SEAL_ORDER) do
			local spell = SEALS[key]
			if Ready:Knows(spell) and (key ~= d[other] or SEALS[current]) then
				entries[#entries + 1] = {
					icon = Ready:Icon(spell),
					text = Ready:Name(spell),
					current = key == current,
					pick = function()
						if key == d[other] then
							d[other] = current
						end
						d[field] = key
						Ready:SettingsChanged()
					end,
				}
			end
		end
		if field == "seal2" then
			entries[#entries + 1] = {
				text = "No second seal",
				pick = function()
					d.seal2 = ""
					Ready:SettingsChanged()
				end,
			}
		end
		Ready:ShowMenu(button, field == "seal" and "Seal" or "Second seal", entries, Ready.db.menuUp)
	end
end
local SEAL_RIGHT_CLICK = "Right-click: pick another seal, or swap the two."

-- Right-click on the aura or blessing icon: the known spells, with the chosen one marked.
local function PickMenu(button, title, spells, order, current, pick)
	local entries = {}
	for _, key in ipairs(order) do
		local spell = spells[key][1] or spells[key]
		if Ready:Knows(spell) then
			entries[#entries + 1] = {
				icon = Ready:Icon(spell),
				text = Ready:Name(spell),
				current = key == current,
				pick = function()
					pick(key)
					Ready:SettingsChanged()
				end,
			}
		end
	end
	Ready:ShowMenu(button, title, entries, Ready.db.menuUp)
end

-- The picked aura becomes the first choice. If it was the second or third, the two trade
-- places, so picking the old one again restores the list.
local function AuraMenu(_, button)
	PickMenu(button, "Aura", AURAS, AURA_ORDER, db().aura1, function(key)
		local d = db()
		if key == d.aura2 then
			d.aura2 = d.aura1
		elseif key == d.aura3 then
			d.aura3 = d.aura1
		end
		d.aura1 = key
	end)
end

local function BlessingMenu(_, button)
	PickMenu(button, "Blessing on yourself", BLESSINGS, BLESSING_ORDER, db().blessing, function(key)
		db().blessing = key
	end)
end

---------------------------------------------------------------------------
-- Tooltip: which auras or blessings are on you, and from whom (built on hover)
---------------------------------------------------------------------------

local function OnYouLine(name, entry)
	local from = entry.mine and "you" or entry.caster or "unknown caster"
	local left = entry.expires > 0 and entry.expires - GetTime()
	if left then
		from = from .. (left >= 60 and (", %d min left"):format(left / 60) or ", under a minute left")
	end
	return ("On you: %s (%s)"):format(name, from)
end

-- In combat the game hides buffs, so the list is the last one it could read.
local function FinishNotes(lines, none)
	if #lines == 0 then
		lines[1] = none
	end
	if Ready:AurasHidden() then
		lines[#lines + 1] = "|cff999999Buffs are hidden in combat: this is from before.|r"
	end
	return lines
end

local OWN_AURA = { mine = true, expires = 0 }

local function AuraNotes()
	local lines, active = {}, Ready:ActiveForm()
	for _, key in ipairs(AURA_ORDER) do
		local name = Ready:Name(AURAS[key])
		local entry = Ready:Aura(name)
		if name == active then
			entry = OWN_AURA -- the stance bar knows yours, even in combat
		elseif entry and entry.mine then
			entry = nil -- you switched away from it
		end
		if entry then
			lines[#lines + 1] = OnYouLine(name, entry)
		end
	end
	return FinishNotes(lines, "No paladin aura on you.")
end

local function BlessingNotes()
	local lines = {}
	local function Add(list)
		for _, spell in ipairs(list) do
			local name = Ready:Name(spell)
			local entry = Ready:Aura(name)
			if entry then
				lines[#lines + 1] = OnYouLine(name, entry)
			end
		end
	end
	for _, key in ipairs(BLESSING_ORDER) do
		Add(BLESSINGS[key])
	end
	Add(SALVATION)
	return FinishNotes(lines, "No blessing on you.")
end

---------------------------------------------------------------------------
-- Checks
---------------------------------------------------------------------------

local function BlessingNames()
	local names = {}
	for _, key in ipairs(BLESSING_ORDER) do
		for _, spell in ipairs(BLESSINGS[key]) do
			names[#names + 1] = Ready:Name(spell)
		end
	end
	return names
end

Ready.setups[#Ready.setups + 1] = function()
	Ready:TrackBuff(RIGHTEOUS_FURY, 1800)
	local furyNames = Ready:Names(RIGHTEOUS_FURY)
	local blessingNames = BlessingNames()
	for _, spell in pairs(AURAS) do
		Ready:TrackForm(spell) -- paladin auras sit on the stance bar
	end
	for _, spell in pairs(SEALS) do
		Ready:TrackBuff(spell, 30, { group = "seal" })
	end
	for _, list in pairs(BLESSINGS) do
		Ready:TrackBuff(list[1], 3600, { targeted = true })
	end
	Ready:TrackBuff(HOLY_SHIELD, 10)

	Ready:AddCheck({
		key = "righteousFury",
		label = "Righteous Fury",
		order = 10,
		Known = function()
			return Ready:Knows(RIGHTEOUS_FURY)
		end,
		Evaluate = function()
			return Ready:BuffState(furyNames)
		end,
		Action = function()
			local name = Ready:Name(RIGHTEOUS_FURY)
			return { type1 = "spell", spell1 = name, type2 = "macro", macrotext2 = "/cancelaura " .. name }
		end,
		OnRemove = function()
			Ready:DropAura(Ready:Name(RIGHTEOUS_FURY))
		end,
		rightClickText = "Right-click: cancel Righteous Fury.",
		Icon = function()
			return Ready:Icon(RIGHTEOUS_FURY)
		end,
	})

	Ready:AddCheck({
		key = "aura",
		label = "Aura",
		order = 20,
		dynamic = true, -- the aura to cast follows what other paladins run
		Known = function()
			return WantedAura() ~= nil
		end,
		Evaluate = function()
			local want = WantedAura()
			if not want then
				return "idle"
			end
			local wantName = Ready:Name(AURAS[want])
			local info = { suggest = wantName }
			if Ready:ActiveForm() == wantName then
				info.suggest = nil
				return "ok", nil, info
			end
			return "missing", nil, info
		end,
		Action = function()
			local want = WantedAura()
			return want and { type1 = "spell", spell1 = Ready:Name(AURAS[want]) } or nil
		end,
		Icon = function()
			local want = WantedAura()
			return Ready:Icon(want and AURAS[want])
		end,
		Notes = AuraNotes,
		OnRightClick = AuraMenu,
		rightClickText = "Right-click: pick another aura.",
	})

	Ready:AddCheck({
		key = "seal",
		label = "Seal",
		order = 30,
		Known = function()
			return SEALS[db().seal] ~= nil and Ready:Knows(SEALS[db().seal])
		end,
		Evaluate = function()
			return SealState(db().seal, SEALS[db().seal2] and db().seal2 or nil, true)
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(SEALS[db().seal]) }
		end,
		Icon = function()
			return Ready:Icon(SEALS[db().seal])
		end,
		OnRightClick = SealMenu("seal"),
		rightClickText = SEAL_RIGHT_CLICK,
	})

	Ready:AddCheck({
		key = "seal2",
		label = "Second seal (to swap to)",
		order = 31,
		Known = function()
			local key = db().seal2
			return SEALS[key] ~= nil and key ~= db().seal and Ready:Knows(SEALS[key])
		end,
		Evaluate = function()
			return SealState(db().seal2, nil, false)
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(SEALS[db().seal2]) }
		end,
		Icon = function()
			return Ready:Icon(SEALS[db().seal2])
		end,
		OnRightClick = SealMenu("seal2"),
		rightClickText = SEAL_RIGHT_CLICK,
	})

	-- In combat only. Its 4 blocks can end it early; while aura data is hidden the icon
	-- only sees the 10 second timer from your cast.
	Ready:AddCheck({
		key = "holyShield",
		label = "Holy Shield",
		order = 35,
		Known = function()
			return Ready:Knows(HOLY_SHIELD)
		end,
		Evaluate = function()
			return CombatBuffState(HOLY_SHIELD, 2, true)
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(HOLY_SHIELD) }
		end,
		Icon = function()
			return Ready:Icon(HOLY_SHIELD)
		end,
	})

	-- Any blessing counts, from you or another paladin; a click puts your chosen one on you.
	Ready:AddCheck({
		key = "blessing",
		label = "A blessing on you",
		order = 40,
		Known = function()
			local list = BLESSINGS[db().blessing]
			return list ~= nil and Ready:Knows(list[1])
		end,
		Evaluate = function()
			return Ready:BuffState(blessingNames)
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(BLESSINGS[db().blessing][1]), unit1 = "player" }
		end,
		Icon = function()
			return Ready:Icon(BLESSINGS[db().blessing][1])
		end,
		Notes = BlessingNotes,
		OnRightClick = BlessingMenu,
		rightClickText = "Right-click: pick another blessing.",
	})
end

---------------------------------------------------------------------------
-- Settings (shown in the Tank checklist tab)
---------------------------------------------------------------------------

-- Only spells the player knows are listed; the sort list must name exactly those keys,
-- or the dropdown shows a blank row for each unknown one.
local function Choices(spells, order, withNone)
	local function Known()
		local values = withNone and { [""] = "|cff999999(none)|r" } or {}
		local sorted = withNone and { "" } or {}
		for _, key in ipairs(order) do
			local spell = spells[key]
			spell = spell[1] or spell
			if Ready:Knows(spell) then
				values[key] = Ready:Name(spell)
				sorted[#sorted + 1] = key
			end
		end
		return values, sorted
	end
	return function()
		return (Known())
	end, function()
		return select(2, Known())
	end
end

local function Option(name, desc, order, values, sorting)
	return {
		type = "select",
		name = name,
		desc = desc,
		order = order,
		values = values,
		sorting = sorting,
		get = function(info)
			return db()[info[#info]]
		end,
		set = function(info, value)
			db()[info[#info]] = value
			FT:ApplySettings()
		end,
	}
end

function Ready:ClassOptions()
	local auraValues, auraSort = Choices(AURAS, AURA_ORDER)
	local sealValues, sealSort = Choices(SEALS, SEAL_ORDER)
	local seal2Values, seal2Sort = Choices(SEALS, SEAL_ORDER, true)
	local blessValues, blessSort = Choices(BLESSINGS, BLESSING_ORDER)
	local auraDesc = "If another paladin in your group already runs this aura (two of the same don't stack), the checklist asks for your next choice instead."
	return {
		header = { type = "header", name = "Paladin", order = 1 },
		aura1 = Option("Aura: first choice", auraDesc, 2, auraValues, auraSort),
		aura2 = Option("Aura: second choice", auraDesc, 3, auraValues, auraSort),
		aura3 = Option("Aura: third choice", auraDesc, 4, auraValues, auraSort),
		seal = Option("Seal", "The seal you want up in combat.", 5, sealValues, sealSort),
		seal2 = Option("Second seal", "Optional: a second seal icon, to swap between two seals.", 6, seal2Values, seal2Sort),
		blessing = Option("Blessing on yourself", "Cast by a click when no paladin has blessed you.", 7, blessValues, blessSort),
	}
end

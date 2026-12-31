-- ForeverTank - Tank checklist: enchant check
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- One icon at the end of the consumables box: red when an item you wear could have an enchant
-- and has none. Any enchant counts. The tooltip names the slots, and each slot can be ignored
-- in the settings (ready.enchants.ignore).
--
-- Each slot also has a recommended enchant per class and spec, from the class guides. It's named
-- in the icon's tooltip and on the tooltip of gear you wear. It's only advice: another enchant
-- is never called wrong.
--
-- The enchant ID is the second number in an item link. Gear is read only after it changed and
-- only out of combat: events mark it stale, and the next update reads it once.

local _, ns = ...
local FT = ns.FT
local Ready = ns.Ready

if not Ready.TANK_CLASSES[Ready.class] then
	return
end

local ipairs, tonumber, wipe = ipairs, tonumber, wipe
local format = string.format
local Plain = Ready.Plain

local GetInventoryItemLink, GetInventoryItemID = GetInventoryItemLink, GetInventoryItemID
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

local ICON = "Interface\\Icons\\Trade_Engraving"

-- key: settings key; id: inventory slot. Rings, trinkets, waist and ranged aren't checked.
local SLOTS = {
	{ key = "head", id = 1, label = "Head" },
	{ key = "neck", id = 2, label = "Neck" },
	{ key = "shoulders", id = 3, label = "Shoulders" },
	{ key = "cloak", id = 15, label = "Cloak" },
	{ key = "chest", id = 5, label = "Chest" },
	{ key = "bracers", id = 9, label = "Bracers" },
	{ key = "gloves", id = 10, label = "Gloves" },
	{ key = "legs", id = 7, label = "Legs" },
	{ key = "boots", id = 8, label = "Boots" },
	{ key = "mainHand", id = 16, label = "Main hand" },
	{ key = "offHand", id = 17, label = "Off hand" },
}
Ready.enchantSlots = SLOTS

-- What can be enchanted in the off hand: a shield or a weapon, not a held item.
local OFF_HAND = { INVTYPE_SHIELD = true, INVTYPE_WEAPON = true, INVTYPE_WEAPONOFFHAND = true }

local SLOT_BY_ID = {}
for _, slot in ipairs(SLOTS) do
	SLOT_BY_ID[slot.id] = slot
end

-- Enchants by name: s = the enchanting spell, i = the item that applies it. en is the English
-- name, shown until the game has its own; stat tells apart items that share a name.
local E = {
	-- Head and legs
	constitution = { i = 11642, en = "Lesser Arcanum of Constitution" },
	voracityStr = { i = 11645, en = "Lesser Arcanum of Voracity", stat = "Strength" },
	voracitySta = { i = 11646, en = "Lesser Arcanum of Voracity", stat = "Stamina" },
	voracityAgi = { i = 11647, en = "Lesser Arcanum of Voracity", stat = "Agility" },
	rapidity = { i = 18329, en = "Arcanum of Rapidity" },
	focus = { i = 18330, en = "Arcanum of Focus" },
	protection = { i = 18331, en = "Arcanum of Protection" },
	-- Shoulders
	mantle = { i = 18182, en = "Chromatic Mantle of the Dawn" },
	mantleNature = { i = 18172, en = "Nature Mantle of the Dawn" },
	-- Neck
	neckDeflection = { s = 1249060, en = "Enchant Necklace - Deflection" },
	neckSpell = { s = 1249057, en = "Enchant Necklace - Spell Power" },
	neckStr = { s = 1249019, en = "Enchant Necklace - Strength" },
	neckAgi = { s = 1249059, en = "Enchant Necklace - Agility" },
	-- Cloak
	cloakAgi = { s = 1219587, en = "Enchant Cloak - Agility" },
	cloakDefense = { s = 20015, en = "Enchant Cloak - Superior Defense" },
	cloakLesserAgi = { s = 13882, en = "Enchant Cloak - Lesser Agility" },
	-- Chest
	chestSta = { s = 20026, en = "Enchant Chest - Major Stamina" },
	chestStats = { s = 20025, en = "Enchant Chest - Greater Stats" },
	chestLesserStats = { s = 13941, en = "Enchant Chest - Stats" },
	-- Bracers
	wristDeflection = { s = 1248665, en = "Enchant Bracer - Superior Deflection" },
	wristSta = { s = 20011, en = "Enchant Bracer - Superior Stamina" },
	wristStr = { s = 20010, en = "Enchant Bracer - Superior Strength" },
	wristAgi = { s = 1248599, en = "Enchant Bracer - Superior Agility" },
	wristGreaterAgi = { s = 1248500, en = "Enchant Bracer - Greater Agility" },
	wristSpell = { s = 1220624, en = "Enchant Bracer - Greater Spellpower" },
	-- Gloves
	glovesHoly = { s = 1213622, en = "Enchant Gloves - Holy Power" },
	glovesStr = { s = 1248640, en = "Enchant Gloves - Superior Strength" },
	glovesGreaterStr = { s = 20013, en = "Enchant Gloves - Greater Strength" },
	glovesAgi = { s = 20012, en = "Enchant Gloves - Greater Agility" },
	glovesSuperiorAgi = { s = 25080, en = "Enchant Gloves - Superior Agility" },
	glovesLesserAgi = { s = 13815, en = "Enchant Gloves - Agility" },
	glovesHaste = { s = 13948, en = "Enchant Gloves - Minor Haste" },
	-- Boots
	bootsSta = { s = 20020, en = "Enchant Boots - Greater Stamina" },
	bootsAgi = { s = 20023, en = "Enchant Boots - Greater Agility" },
	bootsLesserAgi = { s = 13935, en = "Enchant Boots - Agility" },
	bootsSpeed = { s = 1328948, en = "Enchant Boots - Speed" },
	-- Armor kits (chest, gloves, legs, boots)
	kitRugged = { i = 15564, en = "Rugged Armor Kit" },
	kitMystic = { i = 252487, en = "Mystic Rugged Armor Kit" },
	kitForceful = { i = 252488, en = "Forceful Rugged Armor Kit" },
	kitWild = { i = 279258, en = "Wild Leather Armor Kit" },
	-- Weapon (twoHand: only for two-handed weapons)
	crusader = { s = 20034, en = "Enchant Weapon - Crusader" },
	weaponAgi = { s = 23800, en = "Enchant Weapon - Agility" },
	recovery = { s = 1248760, en = "Enchant Weapon - Recovery" },
	fiery = { s = 13898, en = "Enchant Weapon - Fiery Weapon" },
	lifestealing = { s = 20032, en = "Enchant Weapon - Lifestealing" },
	weaponStr = { s = 23799, en = "Enchant Weapon - Strength" },
	impact = { s = 20030, en = "Enchant 2H Weapon - Superior Impact", twoHand = true },
	agility2H = { s = 27837, en = "Enchant 2H Weapon - Agility", twoHand = true },
	spellblasting = { s = 1219580, en = "Enchant 2H Weapon - Spellblasting", twoHand = true },
	counterweight = { i = 6043, en = "Iron Counterweight", twoHand = true },
	-- Shield
	shieldGreaterSta = { s = 20017, en = "Enchant Shield - Greater Stamina" },
	shieldSta = { s = 1219581, en = "Enchant Shield - Excellent Stamina" },
	shieldBlock = { s = 13689, en = "Enchant Shield - Lesser Block" },
	shieldCrit = { s = 1220623, en = "Enchant Shield - Critical Strike" },
	mithrilSpike = { i = 7967, en = "Mithril Shield Spike" },
	spike = { i = 12645, en = "Thorium Shield Spike" },
}

-- The guides' first pick per slot: a defensive and an offensive set for tanks, one for the
-- off-spec (Ret, Fury or Arms, cat). weapon1H replaces weapon when it isn't two-handed.
-- also: the guides' alternatives per slot, where they list any (the Fury guide has none).
local PICKS = ({
	PALADIN = {
		defensive = { -- head and legs: more health than the enchant guide's Voracity (Stamina)
			head = E.constitution, neck = E.neckDeflection, shoulders = E.mantle, cloak = E.cloakAgi,
			chest = E.chestSta, bracers = E.wristDeflection, gloves = E.kitRugged, legs = E.constitution,
			boots = E.bootsSta, weapon = E.weaponAgi, shield = E.shieldGreaterSta,
			also = {
				head = { E.protection }, shoulders = { E.mantleNature }, neck = { E.neckAgi },
				cloak = { E.cloakDefense }, chest = { E.kitRugged }, bracers = { E.wristSta },
				gloves = { E.glovesAgi }, legs = { E.protection, E.kitRugged },
				boots = { E.kitRugged }, weapon = { E.recovery }, shield = { E.shieldBlock },
			},
		},
		offensive = {
			head = E.focus, neck = E.neckSpell, shoulders = E.mantle, cloak = E.cloakAgi,
			chest = E.kitMystic, bracers = E.wristSpell, gloves = E.glovesHoly, legs = E.focus,
			boots = E.kitMystic, weapon = E.crusader, shield = E.spike,
			also = {
				shoulders = { E.mantleNature }, cloak = { E.cloakDefense }, chest = { E.chestStats },
				bracers = { E.wristStr }, gloves = { E.glovesStr }, legs = { E.kitMystic },
				weapon = { E.fiery, E.lifestealing }, shield = { E.mithrilSpike },
			},
		},
		offspec = { -- the Ret guide has no shoulder pick
			head = E.rapidity, neck = E.neckSpell, cloak = E.cloakAgi, chest = E.chestStats,
			bracers = E.wristSpell, gloves = E.glovesHoly, legs = E.rapidity, boots = E.bootsAgi,
			weapon = E.crusader,
			also = {
				neck = { E.neckStr }, bracers = { E.wristStr }, gloves = { E.glovesHaste, E.glovesGreaterStr },
				weapon = { E.spellblasting, E.counterweight },
			},
		},
	},
	WARRIOR = {
		defensive = {
			head = E.constitution, neck = E.neckDeflection, shoulders = E.mantle, cloak = E.cloakAgi,
			chest = E.kitWild, bracers = E.wristSta, gloves = E.kitWild, legs = E.kitWild,
			boots = E.kitWild, weapon = E.weaponAgi, shield = E.shieldSta,
			also = {
				head = { E.protection }, shoulders = { E.mantleNature }, neck = { E.neckAgi },
				cloak = { E.cloakDefense }, chest = { E.chestSta }, bracers = { E.wristDeflection }, gloves = { E.glovesAgi },
				legs = { E.constitution, E.protection }, boots = { E.bootsSta }, weapon = { E.recovery },
				shield = { E.shieldGreaterSta, E.shieldBlock },
			},
		},
		offensive = {
			head = E.voracityStr, neck = E.neckStr, shoulders = E.mantle, cloak = E.cloakAgi,
			chest = E.chestStats, bracers = E.wristStr, gloves = E.glovesStr, legs = E.voracityStr,
			boots = E.bootsAgi, weapon = E.crusader, shield = E.spike,
			also = {
				shoulders = { E.mantleNature }, cloak = { E.cloakDefense }, chest = { E.kitForceful },
				bracers = { E.wristAgi }, gloves = { E.kitForceful, E.glovesAgi }, legs = { E.kitForceful },
				boots = { E.kitForceful }, weapon = { E.fiery, E.weaponStr },
				shield = { E.shieldCrit, E.mithrilSpike },
			},
		},
		offspec = {
			head = E.rapidity, neck = E.neckStr, shoulders = E.mantle, cloak = E.cloakAgi,
			chest = E.chestStats, bracers = E.wristStr, gloves = E.glovesGreaterStr, legs = E.rapidity,
			boots = E.bootsSpeed, weapon = E.crusader,
		},
	},
	DRUID = {
		defensive = {
			head = E.voracitySta, neck = E.neckDeflection, shoulders = E.mantle, cloak = E.cloakDefense,
			chest = E.kitRugged, bracers = E.wristDeflection, gloves = E.kitRugged, legs = E.kitRugged,
			boots = E.kitRugged, weapon = E.recovery,
			also = {
				chest = { E.chestSta }, bracers = { E.wristSta }, gloves = { E.kitForceful },
				weapon = { E.agility2H },
			},
		},
		offensive = {
			head = E.voracityStr, neck = E.neckStr, shoulders = E.mantle, cloak = E.cloakAgi,
			chest = E.chestStats, bracers = E.wristStr, gloves = E.glovesStr, legs = E.voracityStr,
			boots = E.kitForceful, weapon = E.crusader,
			also = {
				chest = { E.kitForceful }, bracers = { E.wristAgi }, gloves = { E.glovesSuperiorAgi },
				legs = { E.kitForceful }, weapon = { E.impact, E.counterweight },
			},
		},
		offspec = {
			head = E.voracityAgi, neck = E.neckAgi, shoulders = E.mantle, cloak = E.cloakAgi,
			chest = E.chestStats, bracers = E.wristAgi, gloves = E.glovesAgi, legs = E.voracityAgi,
			boots = E.bootsAgi, weapon = E.impact, weapon1H = E.crusader,
			also = {
				-- The guide's "Cheaper" and "Hybrid" (off-tank) columns.
				head = { E.rapidity, E.voracitySta }, neck = { E.neckStr }, shoulders = { E.mantleNature },
				cloak = { E.cloakLesserAgi, E.cloakDefense }, chest = { E.chestLesserStats, E.kitRugged },
				bracers = { E.wristGreaterAgi, E.wristSta }, gloves = { E.glovesLesserAgi, E.kitRugged },
				legs = { E.kitForceful, E.kitRugged }, boots = { E.bootsLesserAgi, E.bootsSpeed },
				weapon = { E.crusader },
			},
		},
	},
})[Ready.class]

local missing = {} -- slots without an enchant
local scannedRole -- the talent set the last look was for
local stale = true -- gear changed since the last look
local pending = false -- an item's link wasn't there yet
local scanned = false

local function Settings()
	return FT.db.profile.ready.enchants
end

local function EquipLoc(itemID)
	return GetItemInfoInstant and Plain((select(4, GetItemInfoInstant(itemID)))) or ""
end

local function Enchantable(slot, itemID)
	return slot.key ~= "offHand" or OFF_HAND[EquipLoc(itemID)] or false
end

-- The active set: the off-spec's, or the tank set picked in the settings.
local function ActivePicks()
	return PICKS[Ready:ConsumableRole() == "offspec" and "offspec" or Settings().style] or PICKS.defensive
end

-- The recommended enchant for the item in a slot, or nil when the guides have none.
local function Recommended(slot, itemID)
	local picks = ActivePicks()
	if slot.key == "mainHand" then
		return EquipLoc(itemID) ~= "INVTYPE_2HWEAPON" and picks.weapon1H or picks.weapon
	elseif slot.key == "offHand" then
		if EquipLoc(itemID) == "INVTYPE_SHIELD" then
			return picks.shield
		end
		return picks.weapon1H or picks.weapon
	end
	return picks[slot.key]
end

-- "Enchant Bracer - Superior Strength" reads better as "Superior Strength" next to the slot.
local function EnchantName(pick)
	local name = pick.i and (Ready:ItemName(pick.i) or pick.en) or Ready:SpellName(pick.s, pick.en)
	if pick.s then
		name = name:match(" %- (.+)$") or name
	end
	return pick.stat and format("%s (%s)", name, pick.stat) or name
end

-- The guides' alternatives for the item in a slot as text, or nil. Built on hover only.
local function AlsoGood(slot, itemID, pick)
	local loc = EquipLoc(itemID)
	local key = slot.key
	if key == "mainHand" or key == "offHand" then
		key = loc == "INVTYPE_SHIELD" and "shield" or "weapon"
	end
	local also = ActivePicks().also
	local text
	for _, other in ipairs(also and also[key] or {}) do
		if other ~= pick and (not other.twoHand or loc == "INVTYPE_2HWEAPON") then
			text = text and (text .. ", " .. EnchantName(other)) or EnchantName(other)
		end
	end
	return text
end

-- Shoulders count only when the guides have a pick for them.
local function Checked(slot, itemID)
	return not Settings().ignore[slot.key] and Enchantable(slot, itemID)
		and (slot.key ~= "shoulders" or Recommended(slot, itemID) ~= nil)
end

-- The enchant ID on an equipped item (0 = none), or nil when the game has no link yet.
local function EnchantOn(slot)
	local link = Plain(GetInventoryItemLink("player", slot.id))
	local enchant = link and link:match("item:%d+:(%d*)")
	return enchant and (tonumber(enchant) or 0) or nil
end

local function Scan()
	stale, pending, scanned = false, false, true
	scannedRole = Ready:ConsumableRole()
	wipe(missing)
	for _, slot in ipairs(SLOTS) do
		local itemID = Plain(GetInventoryItemID("player", slot.id))
		if itemID and Checked(slot, itemID) then
			local enchant = EnchantOn(slot)
			if enchant == nil then
				pending = true
			elseif enchant == 0 then
				missing[#missing + 1] = slot
			end
		end
	end
end

-- Gear or a setting changed.
function Ready:EnchantsChanged()
	stale = true
end

-- Item data arrived: look again only if something was missing last time.
function Ready:EnchantItemLoaded()
	if pending then
		stale = true
	end
end

local function Evaluate()
	if (stale or scannedRole ~= Ready:ConsumableRole()) and not Ready:InCombat() then
		Scan()
	end
	if not scanned then
		return "idle"
	end
	return missing[1] and "unenchanted" or "ok"
end

-- Tooltip lines: each slot without an enchant, with the recommended one. Built on hover only.
local function Notes()
	local lines = {}
	for i, slot in ipairs(missing) do
		local itemID = Plain(GetInventoryItemID("player", slot.id))
		local pick = itemID and Recommended(slot, itemID)
		lines[i] = pick and format("%s: |cff99ccff%s|r", slot.label, EnchantName(pick)) or slot.label
	end
	return lines
end

-- The recommended enchant on the tooltip of gear you wear, and the alternatives. Only the call that shows an equipped item is
-- hooked, so bags, loot and the auction house are left alone.
local function AddToTooltip(tooltip, unit, slotID)
	if not Settings().tooltip or not Ready:IsEnabled() or Ready:InCombat() then
		return
	end
	if Plain(unit) ~= "player" then
		return
	end
	local slot = SLOT_BY_ID[Plain(slotID) or 0]
	local itemID = slot and Plain(GetInventoryItemID("player", slot.id))
	local pick = itemID and Checked(slot, itemID) and Recommended(slot, itemID)
	if pick then
		tooltip:AddLine("ForeverTank", 1, 0.82, 0) -- says which addon the line is from
		tooltip:AddLine("Recommended enchant: " .. EnchantName(pick), 0.6, 0.8, 1, true)
		local also = AlsoGood(slot, itemID, pick)
		if also then
			tooltip:AddLine("Also good: " .. also, 0.7, 0.7, 0.7, true)
		end
		tooltip:Show() -- resize for the new lines
	end
end

Ready.setups[#Ready.setups + 1] = function()
	if hooksecurefunc and GameTooltip and GameTooltip.SetInventoryItem then
		hooksecurefunc(GameTooltip, "SetInventoryItem", AddToTooltip)
	end
	Ready:AddCheck({
		key = "enchants",
		label = "Enchants",
		bar = "consumables",
		order = 200, -- after every consumable
		Known = function()
			return Settings().shown
		end,
		Evaluate = Evaluate,
		Icon = function()
			return ICON
		end,
		stateText = {
			ok = "|cff33dd33Everything is enchanted|r",
			unenchanted = "|cffff4444Not everything is enchanted|r",
		},
		Notes = Notes,
		clickText = "Ignore a slot in /ft config > Consumables.",
	})
end

-- For /ft ready probe: the enchant ID the game reports for each slot.
function Ready:ProbeEnchants()
	for _, slot in ipairs(SLOTS) do
		local itemID = Plain(GetInventoryItemID("player", slot.id))
		if itemID then
			local pick = Recommended(slot, itemID)
			print(format("  %s: item %d, enchant %s, recommended %s%s%s", slot.label, itemID,
				tostring(EnchantOn(slot)), pick and EnchantName(pick) or "none",
				Enchantable(slot, itemID) and "" or ", can't be enchanted",
				Settings().ignore[slot.key] and ", ignored" or ""))
		end
	end
end

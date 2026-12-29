-- ForeverTank - Tank checklist: consumables
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Food, flask, three elixirs, a potion and a weapon oil or stone, shown in their own box
-- ("Consumables"). Each slot uses the player's chosen item, or a default for the class when
-- none is chosen, so resetting the settings always brings the defaults back.
--
-- There are two sets: one for a tank spec and one for the off-spec (Ret, Fury or Arms, cat),
-- each with its own defaults and saved choices. Ready:SpecRole() says which one is active.
--
-- Buff slots show the buff's time left; when it's missing and the item is in your bags, a click
-- uses it. The potion shows its cooldown instead. Item IDs are from the game's own data on
-- Forever (some items there have Forever-only IDs or names).

local _, ns = ...
local FT = ns.FT
local Ready = ns.Ready

if not Ready.TANK_CLASSES[Ready.class] then
	return
end

local GetTime, pairs, ipairs, type, tonumber, wipe = GetTime, pairs, ipairs, type, tonumber, wipe
local format = string.format
local Plain = Ready.Plain
local CLASS = Ready.class
local issecretvalue = issecretvalue or function()
	return false
end

local GetItemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
local GetItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
local GetItemName = (C_Item and C_Item.GetItemNameByID) or function(id)
	return GetItemInfo and (GetItemInfo(id)) or nil
end
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local GetItemCooldown = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
local RequestItem = C_Item and C_Item.RequestLoadItemDataByID

local WELL_FED = { id = 19705, en = "Well Fed" }
local POTION_COOLDOWN = 120
local WEAPON_DURATION = 1800 -- oils and stones last 30 minutes
local QUESTION_MARK = 134400

local ELIXIRS = { 250329, 13445, 8951, 250335, 250334, 13454, 21546, 13452, 9206, 250351, 12451, 12460, 12820, 9088, 250341, 20004 }
-- A slot's default for the logged-in class; nil means the class has no such slot in that set.
local function ByClass(picks)
	return picks[CLASS]
end

-- kind: "food" (any Well Fed counts), "flask" (any flask on the list counts), "elixir" (the
-- chosen one), "potion" (cooldown), "weapon" (main hand oil or stone).
local SLOTS = {
	{
		key = "food",
		label = "Food",
		kind = "food",
		-- Chimaerok Chops, Savory Turtle Stew, Clam Linguine (Stamina); Smoked Desert Dumplings,
		-- Steaming Stag Steak, Bear Bruscitti (Strength); Swiftstrike Steak, Flank au Poivre
		-- (Agility); Lobster Stew, Baked Salmon (spell damage)
		choices = { 21023, 250068, 250081, 20452, 250071, 250070, 250072, 250069, 13933, 13935 },
		-- Paladin threat comes from spell power: Lobster Stew. Off-spec: spell damage for Ret,
		-- Strength for Fury, Agility for cat.
		tank = ByClass({ PALADIN = 13933, WARRIOR = 250081, DRUID = 250081 }),
		offspec = ByClass({ PALADIN = 13933, WARRIOR = 20452, DRUID = 250072 }),
	},
	{
		key = "flask",
		label = "Flask",
		kind = "flask",
		-- Titans, Supreme Power, Distilled Wisdom, Chromatic Resistance, Natural Aggression,
		-- Natural Precision, Natural Accuracy, Natural Swiftness, Petrification
		choices = { 13510, 13512, 13511, 13513, 274274, 274275, 274273, 274276, 13506 },
		tank = 13510,
		offspec = ByClass({ PALADIN = 13512, WARRIOR = 274274, DRUID = 274274 }),
		duration = 7200,
	},
	{
		key = "elixir1",
		label = "Elixir",
		kind = "elixir",
		choices = ELIXIRS,
		-- Elixir of the Phalanx gives health and armor. Off-spec: Elixir of the Mongoose.
		tank = 250329,
		offspec = 13452,
		duration = 3600,
	},
	{
		key = "elixir2",
		label = "Second elixir",
		kind = "elixir",
		choices = ELIXIRS,
		-- Paladin threat comes from spell power; warriors and druids take agility (Phalanx
		-- already gives health). Off-spec: Greater Arcane Elixir for Ret, Juju Power for others.
		tank = ByClass({ PALADIN = 13454, WARRIOR = 13452, DRUID = 13452 }),
		offspec = ByClass({ PALADIN = 13454, WARRIOR = 12451, DRUID = 12451 }),
		duration = 3600,
	},
	{
		key = "elixir3",
		label = "Third elixir",
		kind = "elixir",
		choices = ELIXIRS,
		-- Tank: Elixir of Holy Power for paladins (it stacks with Greater Arcane Elixir), Juju
		-- Power (Strength) for warriors and druids.
		-- Off-spec: Holy Power for Ret, Juju Might for the others.
		tank = ByClass({ PALADIN = 21546, WARRIOR = 12451, DRUID = 12451 }),
		offspec = ByClass({ PALADIN = 21546, WARRIOR = 12460, DRUID = 12460 }),
		duration = 3600,
	},
	{
		key = "potion",
		label = "Potion",
		kind = "potion",
		-- Greater Stoneshield, Major Healing, Major Spellblasting, Major Frenzy, Major Mana,
		-- Mighty Rage, Free Action, Greater Fire Protection, Living Action
		choices = { 13455, 13446, 250937, 250943, 13444, 13442, 5634, 13457, 20008 },
		-- Greater Stoneshield, the tank potion. Healing potions stay a right-click away.
		-- Off-spec: Major Spellblasting for Ret, Mighty Rage (rage and Strength) for the others.
		tank = 13455,
		offspec = ByClass({ PALADIN = 250937, WARRIOR = 13442, DRUID = 13442 }),
	},
	{
		key = "weapon",
		label = "Weapon oil or stone",
		kind = "weapon",
		-- Frost Oil, Shadow Oil, Brilliant Wizard Oil, Wizard Oil, Brilliant Mana Oil, Elemental
		-- Sharpening Stone, Dense Sharpening Stone, Dense Weightstone (weaker ones from FAMILIES)
		choices = { 3829, 3824, 20749, 20750, 20748, 18262, 12404, 12643 },
		-- Stones also raise feral damage on Forever, so druids take a Dense Weightstone.
		-- Off-spec: Shadow Oil for Ret, Elemental Sharpening Stone for Fury.
		tank = ByClass({ PALADIN = 3829, WARRIOR = 18262, DRUID = 12643 }),
		offspec = ByClass({ PALADIN = 3824, WARRIOR = 18262, DRUID = 12643 }),
	},
}
Ready.consumableSlots = SLOTS
for _, slot in ipairs(SLOTS) do
	slot.names = {} -- buff names that count for this slot, filled by Rebuild
	slot.lesserNames = {} -- buffs from weaker versions of the chosen item
	slot.others = {} -- flask only: { name } lists for the other flasks (one at a time)
	slot.default = slot.tank -- the active set's default, set by ApplyRole
end

-- Weaker versions of the same consumable, best first (Forever item IDs). A weaker one counts,
-- with an orange mark, and the icon uses it when the better one isn't in your bags.
local FAMILIES = {
	{ 13445, 8951, 3389, 5997 }, -- Elixir of Greater Defense, Defense, Lesser Defense, Minor Defense
	{ 250335, 250334, 3825, 2458 }, -- Elixir of Greater Fortitude, Fortitude, Lesser and Minor Fortitude
	{ 13454, 9155, 250342, 247754 }, -- Greater Arcane Elixir, Arcane Elixir, Lesser and Minor Arcane Elixir
	-- Strength: Juju Power (overrides the elixirs), Elixir of the Grizzly, Greater Strength, Brute
	-- Force, Ferocity, Strength, Ogre Strength, Minor Strength
	{ 12451, 250351, 9206, 13453, 250350, 250349, 3391, 2454 },
	-- Elixir of the Mongoose, Greater Agility, Agility, Lesser Agility, Minor Agility
	{ 13452, 9187, 8949, 3390, 2457 },
	{ 12460, 12820, 246948 }, -- Attack power: Juju Might, Winterfall Firewater, Distilled Firewater
	{ 250341, 20007, 250340, 250339 }, -- Greater Mageblood, Mageblood, Lesser, Minor Mageblood Elixir
	{ 20004, 3826, 3388, 3382 }, -- Major Troll's Blood, Troll's Blood, Lesser, Minor Troll's Blood Elixir
	-- Food, by the level it needs (45 first)
	{ 21023, 250068, 250081, 16971, 16766, 17222 }, -- Stamina: Chimaerok Chops, then the stews
	{ 13933, 13935, 6887, 13931, 274971, 21217, 21072, 5095 }, -- Spell damage: Lobster Stew, Baked Salmon, ...
	-- Strength: Smoked Desert Dumplings, Steaming Stag Steak, Bear Bruscitti, Savory Stag Sliders, ...
	{ 20452, 250071, 250070, 250065, 250074, 274976, 2685, 5480, 724, 3726, 3220, 2687, 2888, 2681, 6890 },
	-- Agility: Swiftstrike Steak, Flank au Poivre, Tender Wolf Steak (two IDs), Jungle Stew, ...
	{ 250072, 250069, 18045, 287973, 12212, 13851, 20074, 3728, 3664, 3727, 12209, 1017, 2684, 3662, 2680 },
	-- Major, Superior, Greater Healing Potion, Healing Potion, Lesser, Minor (most have two IDs)
	{ 13446, 223913, 3928, 1710, 223914, 287977, 929, 858, 287967, 118, 287966 },
	-- Major, Superior, Greater Mana Potion, Mana Potion, Lesser, Minor (two IDs each)
	{ 13444, 13443, 6149, 3827, 3385, 287969, 2455, 287968 },
	{ 5634, 287976 }, -- Free Action Potion (two IDs)
	{ 13455, 4623 }, -- Greater and Lesser Stoneshield Potion
	{ 250937, 250936, 250935, 250934, 250933, 250932 }, -- Major to Minor Spellblasting Potion
	{ 250943, 250942, 250941, 250940, 250939, 250938 }, -- Major to Minor Frenzy Potion
	{ 13442, 5633, 5631 }, -- Mighty, Great Rage Potion, Rage Potion
	{ 13457, 6049 }, -- Greater Fire Protection Potion, Fire Protection Potion
	{ 20749, 20750, 20746, 287979, 20744 }, -- Brilliant, Wizard, Lesser (two IDs), Minor Wizard Oil
	{ 20748, 20747, 20745 }, -- Brilliant, Lesser, Minor Mana Oil
	-- Elemental (two IDs), Dense, Solid, Heavy, Coarse, Rough (two IDs) Sharpening Stone
	{ 18262, 287980, 12404, 7964, 2871, 2863, 2862, 287978 },
	{ 12643, 7965, 3241, 3240, 3239 }, -- Dense, Solid, Heavy, Coarse, Rough Weightstone
}
local LESSER, FAMILY_OF, NONE = {}, {}, {}
for _, family in ipairs(FAMILIES) do
	for i, id in ipairs(family) do
		FAMILY_OF[id] = family
		local weaker = {}
		for j = i + 1, #family do
			weaker[#weaker + 1] = family[j]
		end
		LESSER[id] = weaker
	end
end

local counts = {} -- slot key -> number in bags
local spellSlot = {} -- item use spell name -> slot (to notice our own potion and oil uses)
local potionEnds = 0 -- GetTime() the potion cooldown ends
local weaponEnds -- GetTime() the main hand oil or stone runs out; nil = none on it

local function Settings()
	return FT.db.profile.ready.consumables
end

local role = "tank" -- the set the slots are built for: "tank" or "offspec"

-- A slot's default in a set (the active one when which is nil).
function Ready:ConsumableDefault(slot, which)
	if (which or role) == "offspec" then
		return slot.offspec
	end
	return slot.tank
end

-- The saved choices of a set: [slot key] = { off = true, item = id or name }.
function Ready:ConsumableChoices(which)
	local settings = Settings()
	if (which or role) == "offspec" then
		settings.osSlots = settings.osSlots or {}
		return settings.osSlots
	end
	return settings.slots
end

function Ready:ConsumableRole()
	return role
end

local function ApplyRole()
	role = Ready:SpecRole()
	for _, slot in ipairs(SLOTS) do
		slot.default = Ready:ConsumableDefault(slot, role)
	end
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------

-- nil until the game has the item's data; asking also requests it (names of items you don't
-- carry arrive a moment later).
function Ready:ItemName(id)
	if not id then
		return nil
	end
	local name = Plain(GetItemName(id))
	if not name and C_Item and C_Item.RequestLoadItemDataByID then
		pcall(C_Item.RequestLoadItemDataByID, id)
	end
	return name
end

local function ItemSpell(id)
	if not (id and GetItemSpell) then
		return nil
	end
	return Plain((GetItemSpell(id)))
end

-- A saved choice: an item ID, or a name or "item:123" typed into the "Other item" box.
local function Resolve(value)
	if type(value) == "number" then
		return value
	end
	if type(value) ~= "string" or value == "" then
		return nil
	end
	local id = tonumber(value:match("^%s*(%d+)%s*$") or value:match("item:(%d+)"))
	if id then
		return id
	end
	return GetItemInfoInstant and Plain((GetItemInfoInstant(value))) or nil
end

local function Override(slot)
	local saved = Ready:ConsumableChoices()[slot.key]
	return saved and saved.item
end

-- Works out which item a slot uses. Runs when settings change or item data arrives (a typed
-- name is looked up then, not on every tick).
local function ResolveSlot(slot)
	local saved = Override(slot)
	local id = saved ~= nil and Resolve(saved) or nil
	slot.notFound = saved ~= nil and id == nil
	slot.item = id or slot.default
	slot.resolved = true
end

-- The item this slot uses: the player's choice, or the class default. The second value is
-- true when a typed item couldn't be found (the default is used then).
function Ready:ConsumableItem(slot)
	if not slot.resolved then
		ResolveSlot(slot)
	end
	return slot.item, slot.notFound
end

function Ready:ConsumableOn(slot, which)
	local saved = self:ConsumableChoices(which)[slot.key]
	return not (saved and saved.off)
end

local function CountOf(id)
	return id and GetItemCount and Plain(GetItemCount(id)) or nil
end

-- What a click uses (slot.use): the chosen item, or the best weaker version you carry when
-- you have none of it. An icon is only clickable while you carry something, so when that
-- changes its button is re-bound (after combat if needed).
local function RefreshCounts()
	local changed = false
	for _, slot in ipairs(SLOTS) do
		local id = Ready:ConsumableItem(slot)
		local use, count = id, CountOf(id)
		if count ~= nil or not id then
			count = count or 0
			if count == 0 then
				for _, weaker in ipairs(LESSER[id] or NONE) do
					local n = CountOf(weaker)
					if n and n > 0 then
						use, count = weaker, n
						break
					end
				end
			end
			if use ~= slot.use or ((counts[slot.key] or 0) > 0) ~= (count > 0) then
				changed = true
			end
			slot.use = use
			counts[slot.key] = count
		end
	end
	if changed then
		Ready:QueueLayout()
	end
end

-- Hidden like auras in combat on Forever: ask before reading cooldowns.
local function CooldownsHidden()
	local api = C_Secrets and C_Secrets.ShouldCooldownsBeSecret
	if not api then
		return false
	end
	local ok, secret = pcall(api)
	if not ok or secret == nil or issecretvalue(secret) then
		return true
	end
	return secret == true
end

local POTION_SLOT
for _, slot in ipairs(SLOTS) do
	if slot.kind == "potion" then
		POTION_SLOT = slot
	end
end

local function RefreshPotionCooldown()
	local id = Ready:ConsumableItem(POTION_SLOT)
	if not (id and GetItemCooldown) or CooldownsHidden() then
		return
	end
	local ok, start, duration = pcall(GetItemCooldown, id)
	start, duration = ok and Plain(start), ok and Plain(duration)
	if start == nil or duration == nil then
		return
	end
	potionEnds = (start > 0 and duration > 1.5) and (start + duration) or 0
end

local function ReadWeapon()
	if not GetWeaponEnchantInfo then
		return
	end
	local ok, has, expiresMs = pcall(GetWeaponEnchantInfo)
	if not ok then
		return
	end
	has, expiresMs = Plain(has), Plain(expiresMs)
	if has == nil then
		return -- hidden: keep the last look
	end
	if has then
		weaponEnds = GetTime() + ((expiresMs and expiresMs > 0) and expiresMs / 1000 or WEAPON_DURATION)
	else
		weaponEnds = nil
	end
end

-- Builds each slot's buff name list and the use spells to watch. Runs when settings change or
-- item data arrives, never per tick.
local function Rebuild()
	ApplyRole()
	wipe(spellSlot)
	local wellFed = Ready:Name(WELL_FED)
	for _, slot in ipairs(SLOTS) do
		wipe(slot.names)
		wipe(slot.lesserNames)
		wipe(slot.others)
		ResolveSlot(slot)
		local id = slot.item
		if slot.kind == "food" then
			slot.names[1] = wellFed -- every food gives Well Fed, so a weaker one can't be told apart
		elseif slot.kind == "flask" or slot.kind == "elixir" then
			local chosen = ItemSpell(id)
			if chosen then
				slot.names[1] = chosen
				Ready:TrackBuff({ en = chosen }, slot.duration)
			end
			for _, weaker in ipairs(LESSER[id] or NONE) do
				local name = ItemSpell(weaker)
				if name and name ~= chosen then
					slot.lesserNames[#slot.lesserNames + 1] = name
					Ready:TrackBuff({ en = name }, slot.duration)
				end
			end
			if slot.kind == "flask" then -- flasks don't stack: another one is up, but marked
				for _, other in ipairs(slot.choices) do
					local name = ItemSpell(other)
					if name and name ~= chosen and other ~= id and not (FAMILY_OF[id] and FAMILY_OF[id] == FAMILY_OF[other]) then
						slot.others[#slot.others + 1] = { name }
						Ready:TrackBuff({ en = name }, slot.duration)
					end
				end
			end
		else -- potion, weapon: watch every choice's use spell, and the weaker versions'
			for _, other in ipairs(slot.choices) do
				local name = ItemSpell(other)
				if name then
					spellSlot[name] = slot
				end
			end
			for _, weaker in ipairs(LESSER[id] or NONE) do
				local name = ItemSpell(weaker)
				if name then
					spellSlot[name] = slot
				end
			end
			local chosen = ItemSpell(id)
			if chosen then
				spellSlot[chosen] = slot
			end
		end
	end
end

---------------------------------------------------------------------------
-- Checks
---------------------------------------------------------------------------

local function NagHere()
	local where = Settings().nagWhere
	if where == "always" then
		return true
	end
	local _, kind = IsInInstance()
	kind = Plain(kind)
	if where == "instance" then
		return kind == "party" or kind == "raid"
	end
	return kind == "raid"
end

-- Missing: nag only where the player wants it, and only if there's one in the bags.
local function MissingState(slot, count)
	if not NagHere() then
		return "idle"
	end
	if count == 0 then
		return "none"
	end
	return "missing"
end

local function Evaluate(check)
	local slot = check.slot
	local info = check.info
	local id = Ready:ConsumableItem(slot)
	local count = counts[slot.key] or 0
	-- info.lesser: "buff" when a weaker version is on you, "bags" when the click would use one.
	local weakerInBags = count > 0 and slot.use ~= nil and slot.use ~= id
	info.count = count
	info.mine = true
	info.item = id -- the tooltip names it
	info.lesser = nil
	info.other = nil

	if slot.kind == "potion" then
		local left = potionEnds - GetTime()
		if left > 0 then
			return "cooldown", left, info
		end
		if count == 0 then
			return NagHere() and "none" or "idle", nil, info
		end
		info.lesser = weakerInBags and "bags" or nil
		return "ok", nil, info
	end

	if slot.kind == "weapon" then
		ReadWeapon()
		local left = weaponEnds and (weaponEnds - GetTime())
		if left and left > 0 then
			return left <= Ready.db.warnSeconds and "expiring" or "ok", left, info
		end
		info.lesser = weakerInBags and "bags" or nil
		return MissingState(slot, count), nil, info
	end

	local state, remaining = Ready:BuffState(slot.names)
	if state == "missing" and slot.lesserNames[1] then
		state, remaining = Ready:BuffState(slot.lesserNames)
		if state ~= "missing" then
			info.lesser = "buff"
		end
	end
	if state == "missing" then -- another flask: up, with the mark (drinking yours replaces it)
		for _, other in ipairs(slot.others) do
			state, remaining = Ready:BuffState(other)
			if state ~= "missing" then
				info.lesser, info.other = "other", other[1]
				break
			end
		end
	end
	if state ~= "missing" then
		return state == "covered" and "ok" or state, remaining, info
	end
	if slot.kind == "food" and Ready:InCombat() then
		return "idle", nil, info -- you can't eat in combat
	end
	info.lesser = weakerInBags and "bags" or nil
	return MissingState(slot, count), nil, info
end

-- Tooltip line (orange) when a weaker version is in play.
local function LesserText(check)
	local info, slot = check.info, check.slot
	local best = Ready:ItemName(slot.item) or "the better one"
	if info.lesser == "other" then
		return "Another flask is on you: " .. info.other .. ". Wanted: " .. best .. ". Drinking it replaces the other one."
	elseif info.lesser == "buff" then
		return "A weaker version is on you. Better: " .. best .. "."
	elseif info.lesser == "bags" then
		return "You only have a weaker version: " .. (Ready:ItemName(slot.use) or "?") .. ". Better: " .. best .. "."
	end
end

local function Action(check)
	local id = check.slot.use or Ready:ConsumableItem(check.slot)
	if not id or (counts[check.slot.key] or 0) == 0 then
		return nil -- nothing to use: the icon only shows what you should have
	end
	if check.slot.kind == "weapon" then
		return { type1 = "macro", macrotext1 = "/use item:" .. id .. "\n/use 16" }
	end
	return { type1 = "item", item1 = "item:" .. id }
end

local function Icon(check)
	local id = Ready:ConsumableItem(check.slot)
	return id and GetItemIcon and Plain(GetItemIcon(id)) or QUESTION_MARK
end

local function ItemTitle(check)
	local id = Ready:ConsumableItem(check.slot)
	return check.label .. ": " .. (Ready:ItemName(id) or ("item " .. tostring(id)))
end

local function ClickText(check)
	if (counts[check.slot.key] or 0) == 0 then
		return "You have none: buy or make some, or right-click to pick another item."
	end
	local name = Ready:ItemName(check.slot.use or Ready:ConsumableItem(check.slot)) or "it"
	if check.slot.kind == "weapon" then
		return "Click: put " .. name .. " on your main hand."
	end
	return "Click: use " .. name .. "."
end

local function Known(check)
	return check.slot.default ~= nil and Ready:ConsumableOn(check.slot) and Ready:ConsumableItem(check.slot) ~= nil
end

local OpenMenu -- the right-click menu, below

Ready.setups[#Ready.setups + 1] = function()
	for i, slot in ipairs(SLOTS) do
		if slot.tank or slot.offspec then -- Known hides a slot the active set doesn't have
			Ready:AddCheck({
				key = "consumable_" .. slot.key,
				label = slot.label,
				bar = "consumables",
				order = 100 + i,
				slot = slot,
				info = {},
				Known = Known,
				Evaluate = Evaluate,
				Action = Action,
				Icon = Icon,
				clickText = ClickText,
				Title = ItemTitle,
				LesserText = LesserText,
				OnRightClick = OpenMenu,
				rightClickText = "Right-click: pick another item from your bags.",
			})
		end
	end
end

---------------------------------------------------------------------------
-- Right-click menu: pick another item for a slot from your bags (out of combat)
---------------------------------------------------------------------------

local CONSUMABLE_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Consumable) or 0
-- Consumable subclasses per slot kind. Not every client files its items this way, so the
-- slot's own list and every version in those items' families count too.
local SUBCLASS = { potion = 1, elixir = 2, flask = 3, food = 5, weapon = 6 }
local DRINK = { id = 430, en = "Drink" }
local NumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local ContainerItemID = (C_Container and C_Container.GetContainerItemID) or GetContainerItemID

for _, slot in ipairs(SLOTS) do
	slot.related = {}
	for _, id in ipairs(slot.choices) do
		slot.related[id] = true
		for _, other in ipairs(FAMILY_OF[id] or NONE) do
			slot.related[other] = true
		end
	end
end

local function ItemClass(id)
	if not GetItemInfoInstant then
		return nil
	end
	local _, _, _, _, _, classID, subClassID = GetItemInfoInstant(id)
	return Plain(classID), Plain(subClassID)
end

local function Fits(slot, id)
	if slot.related[id] then
		return true
	end
	local classID, subClassID = ItemClass(id)
	if classID ~= CONSUMABLE_CLASS or subClassID ~= SUBCLASS[slot.kind] then
		return false
	end
	local spell = ItemSpell(id)
	if not spell then
		return false -- nothing to use
	end
	return slot.kind ~= "food" or spell ~= Ready:Name(DRINK) -- a drink gives no Well Fed
end

-- Items in your bags that fit the slot, by name. Only runs when the menu opens.
local function BagItems(slot)
	local list, seen = {}, {}
	if not (NumSlots and ContainerItemID) then
		return list
	end
	for bag = 0, NUM_BAG_SLOTS or 4 do
		for i = 1, Plain(NumSlots(bag)) or 0 do
			local id = Plain(ContainerItemID(bag, i))
			if id and not seen[id] then
				seen[id] = true
				if Fits(slot, id) then
					list[#list + 1] = id
				end
			end
		end
	end
	table.sort(list, function(a, b)
		return (Ready:ItemName(a) or "") < (Ready:ItemName(b) or "")
	end)
	return list
end

-- Saved like the settings tab: only a change from the class default is stored.
local function Choose(slot, id)
	local slots = Ready:ConsumableChoices()
	local entry = slots[slot.key] or {}
	entry.item = id ~= slot.default and id or nil
	slots[slot.key] = next(entry) and entry or nil
	Ready:SettingsChanged()
end

local function ItemIcon(id)
	return GetItemIcon and Plain(GetItemIcon(id)) or QUESTION_MARK
end

OpenMenu = function(check, button)
	local slot = check.slot
	local current = Ready:ConsumableItem(slot)
	local entries = {}
	for _, id in ipairs(BagItems(slot)) do
		entries[#entries + 1] = {
			icon = ItemIcon(id),
			text = Ready:ItemName(id) or ("Item " .. id),
			count = CountOf(id),
			current = id == current,
			pick = function()
				Choose(slot, id)
			end,
		}
	end
	if #entries == 0 then
		entries[1] = { text = "|cff999999Nothing for this slot in your bags.|r" }
	end
	if current ~= slot.default then
		entries[#entries + 1] = {
			icon = ItemIcon(slot.default),
			text = "Back to the default: " .. (Ready:ItemName(slot.default) or ("item " .. slot.default)),
			pick = function()
				Choose(slot, slot.default)
			end,
		}
	end
	entries[#entries + 1] = {
		text = "|cff999999More in /ft config > Consumables|r",
		pick = function()
			FT:OpenConfig()
		end,
	}
	Ready:ShowMenu(button, slot.label .. ": pick an item", entries, Settings().menuUp)
end

-- For /ft ready probe: how the game files each slot's item (to check the bag scan).
function Ready:ProbeConsumables()
	print("  consumables set: " .. role)
	for _, slot in ipairs(SLOTS) do
		local id = slot.item or slot.default
		if id then
			local classID, subClassID = ItemClass(id)
			print(format("  %s item %d: class %s, subclass %s (bag scan wants %s/%s)", slot.label, id,
				tostring(classID), tostring(subClassID), tostring(CONSUMABLE_CLASS), tostring(SUBCLASS[slot.kind])))
		end
	end
end

---------------------------------------------------------------------------
-- Events (registered by Ready:OnEnable through Ready:EnableConsumables)
---------------------------------------------------------------------------

local function RequestItems()
	if not RequestItem then
		return
	end
	for _, slot in ipairs(SLOTS) do
		for _, id in ipairs(slot.choices) do
			pcall(RequestItem, id)
		end
	end
	for id in pairs(LESSER) do -- every item in a family, weaker versions included
		pcall(RequestItem, id)
	end
end

-- Item data trickles in after login: rebuild once things settle.
local reloadQueued = false
local function QueueReload()
	if reloadQueued then
		return
	end
	reloadQueued = true
	C_Timer.After(1, function()
		reloadQueued = false
		Rebuild()
		RefreshCounts()
		Ready:QueueLayout()
	end)
end

function Ready:ConsumableItemLoaded()
	if self.EnchantItemLoaded then
		self:EnchantItemLoaded()
	end
	QueueReload()
end

function Ready:BAG_UPDATE_DELAYED()
	RefreshCounts()
end

function Ready:BAG_UPDATE_COOLDOWN()
	RefreshPotionCooldown()
end

function Ready:UNIT_INVENTORY_CHANGED(_, unit)
	if unit == "player" then
		ReadWeapon()
		if self.EnchantsChanged then
			self:EnchantsChanged() -- enchanting an item you wear may only fire this event
		end
	end
end

-- Called from UNIT_SPELLCAST_SUCCEEDED: our own potion or oil, even while cooldowns are hidden.
function Ready:OnConsumableCast(name)
	local slot = spellSlot[name]
	if not slot then
		return
	end
	if slot.kind == "potion" then
		potionEnds = GetTime() + POTION_COOLDOWN
	elseif slot.kind == "weapon" then
		weaponEnds = GetTime() + WEAPON_DURATION
	end
	RefreshCounts()
end

-- From Ready:Layout (out of combat): a talent swap switches to the other set.
function Ready:CheckConsumableRole()
	if self:SpecRole() ~= role then
		self:RefreshConsumables()
	end
end

function Ready:RefreshConsumables()
	Rebuild()
	RefreshCounts()
	RefreshPotionCooldown()
	ReadWeapon()
end

function Ready:EnableConsumables()
	local register = ns.Threat and ns.Threat.SafeRegister
	if register then
		register(self, "BAG_UPDATE_DELAYED")
		register(self, "BAG_UPDATE_COOLDOWN")
		register(self, "UNIT_INVENTORY_CHANGED")
		register(self, "ITEM_DATA_LOAD_RESULT", "ConsumableItemLoaded")
		register(self, "GET_ITEM_INFO_RECEIVED", "ConsumableItemLoaded")
	end
	RequestItems()
	self:RefreshConsumables()
end

function Ready:ToggleConsumables()
	local settings = Settings()
	settings.shown = not settings.shown
	FT:ApplySettings()
	FT:Print(settings.shown and "Consumables shown." or "Consumables hidden. /ft cons shows them again.")
end

-- Settings > Consumables > Reset to defaults, for one set (the active one when which is nil).
function Ready:ResetConsumables(which)
	wipe(self:ConsumableChoices(which))
	FT:ApplySettings()
end

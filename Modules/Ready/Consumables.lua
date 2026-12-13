-- ForeverTank - Tank checklist: consumables
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Food, flask, two elixirs, a potion and a weapon oil or stone, shown in their own box
-- ("Consumables"). Each slot uses the player's chosen item, or a default for the class when
-- none is chosen, so resetting the settings always brings the defaults back.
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

local ELIXIRS = { 13445, 8951, 250335, 250334, 13454, 13452, 9206, 250351, 250329, 20004 }

-- kind: "food" (any Well Fed counts), "flask" (any flask on the list counts), "elixir" (the
-- chosen one), "potion" (cooldown), "weapon" (main hand oil or stone).
local SLOTS = {
	{
		key = "food",
		label = "Food",
		kind = "food",
		-- Chimaerok Chops, Savory Turtle Stew, Clam Linguine (Stamina); Smoked Desert Dumplings,
		-- Steaming Stag Steak (Strength); Lobster Stew (spell damage)
		choices = { 21023, 250068, 250081, 20452, 250071, 13933 },
		default = 21023,
	},
	{
		key = "flask",
		label = "Flask",
		kind = "flask",
		-- Titans, Supreme Power, Distilled Wisdom, Chromatic Resistance
		choices = { 13510, 13512, 13511, 13513 },
		default = 13510,
		duration = 7200,
	},
	{
		key = "elixir1",
		label = "Elixir",
		kind = "elixir",
		choices = ELIXIRS,
		default = 13445, -- Elixir of Greater Defense (Forever's top armor elixir)
		duration = 3600,
	},
	{
		key = "elixir2",
		label = "Second elixir",
		kind = "elixir",
		choices = ELIXIRS,
		-- Paladin threat comes from spell power; the others take Elixir of Greater Fortitude.
		default = CLASS == "PALADIN" and 13454 or 250335,
		duration = 3600,
	},
	{
		key = "potion",
		label = "Potion",
		kind = "potion",
		-- Major Healing, Greater Stoneshield, Major Mana, Mighty Rage, Free Action,
		-- Greater Fire Protection, Living Action
		choices = { 13446, 13455, 13444, 13442, 5634, 13457, 20008 },
		default = 13446,
	},
	{
		key = "weapon",
		label = "Weapon oil or stone",
		kind = "weapon",
		-- Brilliant Wizard Oil, Wizard Oil, Brilliant Mana Oil, Elemental Sharpening Stone,
		-- Dense Sharpening Stone, Dense Weightstone (weaker ones come from FAMILIES)
		choices = { 20749, 20750, 20748, 18262, 12404, 12643 },
		default = CLASS == "PALADIN" and 20749 or CLASS == "WARRIOR" and 18262 or nil, -- druids: no slot
	},
}
Ready.consumableSlots = SLOTS
for _, slot in ipairs(SLOTS) do
	slot.names = {} -- buff names that count for this slot, filled by Rebuild
	slot.lesserNames = {} -- buffs from weaker versions of the chosen item
end

-- Weaker versions of the same consumable, best first (Forever item IDs). A weaker one counts,
-- with an orange mark, and the icon uses it when the better one isn't in your bags.
local FAMILIES = {
	{ 13445, 8951, 3389 }, -- Elixir of Greater Defense, Elixir of Defense, Elixir of Lesser Defense
	{ 250335, 250334, 3825 }, -- Elixir of Greater Fortitude, Elixir of Fortitude, Elixir of Lesser Fortitude
	{ 13454, 9155 }, -- Greater Arcane Elixir, Arcane Elixir
	{ 250351, 9206, 13453 }, -- Elixir of the Grizzly, Elixir of Greater Strength, Elixir of Brute Force
	{ 13452, 9187 }, -- Elixir of the Mongoose, Elixir of Greater Agility
	{ 21023, 250068, 250081, 16971 }, -- Stamina food: Chimaerok Chops, then the +Stamina stews
	{ 13446, 3928, 1710, 929 }, -- Major, Superior, Greater Healing Potion, Healing Potion
	{ 13444, 13443, 6149 }, -- Major, Superior, Greater Mana Potion
	{ 13455, 4623 }, -- Greater and Lesser Stoneshield Potion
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
	local saved = Settings().slots[slot.key]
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

function Ready:ConsumableOn(slot)
	local saved = Settings().slots[slot.key]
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

local POTION_SLOT = SLOTS[5]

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
	wipe(spellSlot)
	local wellFed = Ready:Name(WELL_FED)
	for _, slot in ipairs(SLOTS) do
		wipe(slot.names)
		wipe(slot.lesserNames)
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
			if slot.kind == "flask" then -- any flask counts as a flask
				for _, other in ipairs(slot.choices) do
					local name = ItemSpell(other)
					if name and name ~= chosen then
						slot.names[#slot.names + 1] = name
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
	if info.lesser == "buff" then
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
		if slot.default then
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

local MENU_WIDTH, ROW_HEIGHT, MENU_TITLE = 230, 18, 20
local menu
local rows = {}

local function CloseMenu()
	if menu then
		menu:Hide()
	end
end

-- Saved like the settings tab: only a change from the class default is stored.
local function Choose(slot, id)
	local slots = Settings().slots
	local entry = slots[slot.key] or {}
	entry.item = id ~= slot.default and id or nil
	slots[slot.key] = next(entry) and entry or nil
	CloseMenu()
	FT:ApplySettings()
	local registry = LibStub("AceConfigRegistry-3.0", true)
	if registry then
		registry:NotifyChange("ForeverTank")
	end
end

local function CreateMenu()
	-- Anchored to the screen, never to an icon: a frame anchored to a secure button becomes
	-- protected and couldn't be hidden in combat.
	menu = CreateFrame("Frame", "ForeverTankItemMenu", UIParent)
	menu:SetFrameStrata("DIALOG")
	menu:SetClampedToScreen(true)
	menu:EnableMouse(true)
	menu:SetWidth(MENU_WIDTH)
	menu:Hide()
	local bg = menu:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.05, 0.05, 0.06, 0.95)
	local edge = menu:CreateTexture(nil, "BORDER")
	edge:SetPoint("TOPLEFT")
	edge:SetPoint("TOPRIGHT")
	edge:SetHeight(MENU_TITLE)
	edge:SetColorTexture(0.12, 0.12, 0.14, 0.95)
	menu.title = menu:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	menu.title:SetPoint("LEFT", edge, "LEFT", 6, 0)
	-- Closes on a click anywhere else, on Escape, and when combat starts.
	menu:SetScript("OnShow", function(self)
		pcall(self.RegisterEvent, self, "GLOBAL_MOUSE_DOWN")
		self:RegisterEvent("PLAYER_REGEN_DISABLED")
	end)
	menu:SetScript("OnHide", function(self)
		self:UnregisterAllEvents()
	end)
	menu:SetScript("OnEvent", function(self, event)
		if event == "GLOBAL_MOUSE_DOWN" and self:IsMouseOver() then
			return
		end
		self:Hide()
	end)
	tinsert(UISpecialFrames, "ForeverTankItemMenu")
end

local function Row(i)
	local row = rows[i]
	if row then
		return row
	end
	row = CreateFrame("Button", nil, menu)
	row:SetHeight(ROW_HEIGHT)
	row:SetPoint("TOPLEFT", 4, -(MENU_TITLE + 2 + (i - 1) * ROW_HEIGHT))
	row:SetPoint("RIGHT", -4, 0)
	local highlight = row:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.12)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
	row.icon:SetPoint("LEFT", 2, 0)
	row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	row.count = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.count:SetPoint("RIGHT", -4, 0)
	row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
	row.text:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(false)
	row:SetScript("OnClick", function(self)
		if self.pick then
			self.pick()
		end
	end)
	rows[i] = row
	return row
end

local function SetRow(i, icon, text, count, pick)
	local row = Row(i)
	row.icon:SetTexture(icon)
	row.icon:SetShown(icon ~= nil)
	row.text:SetText(text)
	row.count:SetText(count or "")
	row.pick = pick
	row:EnableMouse(pick ~= nil)
	row:Show()
end

local lastHint = 0

OpenMenu = function(check, button)
	if InCombatLockdown() then
		if GetTime() - lastHint > 1 then
			lastHint = GetTime()
			FT:Print("Pick another item after combat.")
		end
		return
	end
	if not menu then
		CreateMenu()
	end
	local slot = check.slot
	local current = Ready:ConsumableItem(slot)
	menu.title:SetText(slot.label .. ": pick an item")
	local n = 0
	for _, id in ipairs(BagItems(slot)) do
		n = n + 1
		local name = Ready:ItemName(id) or ("Item " .. id)
		if id == current then
			name = "|cffffd100" .. name .. " (in use)|r"
		end
		SetRow(n, GetItemIcon and Plain(GetItemIcon(id)) or QUESTION_MARK, name, CountOf(id), function()
			Choose(slot, id)
		end)
	end
	if n == 0 then
		n = 1
		SetRow(n, nil, "|cff999999Nothing for this slot in your bags.|r")
	end
	if current ~= slot.default then
		n = n + 1
		SetRow(n, GetItemIcon and Plain(GetItemIcon(slot.default)) or QUESTION_MARK,
			"Back to the default: " .. (Ready:ItemName(slot.default) or ("item " .. slot.default)), nil, function()
				Choose(slot, slot.default)
			end)
	end
	n = n + 1
	SetRow(n, nil, "|cff999999More in /ft config > Consumables|r", nil, function()
		CloseMenu()
		FT:OpenConfig()
	end)
	for i = n + 1, #rows do
		rows[i]:Hide()
	end
	menu:SetHeight(MENU_TITLE + 6 + n * ROW_HEIGHT)
	local scale = button:GetEffectiveScale() / UIParent:GetEffectiveScale()
	menu:ClearAllPoints()
	if FT.db.profile.ready.consumables.menuUp then
		menu:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", button:GetLeft() * scale, (button:GetTop() + 2) * scale)
	else
		menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", button:GetLeft() * scale, (button:GetBottom() - 2) * scale)
	end
	menu:Show()
end

-- For /ft ready probe: how the game files each slot's item (to check the bag scan).
function Ready:ProbeConsumables()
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

-- Settings > Consumables > Reset to defaults.
function Ready:ResetConsumables()
	wipe(Settings().slots)
	FT:ApplySettings()
end

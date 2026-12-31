-- ForeverTank - Tank checklist (icon boxes)
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Two boxes share this code: the checklist and the consumables. One icon per check. Each icon
-- is a secure button that casts or uses the check's fix, so it works in combat. What it casts
-- is set out of combat only (the game blocks changes during combat); the look of an icon
-- (border, timer, bounce) can change any time because it only touches textures and text.

local _, ns = ...
local FT = ns.FT
local Ready = ns.Ready

local CreateFrame, InCombatLockdown, GetTime = CreateFrame, InCombatLockdown, GetTime
local format, floor, ipairs, pairs, type = string.format, math.floor, ipairs, pairs, type

local Style = FT.Style
local GAP, INSET, MIN_WIDTH = 4, 4, 90
local DIM_ALPHA = 0.45
local SOUND_COOLDOWN = 2

local BORDER = {
	covered = { 0.25, 0.5, 1 },
	expiring = { 1, 0.8, 0.1 },
	missing = { 0.9, 0.15, 0.15 },
	bad = { 0.9, 0.15, 0.15 },
	none = { 0.9, 0.15, 0.15 },
	unenchanted = { 0.9, 0.15, 0.15 },
}
local STATE_TEXT = {
	ok = "|cff33dd33Up|r",
	covered = "|cff5599ffUp, from %s|r",
	expiring = "|cffffcc22Running out|r",
	missing = "|cffff4444Missing|r",
	bad = "|cffff4444On you: remove it|r",
	idle = "|cff999999Not needed right now|r",
	none = "|cffff4444Missing, and none in your bags|r",
	cooldown = "|cff999999On cooldown|r",
}
-- A weaker version of the consumable is on you or in use: orange corner mark (and border when
-- nothing else needs a colour).
local LESSER_COLOR = { 1, 0.5, 0 }
-- States that need nothing from the player (faded when "Fade icons that need nothing" is on).
local FINE = { ok = true, covered = true, idle = true, cooldown = true }
local GREY = { missing = true, idle = true, none = true, cooldown = true }

-- The boxes. Each keeps its own frame, buttons and the checks it shows.
local BARS = {
	{
		name = "checklist",
		frame = "ForeverTankReadyFrame",
		button = "ForeverTankReady",
		title = "Checklist",
		max = 8,
		binding = "Tank checklist icon %d",
	},
	{
		name = "consumables",
		frame = "ForeverTankConsumablesFrame",
		button = "ForeverTankConsumable",
		title = "Consumables",
		max = 8, -- seven consumables and the enchant icon (which has nothing to click)
		binding = "Consumables icon %d",
	},
}
local CHECKLIST, CONSUMABLES = BARS[1], BARS[2]

_G.BINDING_HEADER_FOREVERTANK = "ForeverTank"
for _, bar in ipairs(BARS) do
	bar.buttons, bar.shown, bar.boundSig = {}, {}, {}
	for i = 1, bar.max do
		_G["BINDING_NAME_CLICK " .. bar.button .. i .. ":LeftButton"] = format(bar.binding, i)
	end
end

local layoutPending = false
local wasBad = {} -- check key -> was missing or bad at the last update (for the sound)
local wasAlert = {} -- check key -> was missing, bad or running out (for the glow and flash)
local lastSound = 0

-- ready.alerts: how loudly an icon asks for something. Subtle bounces; noisy adds a sound
-- (missing or to remove, in combat) and a glow; extreme adds a flash in the middle of the screen.
local ALERT_LEVEL = { off = 0, subtle = 1, noisy = 2, extreme = 3 }
local QUESTION_MARK = 134400

local ATTRIBUTES = { "type1", "spell1", "unit1", "macrotext1", "item1", "type2", "macrotext2" }

local function db()
	return Ready.db
end

-- Per box: shown, locked, position.
local function Settings(bar)
	return bar == CONSUMABLES and db().consumables or db()
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function FormatTime(seconds)
	if not seconds then
		return ""
	end
	if seconds >= 3600 then
		return format("%dh", floor(seconds / 3600))
	elseif seconds >= 60 then
		return format("%dm", floor(seconds / 60))
	end
	return format("%d", floor(seconds))
end

local function ShowTooltip(button)
	local check = button.bar.shown[button.index]
	if not check then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_TOP")
	GameTooltip:AddLine(check.Title and check:Title() or check.label)
	local state, info = button.state, button.info
	local text = (check.stateText and check.stateText[state]) or STATE_TEXT[state] or ""
	if state == "covered" then
		text = format(text, info and info.caster or "someone else")
	end
	GameTooltip:AddLine(text)
	if check.Notes then
		for _, line in ipairs(check:Notes()) do
			GameTooltip:AddLine(line, 1, 1, 1, true)
		end
	end
	if info and info.count then
		GameTooltip:AddLine(format("In your bags: %d", info.count), 0.8, 0.8, 0.8)
	end
	if info and info.lesser and check.LesserText then
		GameTooltip:AddLine(check:LesserText(), LESSER_COLOR[1], LESSER_COLOR[2], LESSER_COLOR[3], true)
	end
	if state == "bad" and info and info.caster then
		GameTooltip:AddLine("Cast by " .. info.caster, 0.8, 0.8, 0.8)
	end
	if info and info.suggest and info.suggest ~= button.boundSpell then
		GameTooltip:AddLine("Better now: " .. info.suggest .. (InCombatLockdown() and " (the icon switches after combat)" or ""), 1, 0.82, 0, true)
	end
	local click = check.clickText
	if type(click) == "function" then
		click = click(check)
	end
	if click then
		GameTooltip:AddLine(click, 0.6, 0.8, 1)
	elseif button.boundSpell then
		GameTooltip:AddLine("Click: cast " .. button.boundSpell .. ".", 0.6, 0.8, 1)
	end
	if check.rightClickText then
		GameTooltip:AddLine(check.rightClickText, 0.6, 0.8, 1)
	end
	GameTooltip:Show()
end

local function CreateIcon(bar, i)
	local b = CreateFrame("Button", bar.button .. i, bar.panel, "SecureActionButtonTemplate")
	b.bar, b.index = bar, i
	b:RegisterForClicks("AnyUp", "AnyDown")
	b:SetAttribute("useOnKeyDown", false)

	b.bg = b:CreateTexture(nil, "BACKGROUND")
	b.bg:SetAllPoints()
	b.bg:SetColorTexture(0, 0, 0, 0.6)

	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetPoint("TOPLEFT", 2, -2)
	b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
	b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

	b.border = {}
	for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local edge = b:CreateTexture(nil, "OVERLAY")
		edge:SetPoint(side)
		if side == "TOP" or side == "BOTTOM" then
			edge:SetPoint("LEFT")
			edge:SetPoint("RIGHT")
			edge:SetHeight(2)
		else
			edge:SetPoint("TOP")
			edge:SetPoint("BOTTOM")
			edge:SetWidth(2)
		end
		edge:Hide()
		b.border[side] = edge
	end

	b.timer = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	b.timer:SetPoint("BOTTOM", 0, 3)
	b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
	b.count:SetPoint("TOPRIGHT", -3, -3)
	b.lesser = b:CreateTexture(nil, "OVERLAY")
	b.lesser:SetSize(8, 8)
	b.lesser:SetPoint("TOPLEFT", 2, -2)
	b.lesser:SetColorTexture(LESSER_COLOR[1], LESSER_COLOR[2], LESSER_COLOR[3], 1)
	b.lesser:Hide()

	local highlight = b:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.15)

	-- A quick glow when something drops off in combat (noisy and extreme alerts).
	b.glow = b:CreateTexture(nil, "OVERLAY", nil, 7)
	b.glow:SetAllPoints()
	b.glow:SetColorTexture(1, 0.85, 0.3, 1)
	b.glow:SetAlpha(0)
	b.glowAnim = b.glow:CreateAnimationGroup()
	local up = b.glowAnim:CreateAnimation("Alpha")
	up:SetFromAlpha(0)
	up:SetToAlpha(0.7)
	up:SetDuration(0.15)
	up:SetOrder(1)
	local down = b.glowAnim:CreateAnimation("Alpha")
	down:SetFromAlpha(0.7)
	down:SetToAlpha(0)
	down:SetDuration(0.5)
	down:SetOrder(2)

	-- The icon hops up and down while something needs doing.
	b.bounce = b.icon:CreateAnimationGroup()
	b.bounce:SetLooping("BOUNCE")
	local hop = b.bounce:CreateAnimation("Translation")
	hop:SetOffset(0, 4)
	hop:SetDuration(0.35)
	hop:SetSmoothing("IN_OUT")

	b:SetScript("OnEnter", ShowTooltip)
	b:SetScript("OnLeave", GameTooltip_Hide)
	-- Runs after the secure click: lets the engine know what was just cast or removed. A
	-- right-click opens the check's menu, or runs its own secure action (type2: Righteous Fury).
	b:SetScript("PostClick", function(self, mouse, down)
		local check = self.bar.shown[self.index]
		if mouse == "RightButton" then
			if not down and check and check.OnRightClick then
				GameTooltip:Hide()
				if InCombatLockdown() then
					Ready:MenuHint()
				else
					check:OnRightClick(self)
				end
			elseif not down and check and check.OnRemove then
				check:OnRemove()
				Ready:Update() -- show it now instead of at the next tick
				if GameTooltip:IsOwned(self) then
					ShowTooltip(self)
				end
			end
			return
		end
		if self.selfCast then
			Ready:NoteSelfCast(self.selfCast)
		end
		if check and check.OnClick then
			check:OnClick()
		end
	end)
	b:Hide()
	return b
end

local function CreatePanel(bar)
	local panel = CreateFrame("Frame", bar.frame, UIParent)
	bar.panel = panel
	panel:SetMovable(true)
	panel:SetClampedToScreen(true)
	panel:SetFrameStrata("MEDIUM")
	panel:Hide()
	bar.chrome = Style:SkinWindow(panel, {
		title = bar.title,
		canMove = function()
			return not InCombatLockdown() and not Settings(bar).locked
		end,
		onMoved = function()
			-- Saved against the screen, so it holds even if the box was placed under another one.
			Settings(bar).position = { "TOPLEFT", "BOTTOMLEFT", panel:GetLeft(), panel:GetTop() }
		end,
		onLock = function()
			local settings = Settings(bar)
			settings.locked = not settings.locked
			Style:SetLocked(bar.chrome, settings.locked)
			LibStub("AceConfigRegistry-3.0"):NotifyChange("ForeverTank")
		end,
	})
	for i = 1, bar.max do
		bar.buttons[i] = CreateIcon(bar, i)
	end
end

---------------------------------------------------------------------------
-- Binding icons to spells and items (out of combat only)
---------------------------------------------------------------------------

local function BindIcon(bar, i)
	local button, check = bar.buttons[i], bar.shown[i]
	if check and check.Icon then
		button.boundIcon = check:Icon()
		button.shownIcon = button.boundIcon
		button.icon:SetTexture(button.boundIcon)
	end
	local attrs = check and check.Action and check:Action() or nil
	local sig = ""
	if attrs then
		for _, key in ipairs(ATTRIBUTES) do
			sig = sig .. key .. "=" .. tostring(attrs[key]) .. ";"
		end
	end
	if bar.boundSig[i] == sig then
		return
	end
	for _, key in ipairs(ATTRIBUTES) do
		button:SetAttribute(key, attrs and attrs[key] or nil)
	end
	bar.boundSig[i] = sig
	button.boundSpell = attrs and attrs.spell1 or nil
	button.selfCast = attrs and attrs.unit1 == "player" and attrs.spell1 or nil
end

function Ready:QueueLayout()
	if InCombatLockdown() then
		layoutPending = true
	else
		self:Layout()
	end
end

local function PlacePanel(bar)
	local panel, p = bar.panel, Settings(bar).position
	panel:ClearAllPoints()
	if p then
		panel:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	elseif bar == CONSUMABLES then
		panel:SetPoint("TOPLEFT", CHECKLIST.panel, "BOTTOMLEFT", 0, -4) -- first time: under the checklist
	else
		panel:SetPoint("CENTER", UIParent, "CENTER", 0, -120)
	end
end

local function LayoutBar(self, bar)
	if not bar.panel then
		CreatePanel(bar)
	end
	local list = self:ActiveChecks(bar.name)
	local size = db().iconSize
	local count = math.min(#list, bar.max)
	for i = 1, bar.max do
		local button = bar.buttons[i]
		bar.shown[i] = i <= count and list[i] or nil
		if bar.shown[i] then
			button:SetSize(size, size)
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", INSET + (i - 1) * (size + GAP), -(Style.TITLE_H + INSET))
			BindIcon(bar, i)
			button:Show()
		else
			button:Hide()
			button.bounce:Stop()
			BindIcon(bar, i) -- clears its attributes
		end
	end
	local width = math.max(INSET * 2 + count * size + math.max(count - 1, 0) * GAP, MIN_WIDTH)
	bar.panel:SetSize(width, Style.TITLE_H + INSET * 2 + size + Style.FOOTER_H)
	PlacePanel(bar)
	Style:SetLocked(bar.chrome, Settings(bar).locked)
end

function Ready:Layout()
	if InCombatLockdown() then
		layoutPending = true
		return
	end
	layoutPending = false
	if self.CheckConsumableRole then
		self:CheckConsumableRole() -- a talent swap may switch the consumables to the other set
	end
	for _, bar in ipairs(BARS) do -- the checklist first: the consumables box may sit under it
		LayoutBar(self, bar)
	end
	self:ApplyVisibility()
	self:Update()
end

---------------------------------------------------------------------------
-- Visibility (out of combat only: the boxes hold secure buttons)
---------------------------------------------------------------------------

local function WantShown(bar)
	local settings = db()
	if not Settings(bar).shown or not bar.shown[1] then
		return false
	end
	if not Ready:TalentsAllow() then
		-- In an off-spec the checklist hides, but the consumables box can stay with its own items.
		if bar ~= CONSUMABLES or Ready:SpecRole() ~= "offspec" or not Settings(bar).offspec then
			return false
		end
	end
	if settings.showWhen == "inGroup" then
		return IsInGroup()
	elseif settings.showWhen == "tankRole" then
		return ns.Threat and ns.Threat.IsTank and ns.Threat.IsTank("player") or false
	end
	return true
end

function Ready:ApplyVisibility()
	if InCombatLockdown() then
		layoutPending = true
		return
	end
	for _, bar in ipairs(BARS) do
		if bar.panel then
			bar.panel:SetShown(WantShown(bar))
		end
	end
end

-- True if either box is on screen (the ticker only runs then).
function Ready:IsPanelShown()
	for _, bar in ipairs(BARS) do
		if bar.panel and bar.panel:IsShown() then
			return true
		end
	end
	return false
end

local function HideAll()
	for _, bar in ipairs(BARS) do
		if bar.panel then
			bar.panel:Hide()
		end
	end
end

local hideFrame = CreateFrame("Frame")
hideFrame:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	if not Ready:IsEnabled() then
		HideAll()
	end
end)

function Ready:HidePanel()
	if InCombatLockdown() then
		hideFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
	else
		HideAll()
	end
end

---------------------------------------------------------------------------
-- Right-click menus (out of combat: picking changes what an icon casts)
---------------------------------------------------------------------------

local MENU_WIDTH, ROW_HEIGHT, MENU_TITLE = 230, 18, 20
local menu
local menuRows = {}
local lastHint = 0

function Ready:MenuHint()
	if GetTime() - lastHint > 1 then
		lastHint = GetTime()
		FT:Print("Change it after combat.")
	end
end

function Ready:CloseMenu()
	if menu then
		menu:Hide()
	end
end

-- After a pick: apply it and refresh an open settings window.
function Ready:SettingsChanged()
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
	local bar = menu:CreateTexture(nil, "BORDER")
	bar:SetPoint("TOPLEFT")
	bar:SetPoint("TOPRIGHT")
	bar:SetHeight(MENU_TITLE)
	bar:SetColorTexture(0.12, 0.12, 0.14, 0.95)
	menu.title = menu:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	menu.title:SetPoint("LEFT", bar, "LEFT", 6, 0)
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

local function MenuRow(i)
	local row = menuRows[i]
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
		local pick = self.pick
		menu:Hide()
		if pick then
			pick()
		end
	end)
	menuRows[i] = row
	return row
end

-- entries: list of { icon, text, count, current, pick }; a row without pick is a note.
-- up: open above the icon instead of below.
function Ready:ShowMenu(button, title, entries, up)
	if InCombatLockdown() then
		return self:MenuHint()
	end
	if not menu then
		CreateMenu()
	end
	menu.title:SetText(title)
	for i, entry in ipairs(entries) do
		local row = MenuRow(i)
		row.icon:SetTexture(entry.icon)
		row.icon:SetShown(entry.icon ~= nil)
		row.text:SetText(entry.current and ("|cffffd100" .. entry.text .. " (current)|r") or entry.text)
		row.count:SetText(entry.count or "")
		row.pick = entry.pick
		row:EnableMouse(entry.pick ~= nil)
		row:Show()
	end
	for i = #entries + 1, #menuRows do
		menuRows[i]:Hide()
	end
	menu:SetHeight(MENU_TITLE + 6 + #entries * ROW_HEIGHT)
	local scale = button:GetEffectiveScale() / UIParent:GetEffectiveScale()
	menu:ClearAllPoints()
	if up then
		menu:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", button:GetLeft() * scale, (button:GetTop() + 2) * scale)
	else
		menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", button:GetLeft() * scale, (button:GetBottom() - 2) * scale)
	end
	menu:Show()
end

---------------------------------------------------------------------------
-- Extreme alerts: a big icon in the middle of the screen that fades out
---------------------------------------------------------------------------

local ALERT_TEXT = { missing = "missing", bad = "remove it", expiring = "running out" }
local FLASH_SIZE, TEST_SECONDS = 64, 6
local flash

local function CreateFlash()
	-- A plain frame on the screen: it never catches the mouse except while being placed.
	flash = CreateFrame("Frame", "ForeverTankAlertFlash", UIParent)
	flash:SetSize(FLASH_SIZE, FLASH_SIZE)
	flash:SetFrameStrata("HIGH")
	flash:SetMovable(true)
	flash:SetClampedToScreen(true)
	flash:EnableMouse(false)
	flash:RegisterForDrag("LeftButton")
	flash:Hide()
	flash.icon = flash:CreateTexture(nil, "ARTWORK")
	flash.icon:SetAllPoints()
	flash.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	flash.text = flash:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	flash.text:SetPoint("TOP", flash, "BOTTOM", 0, -4)
	flash.fade = flash:CreateAnimationGroup()
	local fade = flash.fade:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0)
	fade:SetStartDelay(0.5)
	fade:SetDuration(1.2)
	flash.fade:SetScript("OnFinished", function()
		flash:Hide()
	end)
	flash:SetScript("OnDragStart", flash.StartMoving)
	flash:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local x, y = self:GetCenter()
		db().flashPosition = { x, y }
	end)
end

local function PlaceFlash()
	local p = db().flashPosition
	flash:ClearAllPoints()
	if p then
		flash:SetPoint("CENTER", UIParent, "BOTTOMLEFT", p[1], p[2])
	else
		flash:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
	end
end

function Ready:FlashAlert(texture, text)
	if not flash then
		CreateFlash()
	end
	if flash.testing then
		return
	end
	PlaceFlash()
	flash.icon:SetTexture(texture or QUESTION_MARK)
	flash.text:SetText(text)
	flash.fade:Stop()
	flash:SetAlpha(1)
	flash:Show()
	flash.fade:Play()
end

-- Settings button: shows the flash for a few seconds so it can be dragged into place.
function Ready:TestFlash()
	if not flash then
		CreateFlash()
	end
	PlaceFlash()
	flash.testing = true
	flash.fade:Stop()
	flash:SetAlpha(1)
	flash.icon:SetTexture(QUESTION_MARK)
	flash.text:SetText("Drag to move")
	flash:EnableMouse(true)
	flash:Show()
	C_Timer.After(TEST_SECONDS, function()
		flash.testing = false
		flash:EnableMouse(false)
		flash.fade:Play()
	end)
end

---------------------------------------------------------------------------
-- Painting
---------------------------------------------------------------------------

local function SetBorder(button, color)
	for _, edge in pairs(button.border) do
		if color then
			edge:SetColorTexture(color[1], color[2], color[3], 1)
			edge:Show()
		else
			edge:Hide()
		end
	end
end

local function UpdateBar(self, bar, settings, locked, inCombat, level)
	if not (bar.panel and bar.panel:IsShown()) then
		return
	end
	for i = 1, bar.max do
		local check = bar.shown[i]
		if not check then
			break
		end
		local button = bar.buttons[i]
		if check.dynamic and not locked then
			BindIcon(bar, i) -- what to cast can change on its own (e.g. the aura to suggest)
		end
		local state, remaining, info = check:Evaluate()
		button.state, button.info = state, info

		-- The texture isn't protected, so it can follow what's active even in combat.
		local texture = info and info.icon or button.boundIcon
		if texture ~= button.shownIcon then
			button.shownIcon = texture
			button.icon:SetTexture(texture)
		end

		button.icon:SetDesaturated(GREY[state] or false)
		local lesser = info and info.lesser and true or false
		button.icon:SetAlpha((FINE[state] and settings.dimOk and not lesser) and DIM_ALPHA or 1)
		SetBorder(button, BORDER[state] or (lesser and LESSER_COLOR) or nil)
		button.lesser:SetShown(lesser)
		button.timer:SetText(FormatTime(remaining))
		button.count:SetText(info and info.count or "")

		-- Bounce when something needs doing: missing, to remove, or someone else's buff running out.
		local nag = state == "missing" or state == "bad" or (state == "expiring" and info and not info.mine)
		if nag and level >= 1 then
			if not button.bounce:IsPlaying() then
				button.bounce:Play()
			end
		elseif button.bounce:IsPlaying() then
			button.bounce:Stop()
		end

		-- Noisy and extreme: once when it happens, in combat only, never on every update.
		local bad = state == "missing" or state == "bad"
		if bad and not wasBad[check.key] and inCombat and level >= 2 then
			local now = GetTime()
			if now - lastSound > SOUND_COOLDOWN and SOUNDKIT then
				lastSound = now
				PlaySound(SOUNDKIT.RAID_WARNING, "Master")
			end
		end
		wasBad[check.key] = bad
		local alert = bad or state == "expiring"
		if alert and not wasAlert[check.key] and inCombat and level >= 2 then
			button.glowAnim:Stop()
			button.glowAnim:Play()
			if level >= 3 then
				local title = check.Title and check:Title() or check.label
				self:FlashAlert(button.icon:GetTexture(), title .. ": " .. (ALERT_TEXT[state] or ""))
			end
		end
		wasAlert[check.key] = alert
	end
end

function Ready:Update()
	if not CHECKLIST.panel then
		return
	end
	local locked = InCombatLockdown()
	if layoutPending and not locked then
		return self:Layout()
	end
	local settings = db()
	local inCombat = self:InCombat()
	local level = ALERT_LEVEL[settings.alerts] or 1
	for _, bar in ipairs(BARS) do
		UpdateBar(self, bar, settings, locked, inCombat, level)
	end
end

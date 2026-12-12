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
		max = 6,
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
local lastSound = 0

local ATTRIBUTES = { "type1", "spell1", "unit1", "macrotext1", "item1" }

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
	local text = STATE_TEXT[state] or ""
	if state == "covered" then
		text = format(text, info and info.caster or "someone else")
	end
	GameTooltip:AddLine(text)
	if info and info.count then
		GameTooltip:AddLine(format("In your bags: %d", info.count), 0.8, 0.8, 0.8)
	end
	if info and info.lesser and check.LesserText then
		GameTooltip:AddLine(check:LesserText(), LESSER_COLOR[1], LESSER_COLOR[2], LESSER_COLOR[3], true)
	end
	if state == "bad" and info and info.caster then
		GameTooltip:AddLine("Cast by " .. info.caster, 0.8, 0.8, 0.8)
	end
	if info and info.covered then
		GameTooltip:AddLine("Already in the group: " .. table.concat(info.covered, ", "), 0.8, 0.8, 0.8, true)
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
	-- right-click casts nothing (only type1 is set); a check may use it for its own menu.
	b:SetScript("PostClick", function(self, mouse, down)
		local check = self.bar.shown[self.index]
		if mouse == "RightButton" then
			if not down and check and check.OnRightClick then
				GameTooltip:Hide()
				check:OnRightClick(self)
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
		button.icon:SetTexture(check:Icon())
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

local function UpdateBar(self, bar, settings, locked, inCombat)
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

		button.icon:SetDesaturated(GREY[state] or false)
		local lesser = info and info.lesser and true or false
		button.icon:SetAlpha((FINE[state] and settings.dimOk and not lesser) and DIM_ALPHA or 1)
		SetBorder(button, BORDER[state] or (lesser and LESSER_COLOR) or nil)
		button.lesser:SetShown(lesser)
		button.timer:SetText(FormatTime(remaining))
		button.count:SetText(info and info.count or "")

		-- Bounce when something needs doing: missing, to remove, or someone else's buff running out.
		local nag = state == "missing" or state == "bad" or (state == "expiring" and info and not info.mine)
		if nag and settings.bounce then
			if not button.bounce:IsPlaying() then
				button.bounce:Play()
			end
		elseif button.bounce:IsPlaying() then
			button.bounce:Stop()
		end

		local bad = state == "missing" or state == "bad"
		if bad and not wasBad[check.key] and inCombat and settings.sound then
			local now = GetTime()
			if now - lastSound > SOUND_COOLDOWN and SOUNDKIT then
				lastSound = now
				PlaySound(SOUNDKIT.RAID_WARNING, "Master")
			end
		end
		wasBad[check.key] = bad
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
	for _, bar in ipairs(BARS) do
		UpdateBar(self, bar, settings, locked, inCombat)
	end
end

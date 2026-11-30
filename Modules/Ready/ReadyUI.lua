-- ForeverTank - Tank checklist (icon panel)
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- One icon per check. Each icon is a secure button that casts the check's fix, so it works in
-- combat. Its spell is set out of combat only (the game blocks changes during combat); the
-- look of an icon (border, timer, bounce) can change any time because it only touches textures
-- and text.

local _, ns = ...
local FT = ns.FT
local Ready = ns.Ready

local CreateFrame, InCombatLockdown, GetTime = CreateFrame, InCombatLockdown, GetTime
local format, floor, ipairs, pairs = string.format, math.floor, ipairs, pairs

local Style = FT.Style
local MAX_ICONS = 8
local GAP, INSET, MIN_WIDTH = 4, 4, 90
local DIM_ALPHA = 0.45
local SOUND_COOLDOWN = 2

local BORDER = {
	covered = { 0.25, 0.5, 1 },
	expiring = { 1, 0.8, 0.1 },
	missing = { 0.9, 0.15, 0.15 },
	bad = { 0.9, 0.15, 0.15 },
}
local STATE_TEXT = {
	ok = "|cff33dd33Up|r",
	covered = "|cff5599ffUp, from %s|r",
	expiring = "|cffffcc22Running out|r",
	missing = "|cffff4444Missing|r",
	bad = "|cffff4444On you: remove it|r",
	idle = "|cff999999Not needed right now|r",
}

_G.BINDING_HEADER_FOREVERTANK = "ForeverTank"
for i = 1, MAX_ICONS do
	_G["BINDING_NAME_CLICK ForeverTankReady" .. i .. ":LeftButton"] = "Tank checklist icon " .. i
end

local panel, chrome
local buttons = {}
local shown = {} -- icon index -> check
local boundSig = {} -- icon index -> the attributes set on its button
local layoutPending = false
local wasBad = {} -- check key -> was missing or bad at the last update (for the sound)
local lastSound = 0

local ATTRIBUTES = { "type1", "spell1", "unit1", "macrotext1" }

local function db()
	return Ready.db
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function SavePosition()
	local point, _, relativePoint, x, y = panel:GetPoint()
	db().position = { point, relativePoint, x, y }
end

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
	local check = shown[button.index]
	if not check then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_TOP")
	GameTooltip:AddLine(check.label)
	local state, info = button.state, button.info
	local text = STATE_TEXT[state] or ""
	if state == "covered" then
		text = format(text, info and info.caster or "someone else")
	end
	GameTooltip:AddLine(text)
	if state == "bad" and info and info.caster then
		GameTooltip:AddLine("Cast by " .. info.caster, 0.8, 0.8, 0.8)
	end
	if info and info.covered then
		GameTooltip:AddLine("Already in the group: " .. table.concat(info.covered, ", "), 0.8, 0.8, 0.8, true)
	end
	if info and info.suggest and info.suggest ~= button.boundSpell then
		GameTooltip:AddLine("Better now: " .. info.suggest .. (InCombatLockdown() and " (the icon switches after combat)" or ""), 1, 0.82, 0, true)
	end
	if check.clickText then
		GameTooltip:AddLine(check.clickText, 0.6, 0.8, 1)
	elseif button.boundSpell then
		GameTooltip:AddLine("Click: cast " .. button.boundSpell .. ".", 0.6, 0.8, 1)
	end
	GameTooltip:Show()
end

local function CreateIcon(i)
	local b = CreateFrame("Button", "ForeverTankReady" .. i, panel, "SecureActionButtonTemplate")
	b.index = i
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
	-- Runs after the secure click: lets the engine know what was just cast or removed.
	b:SetScript("PostClick", function(self)
		local check = shown[self.index]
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

local function CreatePanel()
	panel = CreateFrame("Frame", "ForeverTankReadyFrame", UIParent)
	panel:SetMovable(true)
	panel:SetClampedToScreen(true)
	panel:SetFrameStrata("MEDIUM")
	panel:Hide()
	chrome = Style:SkinWindow(panel, {
		title = "Checklist",
		canMove = function()
			return not InCombatLockdown() and not db().locked
		end,
		onMoved = SavePosition,
		onLock = function()
			db().locked = not db().locked
			Style:SetLocked(chrome, db().locked)
			LibStub("AceConfigRegistry-3.0"):NotifyChange("ForeverTank")
		end,
	})
	for i = 1, MAX_ICONS do
		buttons[i] = CreateIcon(i)
	end
end

---------------------------------------------------------------------------
-- Binding icons to spells (out of combat only)
---------------------------------------------------------------------------

function Ready:BindIcon(i)
	local button, check = buttons[i], shown[i]
	local attrs = check and check.Action and check:Action() or nil
	local sig = ""
	if attrs then
		for _, key in ipairs(ATTRIBUTES) do
			sig = sig .. key .. "=" .. tostring(attrs[key]) .. ";"
		end
	end
	if boundSig[i] == sig then
		return
	end
	for _, key in ipairs(ATTRIBUTES) do
		button:SetAttribute(key, attrs and attrs[key] or nil)
	end
	boundSig[i] = sig
	button.boundSpell = attrs and attrs.spell1 or nil
	button.selfCast = attrs and attrs.unit1 == "player" and attrs.spell1 or nil
	if check and check.Icon then
		button.icon:SetTexture(check:Icon())
	end
end

function Ready:QueueLayout()
	if InCombatLockdown() then
		layoutPending = true
	else
		self:Layout()
	end
end

function Ready:Layout()
	if InCombatLockdown() then
		layoutPending = true
		return
	end
	layoutPending = false
	if not panel then
		CreatePanel()
	end
	local settings = db()
	local list = self:ActiveChecks()
	local size = settings.iconSize
	local count = math.min(#list, MAX_ICONS)
	for i = 1, MAX_ICONS do
		local button = buttons[i]
		shown[i] = i <= count and list[i] or nil
		if shown[i] then
			button:SetSize(size, size)
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", INSET + (i - 1) * (size + GAP), -(Style.TITLE_H + INSET))
			self:BindIcon(i)
			button:Show()
		else
			button:Hide()
			button.bounce:Stop()
			self:BindIcon(i) -- clears its attributes
		end
	end

	local width = math.max(INSET * 2 + count * size + math.max(count - 1, 0) * GAP, MIN_WIDTH)
	panel:SetSize(width, Style.TITLE_H + INSET * 2 + size + Style.FOOTER_H)
	panel:ClearAllPoints()
	local p = settings.position
	if p then
		panel:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	else
		panel:SetPoint("CENTER", UIParent, "CENTER", 0, -120)
	end
	Style:SetLocked(chrome, settings.locked)
	self:ApplyVisibility()
	self:Update()
end

---------------------------------------------------------------------------
-- Visibility (out of combat only: the panel holds secure buttons)
---------------------------------------------------------------------------

local function WantShown()
	local settings = db()
	if not settings.shown or not shown[1] then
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
	if not panel then
		return
	end
	if InCombatLockdown() then
		layoutPending = true
		return
	end
	panel:SetShown(WantShown())
end

function Ready:IsPanelShown()
	return panel ~= nil and panel:IsShown()
end

local hideFrame = CreateFrame("Frame")
hideFrame:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	if panel and not Ready:IsEnabled() then
		panel:Hide()
	end
end)

function Ready:HidePanel()
	if not panel then
		return
	end
	if InCombatLockdown() then
		hideFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
	else
		panel:Hide()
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

function Ready:Update()
	if not panel then
		return
	end
	local locked = InCombatLockdown()
	if layoutPending and not locked then
		return self:Layout()
	end
	if not panel:IsShown() then
		return
	end
	local settings = db()
	local inCombat = self:InCombat()
	for i = 1, MAX_ICONS do
		local check = shown[i]
		if not check then
			break
		end
		local button = buttons[i]
		if check.dynamic and not locked then
			self:BindIcon(i) -- what to cast can change on its own (e.g. the aura to suggest)
		end
		local state, remaining, info = check:Evaluate()
		button.state, button.info = state, info

		local fine = state == "ok" or state == "covered" or state == "idle"
		button.icon:SetDesaturated(state == "missing" or state == "idle")
		button.icon:SetAlpha((fine and settings.dimOk) and DIM_ALPHA or 1)
		SetBorder(button, BORDER[state])
		button.timer:SetText(FormatTime(remaining))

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

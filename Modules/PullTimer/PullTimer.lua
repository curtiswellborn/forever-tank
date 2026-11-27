-- ForeverTank - Pull timer
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- A small panel (5 / 10 / 15 / 20 / Custom / Cancel) and /ft pull N. Both go through
-- PullTimer:Start(), which checks permissions and calls C_PartyInfo.DoCountdown(seconds).
-- The countdown is Blizzard's own, so the whole group (and DBM/BigWigs users) sees it.

local _, ns = ...
local FT = ns.FT

local PullTimer = FT:NewModule("PullTimer", "AceEvent-3.0")

local MIN_SECONDS, MAX_SECONDS = 3, 60
local PRESETS = { 5, 10, 15, 20 }

local CreateFrame, InCombatLockdown = CreateFrame, InCombatLockdown
local IsInGroup, IsInRaid, UnitIsGroupLeader, UnitIsGroupAssistant = IsInGroup, IsInRaid, UnitIsGroupLeader, UnitIsGroupAssistant
local format, tonumber, floor = string.format, tonumber, math.floor

local db
local panel

---------------------------------------------------------------------------
-- Permission and countdown
---------------------------------------------------------------------------

local function IsLFGTank()
	local instanceCategory = LE_PARTY_CATEGORY_INSTANCE
	if not instanceCategory or not IsInGroup(instanceCategory) or not UnitGroupRolesAssigned then
		return false
	end
	return UnitGroupRolesAssigned("player") == "TANK"
end

-- Returns true, or false plus the reason.
function PullTimer:CanCountdown()
	if not IsInGroup() then
		return true -- solo
	end
	if UnitIsGroupLeader("player") then
		return true
	end
	if IsInRaid() and UnitIsGroupAssistant("player") then
		return true
	end
	if IsLFGTank() then
		return true
	end
	return false, "You need to be group leader or assist to start a pull timer."
end

local function DoCountdown(seconds)
	if not (C_PartyInfo and C_PartyInfo.DoCountdown) then
		FT:Print("|cffff5555This client has no countdown API (C_PartyInfo.DoCountdown).|r")
		return false
	end
	C_PartyInfo.DoCountdown(seconds)
	return true
end

-- Starts or cancels a countdown. arg: nil/"" = custom time, "0"/"cancel" = cancel, or seconds.
function PullTimer:Start(arg)
	local seconds
	if arg == nil or arg == "" then
		seconds = db.customSeconds
	elseif arg == "cancel" or arg == "stop" then
		seconds = 0
	else
		seconds = tonumber(arg)
		if not seconds then
			return FT:Print("Usage: /ft pull [seconds] - e.g. /ft pull 10, /ft pull cancel")
		end
		seconds = floor(seconds)
	end

	if seconds ~= 0 and seconds < MIN_SECONDS then
		return FT:Print(format("|cffff5555Pull timer must be at least %d seconds.|r", MIN_SECONDS))
	end
	if seconds > MAX_SECONDS then
		return FT:Print(format("|cffff5555Pull timer can be at most %d seconds.|r", MAX_SECONDS))
	end

	local ok, reason = self:CanCountdown()
	if not ok then
		return FT:Print("|cffff5555" .. reason .. "|r")
	end
	DoCountdown(seconds)
end

function PullTimer:Cancel()
	self:Start("0")
end

function PullTimer:SetCustomSeconds(seconds)
	seconds = tonumber(seconds)
	if not seconds or seconds < MIN_SECONDS or seconds > MAX_SECONDS then
		FT:Print(format("|cffff5555Custom pull time must be %d-%d seconds.|r", MIN_SECONDS, MAX_SECONDS))
		return false
	end
	db.customSeconds = floor(seconds)
	self:UpdateCustomLabel()
	return true
end

---------------------------------------------------------------------------
-- Custom time input (right-click the Custom button)
---------------------------------------------------------------------------

local function PopupEditBox(popup)
	return popup.editBox or popup.EditBox
end

StaticPopupDialogs["FOREVERTANK_CUSTOM_PULL"] = {
	text = format("Custom pull time (%d-%d seconds):", MIN_SECONDS, MAX_SECONDS),
	button1 = OKAY,
	button2 = CANCEL,
	hasEditBox = true,
	maxLetters = 2,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
	preferredIndex = 3,
	OnShow = function(self)
		local box = PopupEditBox(self)
		box:SetText(tostring(db.customSeconds))
		box:HighlightText()
		box:SetFocus()
	end,
	OnAccept = function(self)
		PullTimer:SetCustomSeconds(PopupEditBox(self):GetText())
	end,
	EditBoxOnEnterPressed = function(self)
		PullTimer:SetCustomSeconds(self:GetText())
		self:GetParent():Hide()
	end,
	EditBoxOnEscapePressed = function(self)
		self:GetParent():Hide()
	end,
}

---------------------------------------------------------------------------
-- Panel
---------------------------------------------------------------------------

local BUTTON_W, BUTTON_H, GAP = 36, 20, 2

local function CreatePanel()
	panel = CreateFrame("Frame", "ForeverTankPullPanel", UIParent)
	panel:SetMovable(true)
	panel:SetClampedToScreen(true)
	panel:EnableMouse(true)
	panel:RegisterForDrag("LeftButton")
	panel:SetScript("OnDragStart", function(self)
		if not db.locked then
			self:StartMoving()
		end
	end)
	panel:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relativePoint, x, y = self:GetPoint()
		db.position = { point, relativePoint, x, y }
	end)

	local bg = panel:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.5)
	panel.bg = bg

	local label = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	label:SetPoint("LEFT", 6, 0)
	label:SetText("Pull")

	local x = 34
	local function AddButton(text, width, onClick, tooltip)
		local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
		b:SetSize(width, BUTTON_H)
		b:SetPoint("LEFT", x, 0)
		b:SetText(text)
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b:SetScript("OnClick", onClick)
		if tooltip then
			b:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:SetText(tooltip, 1, 1, 1, 1, true)
				GameTooltip:Show()
			end)
			b:SetScript("OnLeave", GameTooltip_Hide)
		end
		x = x + width + GAP
		return b
	end

	for _, seconds in ipairs(PRESETS) do
		AddButton(tostring(seconds), BUTTON_W, function()
			PullTimer:Start(tostring(seconds))
		end)
	end
	panel.custom = AddButton("", 44, function(_, mouseButton)
		if mouseButton == "RightButton" then
			StaticPopup_Show("FOREVERTANK_CUSTOM_PULL")
		else
			PullTimer:Start(nil)
		end
	end, "Left-click: start the custom pull timer.\nRight-click: set the custom time.")
	AddButton("Cancel", 52, function()
		PullTimer:Cancel()
	end)

	panel:SetSize(x + 4, BUTTON_H + 8)
end

function PullTimer:UpdateCustomLabel()
	if panel then
		panel.custom:SetText(db.customSeconds .. "s")
	end
end

function PullTimer:ApplySettings()
	db = FT.db.profile.pull
	if not panel then
		CreatePanel()
	end
	panel:ClearAllPoints()
	local p = db.position
	if p then
		panel:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	else
		panel:SetPoint("CENTER", UIParent, "CENTER", 0, -180)
	end
	panel.bg:SetColorTexture(db.locked and 0 or 0.1, db.locked and 0 or 0.3, db.locked and 0 or 0.5, db.locked and 0.5 or 0.8)
	self:UpdateCustomLabel()
	panel:SetShown(db.shown)
end

function PullTimer:OnEnable()
	self:ApplySettings()
end

function PullTimer:OnDisable()
	if panel then
		panel:Hide()
	end
end

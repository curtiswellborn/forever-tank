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

local Style = FT.Style
local BUTTON_W, BUTTON_H, GAP, INSET = 30, 20, 2, 4
local chrome -- title bar, footer and lock button from Style:SkinWindow

local function CreatePanel()
	panel = CreateFrame("Frame", "ForeverTankPullPanel", UIParent)
	panel:SetMovable(true)
	panel:SetClampedToScreen(true)
	panel:SetFrameStrata("MEDIUM")

	chrome = Style:SkinWindow(panel, {
		title = "Pull timer",
		canMove = function()
			return not db.locked
		end,
		onMoved = function()
			local point, _, relativePoint, x, y = panel:GetPoint()
			db.position = { point, relativePoint, x, y }
		end,
		onLock = function()
			db.locked = not db.locked
			Style:SetLocked(chrome, db.locked)
			LibStub("AceConfigRegistry-3.0"):NotifyChange("ForeverTank")
		end,
	})

	local x = INSET
	local top = -(Style.TITLE_H + INSET)
	local function AddButton(text, width, onClick, tooltip)
		local button = Style:CreateButton(panel, text, width, BUTTON_H, onClick, tooltip)
		button:SetPoint("TOPLEFT", x, top)
		x = x + width + GAP
		return button
	end

	for _, seconds in ipairs(PRESETS) do
		AddButton(tostring(seconds), BUTTON_W, function()
			PullTimer:Start(tostring(seconds))
		end)
	end
	panel.custom = AddButton("", 40, function(_, mouseButton)
		if mouseButton == "RightButton" then
			StaticPopup_Show("FOREVERTANK_CUSTOM_PULL")
		else
			PullTimer:Start(nil)
		end
	end, "Left-click: start the custom pull timer.\nRight-click: set the custom time.")
	AddButton("Cancel", 50, function()
		PullTimer:Cancel()
	end)

	panel:SetSize(x - GAP + INSET, Style.TITLE_H + INSET + BUTTON_H + INSET + Style.FOOTER_H)
end

function PullTimer:UpdateCustomLabel()
	if panel then
		panel.custom.text:SetText(db.customSeconds .. "s")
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
	Style:SetLocked(chrome, db.locked)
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

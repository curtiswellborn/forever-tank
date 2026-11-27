-- ForeverTank - Launcher
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Two ways to open ForeverTank from the minimap area:
--   * Addon compartment entry (the .toc registers the ForeverTank_OnAddonCompartment* globals).
--   * Minimap button through LibDataBroker-1.1 + LibDBIcon-1.0, which button collectors pick up.
--     These libraries are not embedded: they're used when another addon has loaded them.
-- Left-click opens settings, right-click locks or unlocks the frames.

local addonName, ns = ...
local FT = ns.FT

local Launcher = {}
FT.Launcher = Launcher

local ICON = "Interface\\AddOns\\ForeverTank\\media\\icon64"

local function OnClick(mouseButton)
	if mouseButton == "RightButton" then
		FT:SlashCommand("lock")
	else
		FT:OpenConfig()
	end
end

local function FillTooltip(tooltip)
	tooltip:AddLine("ForeverTank " .. FT.version)
	tooltip:AddLine("|cffffffffLeft-click:|r settings", 0.8, 0.8, 0.8)
	tooltip:AddLine("|cffffffffRight-click:|r lock / unlock frames", 0.8, 0.8, 0.8)
end

---------------------------------------------------------------------------
-- Addon compartment (globals named in ForeverTank.toc)
---------------------------------------------------------------------------

function ForeverTank_OnAddonCompartmentClick(_, mouseButton)
	OnClick(mouseButton)
end

function ForeverTank_OnAddonCompartmentEnter(_, frame)
	GameTooltip:SetOwner(frame, "ANCHOR_LEFT")
	FillTooltip(GameTooltip)
	GameTooltip:Show()
end

function ForeverTank_OnAddonCompartmentLeave()
	GameTooltip:Hide()
end

---------------------------------------------------------------------------
-- Minimap button (LibDataBroker + LibDBIcon, if another addon provides them)
---------------------------------------------------------------------------

function Launcher:Setup()
	if self.ready then
		return
	end
	local ldb = LibStub("LibDataBroker-1.1", true)
	local icon = LibStub("LibDBIcon-1.0", true)
	if not ldb or not icon then
		return -- no provider loaded; the addon compartment entry still works
	end
	self.ready = true
	self.icon = icon

	local object = ldb:NewDataObject(addonName, {
		type = "launcher",
		text = "ForeverTank",
		icon = ICON,
		OnClick = function(_, mouseButton)
			OnClick(mouseButton)
		end,
		OnTooltipShow = FillTooltip,
	})
	icon:Register(addonName, object, FT.db.profile.minimap)
end

function Launcher:IsAvailable()
	return self.ready == true
end

-- Re-applies shown/hidden and position, e.g. after a profile switch.
function Launcher:Refresh()
	if not self.ready then
		return
	end
	local settings = FT.db.profile.minimap
	if self.icon.Refresh then
		self.icon:Refresh(addonName, settings)
	end
	if settings.hide then
		self.icon:Hide(addonName)
	else
		self.icon:Show(addonName)
	end
end

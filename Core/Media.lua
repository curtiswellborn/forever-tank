-- ForeverTank - Media
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Bar textures and fonts. A few Blizzard defaults are always available. When another addon
-- (a UI pack, a damage meter, ...) has loaded LibSharedMedia-3.0, its registered media is
-- offered too, so ForeverTank can match the rest of the UI. LibSharedMedia is optional.

local _, ns = ...
local FT = ns.FT

local Media = {}
FT.Media = Media

local BUILTIN = {
	statusbar = {
		["Blizzard"] = "Interface\\TargetingFrame\\UI-StatusBar",
		["Blizzard Raid"] = "Interface\\RaidFrame\\Raid-Bar-Hp-Fill",
		["Solid"] = "Interface\\Buttons\\WHITE8X8",
	},
	font = {
		["Friz Quadrata TT"] = "Fonts\\FRIZQT__.TTF",
		["Arial Narrow"] = "Fonts\\ARIALN.TTF",
		["Skurri"] = "Fonts\\skurri.ttf",
		["Morpheus"] = "Fonts\\MORPHEUS.ttf",
	},
}

local DEFAULT = {
	statusbar = "Blizzard",
	font = "Friz Quadrata TT",
}

local function LSM()
	return LibStub("LibSharedMedia-3.0", true)
end

-- Returns the file path for a media name, falling back to the default.
function Media:Fetch(kind, name)
	local lsm = LSM()
	if lsm and name and lsm:IsValid(kind, name) then
		return lsm:Fetch(kind, name, true)
	end
	return BUILTIN[kind][name] or BUILTIN[kind][DEFAULT[kind]]
end

-- Returns { name = name } of every available texture or font, for settings dropdowns.
function Media:List(kind)
	local values = {}
	for name in pairs(BUILTIN[kind]) do
		values[name] = name
	end
	local lsm = LSM()
	if lsm then
		for _, name in ipairs(lsm:List(kind)) do
			values[name] = name
		end
	end
	return values
end

function Media:HasLSM()
	return LSM() ~= nil
end

-- Re-apply looks when another addon registers new media after we loaded.
function Media:WatchLSM()
	local lsm = LSM()
	if lsm and not self.watching then
		self.watching = true
		lsm.RegisterCallback(self, "LibSharedMedia_Registered", function()
			FT:ApplySettings()
		end)
	end
end

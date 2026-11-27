-- ForeverTank - Core
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Addon object, saved settings, and the /ft slash command.
-- Feature modules (Threat, PullTimer, AutoMark) register themselves via FT:NewModule().

local addonName, ns = ...

local FT = LibStub("AceAddon-3.0"):NewAddon(addonName, "AceConsole-3.0", "AceEvent-3.0")
ns.FT = FT
_G.ForeverTank = FT

FT.isForever = WOW_PROJECT_ID == (WOW_PROJECT_CAMELOT or 18)

local GetMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
FT.version = GetMetadata and GetMetadata(addonName, "Version") or "dev"
if FT.version:find("@", 1, true) then
	FT.version = "dev"
end

-- Modules read self.db.profile.<section>.
FT.defaults = {
	profile = {
		threat = {
			enabled = true,
			combatMode = "clickable", -- "clickable" (default) | "livesort"
			sortOrder = "lowestFirst", -- "lowestFirst" (default) | "highestFirst"
			warnThreshold = 20, -- lead % below which a bar turns yellow
			aggroAlert = false, -- flash + sound when a group member takes aggro
			-- layout
			maxBars = 8,
			barWidth = 220,
			barHeight = 18,
			spacing = 2,
			growUp = false,
			scale = 1,
			locked = false,
			groupOnly = false, -- show only while in a group
			hideOutOfCombat = true,
			position = nil, -- { point, relativePoint, x, y }
			-- appearance
			texture = "Blizzard",
			font = "Friz Quadrata TT",
			fontSize = 11,
		},
		pull = {
			enabled = true,
			customSeconds = 8,
			shown = true,
			locked = false,
			position = nil,
		},
		autoMark = {
			enabled = true,
			marker = 8, -- 8 = Skull
			mode = "whenFree", -- "whenFree" (default) | "follow"
			groupOnly = true,
			debug = false,
		},
		minimap = {
			hide = false, -- LibDBIcon also stores the button position here
		},
	},
}

-- Feature key (= db.profile section) -> module name. Each section's `enabled` drives its module.
FT.features = {
	threat = "Threat",
	pull = "PullTimer",
	autoMark = "AutoMark",
}

-- Accepted spellings for /ft toggle.
local FEATURE_ALIASES = {
	threat = "threat",
	pull = "pull",
	pulltimer = "pull",
	mark = "autoMark",
	automark = "autoMark",
	marker = "autoMark",
}

function FT:OnInitialize()
	self.db = LibStub("AceDB-3.0"):New("ForeverTankDB", self.defaults, true)
	self.db.RegisterCallback(self, "OnProfileChanged", "ApplyProfile")
	self.db.RegisterCallback(self, "OnProfileCopied", "ApplyProfile")
	self.db.RegisterCallback(self, "OnProfileReset", "ApplyProfile")

	for key, name in pairs(self.features) do
		local module = self:GetModule(name, true)
		if module then
			module:SetEnabledState(self.db.profile[key].enabled)
		end
	end
	self:RegisterChatCommand("ft", "SlashCommand")
	self:RegisterChatCommand("forevertank", "SlashCommand")
end

-- Runs at login, after every addon has loaded (so shared libraries from other addons exist).
function FT:OnEnable()
	self:SetupOptions()
	self.Launcher:Setup()
end

-- Turns a feature on or off, saves it, and enables or disables its module.
function FT:SetFeatureEnabled(key, enabled)
	local name = self.features[key]
	if not name then
		return
	end
	self.db.profile[key].enabled = enabled and true or false
	if enabled then
		self:EnableModule(name)
	else
		self:DisableModule(name)
	end
end

-- Re-applies every module after a profile switch, copy or reset.
function FT:ApplyProfile()
	for key in pairs(self.features) do
		self:SetFeatureEnabled(key, self.db.profile[key].enabled)
	end
	self:ApplySettings()
end

-- Asks every enabled module to re-read its settings (called by the settings panel).
function FT:ApplySettings()
	self.Launcher:Refresh()
	for _, module in self:IterateModules() do
		if module:IsEnabled() and module.ApplySettings then
			module:ApplySettings()
		end
	end
end

function FT:Debug(section, ...)
	if self.db.profile[section] and self.db.profile[section].debug then
		self:Print("|cff999999[" .. section .. "]|r", ...)
	end
end

local HELP = {
	"  /ft config  - open settings",
	"  /ft pull [seconds]  - start a pull countdown (no number = custom time; 0 or 'cancel' stops it)",
	"  /ft lock  - lock or unlock the threat bars and pull panel",
	"  /ft toggle <threat|pull|mark>  - enable or disable a feature",
	"  /ft threat [watch]  - print tracked mobs (watch: every 2s in combat)",
}

function FT:SlashCommand(input)
	local cmd, arg = self:GetArgs(input, 2)
	cmd = cmd and cmd:lower()
	arg = arg and arg:lower()

	if cmd == "threat" then
		return self:GetModule("Threat"):SlashCommand(arg)
	elseif cmd == "toggle" then
		local key = arg and FEATURE_ALIASES[arg]
		if not key then
			return self:Print("Usage: /ft toggle <threat|pull|mark>")
		end
		local on = not self.db.profile[key].enabled
		self:SetFeatureEnabled(key, on)
		return self:Print(format("%s %s.", self.features[key], on and "enabled" or "disabled"))
	elseif cmd == "lock" then
		local profile = self.db.profile
		local lock = not (profile.threat.locked and profile.pull.locked)
		profile.threat.locked = lock
		profile.pull.locked = lock
		self:ApplySettings()
		return self:Print(lock and "Frames locked." or "Frames unlocked: drag them to move, then /ft lock.")
	elseif cmd == "pull" then
		local pull = self:GetModule("PullTimer")
		if not pull:IsEnabled() then
			return self:Print("Pull timer is disabled. /ft toggle pull to enable it.")
		end
		return pull:Start(arg)
	elseif cmd == "config" or cmd == "options" then
		return self:OpenConfig()
	end

	print(format("|cff66ccffForeverTank|r %s commands:", self.version))
	for _, line in ipairs(HELP) do
		print(line)
	end
end

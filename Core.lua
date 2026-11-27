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

-- Modules read self.db.profile.<section>.
FT.defaults = {
	profile = {
		threat = {
			enabled = true,
			combatMode = "clickable", -- "clickable" (default) | "livesort"
			sortOrder = "lowestFirst", -- "lowestFirst" (default) | "highestFirst"
			warnThreshold = 20, -- lead % below which a bar turns yellow
			maxBars = 8,
		},
		pull = {
			enabled = true,
			customSeconds = 8,
		},
		autoMark = {
			enabled = true,
			marker = 8, -- 8 = Skull
			mode = "whenFree", -- "whenFree" (default) | "follow"
			groupOnly = true,
		},
	},
}

function FT:OnInitialize()
	self.db = LibStub("AceDB-3.0"):New("ForeverTankDB", self.defaults, true)
	self:RegisterChatCommand("ft", "SlashCommand")
	self:RegisterChatCommand("forevertank", "SlashCommand")
end

local HELP = {
	"|cff66ccffForeverTank|r commands:",
	"  /ft pull <seconds>  - start a pull countdown (0 or 'cancel' stops it)",
	"  /ft config          - open settings",
}

function FT:SlashCommand(input)
	local cmd, arg = self:GetArgs(input, 2)
	cmd = cmd and cmd:lower()

	if cmd == "pull" then
		local pull = self:GetModule("PullTimer", true)
		if pull and pull.Start then
			return pull:Start(arg)
		end
		return self:Print("Pull timer is not implemented yet.")
	elseif cmd == "config" then
		if self.OpenConfig then
			return self:OpenConfig()
		end
		return self:Print("Settings panel is not implemented yet.")
	end

	for _, line in ipairs(HELP) do
		print(line)
	end
end

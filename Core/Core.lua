-- ForeverTank - Core
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Addon object, saved settings, and the /ft slash command.
-- Feature modules (Threat, PullTimer, AutoMark, Plan, Ready) register themselves via FT:NewModule().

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
-- Name shown in tooltips and the settings title: a dev checkout shows no version.
FT.title = FT.version == "dev" and "ForeverTank" or ("ForeverTank " .. FT.version)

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
			hideOutOfCombat = false,
			position = nil, -- { point, relativePoint, x, y }
			-- appearance
			texture = "Blizzard",
			font = "Friz Quadrata TT",
			fontSize = 11,
			-- The threat table window (/ft table): your target's tanks and anyone above the tank.
			table = {
				shown = false,
				locked = false,
				position = nil,
				width = 200,
				growUp = false, -- which edge stays put: the top (false) or the bottom
				maxOthers = 5, -- rows for players who aren't tanks
			},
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
		plan = {
			enabled = true,
			shown = false, -- viewer window open
			locked = false,
			openOnReceive = true, -- open the viewer when a new plan arrives
			showAtPull = false, -- open the viewer when combat starts (if there's a plan)
			width = 240,
			height = 200,
			position = nil,
		},
		ready = {
			enabled = true,
			shown = true, -- /ft ready toggles it
			locked = false,
			position = nil,
			iconSize = 32,
			warnSeconds = 60, -- a buff with less left than this shows as running out
			showWhen = "always", -- "always" | "inGroup" | "tankRole"
			-- Per talent group: "auto" (tank spec or off-spec by talent) | "show" (tank) |
			-- "offspec" (checklist hidden, off-spec consumables) | "hide" (both boxes)
			talents = { primary = "auto", secondary = "auto" },
			alerts = "subtle", -- "off" | "subtle" (bounce) | "noisy" (+ sound, glow) | "extreme" (+ screen flash)
			flashPosition = nil, -- { x, y } centre of the extreme-alert flash
			menuUp = false, -- right-click menus on the checklist open upward
			dimOk = true, -- fade icons that need nothing
			formOutOfCombat = false, -- also ask for stance or form out of combat
			checks = {}, -- [check key] = false switches a check off
			paladin = {
				aura1 = "devotion",
				aura2 = "retribution",
				aura3 = "concentration",
				seal = "righteousness",
				seal2 = "",
				blessing = "kings",
			},
			-- The consumables box. Each slot's item defaults to the class's pick in
			-- Modules/Ready/Consumables.lua; slots only holds what the player changed, so a
			-- reset brings the defaults back.
			consumables = {
				shown = true, -- /ft cons toggles it
				locked = false,
				position = nil,
				nagWhere = "raid", -- "raid" | "instance" | "always": where a missing one turns red
				menuUp = false, -- the right-click item menu opens upward instead of down
				slots = {}, -- [slot key] = { off = true, item = item ID or typed name }, tank spec
				osSlots = {}, -- the same for the off-spec
				offspec = true, -- keep the box, with off-spec items, while in an off-spec
			},
			-- The enchant icon in the consumables box.
			enchants = {
				shown = true,
				ignore = {}, -- [slot key] = true: that slot isn't checked
				style = "defensive", -- "defensive" | "offensive": recommendations in a tank spec
				tooltip = true, -- name the recommended enchant on the tooltip of gear you wear
			},
		},
		minimap = {
			hide = false, -- LibDBIcon also stores the button position here
		},
		loginMessage = true, -- one line in chat at login and /reload
	},
	char = {
		-- The current raid plan (see Modules/Plan/Plan.lua). Per character so it survives /reload.
		plan = {
			rev = 0,
			author = nil,
			rows = {}, -- [i] = { target = "m8" | "boss" | "adds" | "kite", tank = "Name" }
			note = "",
		},
	},
}

-- Feature key (= db.profile section) -> module name. Each section's `enabled` drives its module.
FT.features = {
	threat = "Threat",
	pull = "PullTimer",
	autoMark = "AutoMark",
	plan = "Plan",
	ready = "Ready",
}

-- Accepted spellings for /ft toggle.
local FEATURE_ALIASES = {
	threat = "threat",
	pull = "pull",
	pulltimer = "pull",
	mark = "autoMark",
	automark = "autoMark",
	marker = "autoMark",
	plan = "plan",
	note = "plan",
	ready = "ready",
	checklist = "ready",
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
	if self.db.profile.loginMessage then
		local version = self.version == "dev" and "" or (" " .. self.version)
		self:Print(string.format("Loaded%s. Type /ft for commands, /ft config for settings.", version))
	end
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

-- /ft perf: ForeverTank's own memory and CPU use, so changes can be checked for cost.
local function Number(v)
	if v == nil or (issecretvalue and issecretvalue(v)) then
		return nil
	end
	return tonumber(v)
end

function FT:PerfReport()
	local name = addonName
	if UpdateAddOnMemoryUsage then
		UpdateAddOnMemoryUsage()
	end
	local memory = GetAddOnMemoryUsage and Number(GetAddOnMemoryUsage(name))
	self:Print(memory and format("Memory: %.0f KB.", memory) or "Memory: not reported by this client.")

	local profiler, metric = C_AddOnProfiler, Enum and Enum.AddOnProfilerMetric
	if profiler and profiler.GetAddOnMetric and metric then
		local recent = Number(profiler.GetAddOnMetric(name, metric.RecentAverageTime))
		local peak = metric.PeakTime and Number(profiler.GetAddOnMetric(name, metric.PeakTime))
		local all = profiler.GetOverallMetric and Number(profiler.GetOverallMetric(metric.RecentAverageTime))
		if recent then
			local share = all and all > 0 and format(" (%.1f%% of all addons)", recent / all * 100) or ""
			self:Print(format("CPU: %.3f ms per frame lately%s, peak %.2f ms.", recent, share, peak or 0))
			return
		end
	end
	if GetCVarBool and GetCVarBool("scriptProfile") and GetAddOnCPUUsage then
		UpdateAddOnCPUUsage()
		local cpu = Number(GetAddOnCPUUsage(name))
		self:Print(format("CPU: %.0f ms in total since the last /reload.", cpu or 0))
	else
		self:Print("CPU: not reported. To measure it: /console scriptProfile 1, /reload, play a while, /ft perf. Turn it off afterwards with /console scriptProfile 0 (profiling itself costs a little).")
	end
end

local HELP = {
	"  /ft config  - open settings",
	"  /ft pull [seconds]  - start a pull countdown (no number = custom time; 0 or 'cancel' stops it)",
	"  /ft lock  - lock or unlock all ForeverTank frames",
	"  /ft toggle <threat|pull|mark|plan|ready>  - enable or disable a feature",
	"  /ft table  - show or hide the Target threat window (tanks and anyone above the tank)",
	"  /ft threat [watch|probe]  - print tracked mobs (watch: every 2s in combat; probe: what the game shows for your target)",
	"  /ft plan [send|post]  - show the raid plan; send it to the group or post it in chat (leader or assist)",
	"  /ft ready [probe]  - show or hide the tank checklist (probe: what the game shows for your buffs)",
	"  /ft cons  - show or hide the consumables box (food, flask, elixirs, potion, weapon oil)",
	"  /ft debug mark  - print why the auto-marker marks or skips",
	"  /ft perf  - how much memory and CPU ForeverTank uses",
}

function FT:SlashCommand(input)
	local cmd, arg = self:GetArgs(input, 2)
	cmd = cmd and cmd:lower()
	arg = arg and arg:lower()

	if cmd == "threat" then
		return self:GetModule("Threat"):SlashCommand(arg)
	elseif cmd == "table" then
		local threat = self:GetModule("Threat")
		if not threat:IsEnabled() then
			return self:Print("The threat windows are disabled. /ft toggle threat to enable them.")
		end
		return threat:GetModule("Table"):Toggle()
	elseif cmd == "toggle" then
		local key = arg and FEATURE_ALIASES[arg]
		if not key then
			return self:Print("Usage: /ft toggle <threat|pull|mark|plan|ready>")
		end
		local on = not self.db.profile[key].enabled
		self:SetFeatureEnabled(key, on)
		return self:Print(format("%s %s.", self.features[key], on and "enabled" or "disabled"))
	elseif cmd == "lock" then
		local profile = self.db.profile
		local lock = not (profile.threat.locked and profile.pull.locked and profile.plan.locked and profile.ready.locked
			and profile.ready.consumables.locked and profile.threat.table.locked)
		profile.threat.locked = lock
		profile.threat.table.locked = lock
		profile.pull.locked = lock
		profile.plan.locked = lock
		profile.ready.locked = lock
		profile.ready.consumables.locked = lock
		self:ApplySettings()
		self:Print(lock and "Frames locked." or "Frames unlocked: drag them to move, then /ft lock.")
		local bars = self:GetModule("Threat"):GetModule("Bars", true)
		if lock and bars and bars:IsEnabled() then
			bars:NoteHidden()
		end
		return
	elseif cmd == "pull" then
		local pull = self:GetModule("PullTimer")
		if not pull:IsEnabled() then
			return self:Print("Pull timer is disabled. /ft toggle pull to enable it.")
		end
		return pull:Start(arg)
	elseif cmd == "plan" or cmd == "note" then
		local plan = self:GetModule("Plan")
		if not plan:IsEnabled() then
			return self:Print("Raid plan is disabled. /ft toggle plan to enable it.")
		end
		return plan:SlashCommand(arg)
	elseif cmd == "ready" or cmd == "checklist" then
		local ready = self:GetModule("Ready")
		if not ready:IsEnabled() then
			return self:Print("Tank checklist is disabled. /ft toggle ready to enable it.")
		end
		return ready:SlashCommand(arg)
	elseif cmd == "consumables" or cmd == "cons" then
		local ready = self:GetModule("Ready")
		if not ready:IsEnabled() then
			return self:Print("Tank checklist is disabled. /ft toggle ready to enable it.")
		end
		if not ready.ToggleConsumables then
			return self:Print("Consumables are for warriors, paladins and druids.")
		end
		return ready:ToggleConsumables()
	elseif cmd == "debug" and arg and FEATURE_ALIASES[arg] == "autoMark" then
		local section = self.db.profile.autoMark
		section.debug = not section.debug
		return self:Print("Auto-marker debug " .. (section.debug and "on: it prints why it marks or skips." or "off."))
	elseif cmd == "perf" then
		return self:PerfReport()
	elseif cmd == "config" or cmd == "options" then
		return self:OpenConfig()
	end

	print(format("|cff66ccff%s|r commands:", self.title))
	for _, line in ipairs(HELP) do
		print(line)
	end
end

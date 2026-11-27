-- ForeverTank - Settings panel
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- AceConfig options: General, Threat bars, Pull timer, Auto-marker, Profiles.
-- Registered in the game's AddOns options and opened with /ft config.

local addonName, ns = ...
local FT = ns.FT

local AceConfig = LibStub("AceConfig-3.0")
local AceConfigDialog = LibStub("AceConfigDialog-3.0")
local AceDBOptions = LibStub("AceDBOptions-3.0")

local MARKERS = {}
for i = 1, 8 do
	MARKERS[i] = format("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_%d:16|t %s", i, _G["RAID_TARGET_" .. i] or ("Marker " .. i))
end

-- getter/setter for options stored in db.profile[section]
local function Section(section)
	return function(info)
		return FT.db.profile[section][info[#info]]
	end, function(info, value)
		FT.db.profile[section][info[#info]] = value
		FT:ApplySettings()
	end
end

local threatGet, threatSet = Section("threat")
local pullGet, pullSet = Section("pull")
local markGet, markSet = Section("autoMark")

local function FeatureToggle(key, name, desc, order)
	return {
		type = "toggle",
		name = name,
		desc = desc,
		order = order,
		width = "full",
		get = function()
			return FT.db.profile[key].enabled
		end,
		set = function(_, value)
			FT:SetFeatureEnabled(key, value)
		end,
	}
end

local function BuildOptions()
	local options = {
		type = "group",
		name = "ForeverTank " .. FT.version,
		childGroups = "tab",
		args = {
			general = {
				type = "group",
				name = "General",
				order = 1,
				args = {
					features = { type = "header", name = "Features", order = 1 },
					threat = FeatureToggle("threat", "Threat bars", "Show a bar per mob in combat with you or your group.", 2),
					pull = FeatureToggle("pull", "Pull timer", "Pull countdown panel and /ft pull.", 3),
					autoMark = FeatureToggle("autoMark", "Auto-marker", "Mark your target in combat.", 4),
					minimap = {
						type = "toggle",
						name = "Show minimap button",
						desc = "Left-click opens settings, right-click locks or unlocks the frames. ForeverTank is also in the addon menu next to the minimap.",
						order = 5,
						width = "full",
						hidden = function()
							return not FT.Launcher:IsAvailable()
						end,
						get = function()
							return not FT.db.profile.minimap.hide
						end,
						set = function(_, value)
							FT.db.profile.minimap.hide = not value
							FT.Launcher:Refresh()
						end,
					},
					frames = { type = "header", name = "Frames", order = 10 },
					lock = {
						type = "execute",
						name = "Lock / unlock frames",
						desc = "Unlock to drag the threat bars and pull panel. Same as /ft lock.",
						order = 11,
						func = function()
							FT:SlashCommand("lock")
						end,
					},
				},
			},

			threat = {
				type = "group",
				name = "Threat bars",
				order = 2,
				get = threatGet,
				set = threatSet,
				disabled = function()
					return not FT.db.profile.threat.enabled
				end,
				args = {
					behavior = { type = "header", name = "Behavior", order = 1 },
					combatMode = {
						type = "select",
						name = "In-combat behavior",
						desc = "Clickable: bars keep their place during combat so a click always targets the right mob.\nLive sort: bars re-sort during combat, but clicking only works out of combat.",
						order = 2,
						values = { clickable = "Clickable (bars stay put)", livesort = "Live sort (no clicks in combat)" },
						sorting = { "clickable", "livesort" },
					},
					sortOrder = {
						type = "select",
						name = "Sort order",
						desc = "Lowest first puts the mob you're closest to losing on top. Mobs someone else holds count as lowest.",
						order = 3,
						values = { lowestFirst = "Lowest threat on top", highestFirst = "Highest threat on top" },
						sorting = { "lowestFirst", "highestFirst" },
					},
					warnThreshold = {
						type = "range",
						name = "Warning threshold (%)",
						desc = "The bar turns yellow when your lead drops below this.",
						order = 4,
						min = 0,
						max = 100,
						step = 1,
					},
					aggroAlert = {
						type = "toggle",
						name = "Flash and sound when a group member takes aggro",
						order = 5,
						width = "full",
					},

					layout = { type = "header", name = "Layout", order = 10 },
					locked = { type = "toggle", name = "Lock position", order = 11 },
					maxBars = { type = "range", name = "Max bars", order = 12, min = 1, max = 20, step = 1 },
					barWidth = { type = "range", name = "Bar width", order = 13, min = 80, max = 500, step = 1 },
					barHeight = { type = "range", name = "Bar height", order = 14, min = 10, max = 40, step = 1 },
					spacing = { type = "range", name = "Spacing", order = 15, min = 0, max = 10, step = 1 },
					scale = { type = "range", name = "Scale", order = 16, min = 0.5, max = 2, step = 0.05, isPercent = true },
					growUp = {
						type = "select",
						name = "Grow direction",
						order = 17,
						values = { down = "Down", up = "Up" },
						get = function()
							return FT.db.profile.threat.growUp and "up" or "down"
						end,
						set = function(_, value)
							FT.db.profile.threat.growUp = value == "up"
							FT:ApplySettings()
						end,
					},
					groupOnly = { type = "toggle", name = "Show only in a group", order = 18 },
					hideOutOfCombat = { type = "toggle", name = "Hide when not in combat", order = 19 },
					layoutNote = {
						type = "description",
						name = "|cff999999Layout changes made during combat apply when combat ends.|r",
						order = 20,
					},

					looks = { type = "header", name = "Appearance", order = 30 },
					texture = {
						type = "select",
						name = "Bar texture",
						order = 31,
						values = function()
							return FT.Media:List("statusbar")
						end,
					},
					font = {
						type = "select",
						name = "Font",
						order = 32,
						values = function()
							return FT.Media:List("font")
						end,
					},
					fontSize = { type = "range", name = "Font size", order = 33, min = 6, max = 24, step = 1 },
					lsmNote = {
						type = "description",
						name = function()
							if FT.Media:HasLSM() then
								return "|cff999999Includes textures and fonts shared by your other addons (LibSharedMedia).|r"
							end
							return "|cff999999More textures and fonts appear here when another addon provides LibSharedMedia (e.g. a UI pack).|r"
						end,
						order = 34,
					},
				},
			},

			pull = {
				type = "group",
				name = "Pull timer",
				order = 3,
				get = pullGet,
				set = pullSet,
				disabled = function()
					return not FT.db.profile.pull.enabled
				end,
				args = {
					shown = { type = "toggle", name = "Show panel", order = 1 },
					locked = { type = "toggle", name = "Lock position", order = 2 },
					customSeconds = {
						type = "range",
						name = "Custom time (seconds)",
						desc = "Used by the Custom button and by /ft pull without a number. You can also right-click the Custom button.",
						order = 3,
						min = 3,
						max = 60,
						step = 1,
					},
					note = {
						type = "description",
						name = "\n|cff999999In a group you need to be leader (or assist in a raid). The tank in a dungeon-finder group can always start it.\nMacro or keybind: /ft pull 10, /ft pull, /ft pull cancel|r",
						order = 4,
					},
				},
			},

			autoMark = {
				type = "group",
				name = "Auto-marker",
				order = 4,
				get = markGet,
				set = markSet,
				disabled = function()
					return not FT.db.profile.autoMark.enabled
				end,
				args = {
					marker = {
						type = "select",
						name = "Marker",
						order = 1,
						values = MARKERS,
					},
					mode = {
						type = "select",
						name = "Mode",
						desc = "Only when free: mark only if no living mob has the marker, so taunting another mob doesn't move it.\nAlways follow target: the marker moves to every new target in combat.",
						order = 2,
						values = { whenFree = "Only when free", follow = "Always follow target" },
						sorting = { "whenFree", "follow" },
					},
					groupOnly = { type = "toggle", name = "Only mark while in a group", order = 3, width = "full" },
					debug = { type = "toggle", name = "Print why a mark was skipped (debug)", order = 4, width = "full" },
					note = {
						type = "description",
						name = "\n|cff999999Marks only while you're in combat. In a raid you need leader or assist.|r",
						order = 5,
					},
				},
			},
		},
	}
	options.args.profiles = AceDBOptions:GetOptionsTable(FT.db)
	options.args.profiles.order = 10
	return options
end

function FT:SetupOptions()
	if self.optionsReady then
		return
	end
	self.optionsReady = true
	AceConfig:RegisterOptionsTable(addonName, BuildOptions())
	AceConfigDialog:SetDefaultSize(addonName, 640, 560)
	AceConfigDialog:AddToBlizOptions(addonName, "ForeverTank")
end

function FT:OpenConfig()
	self:SetupOptions()
	AceConfigDialog:Open(addonName)
end

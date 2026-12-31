-- ForeverTank - Settings panel
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- AceConfig options: General, Threat bars, Pull timer, Auto-marker, Raid plan, Tank checklist,
-- Consumables, Profiles.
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
local planGet, planSet = Section("plan")
local readyGet, readySet = Section("ready")

local function ReadyModule()
	return FT:GetModule("Ready")
end

-- Per talent group: tank spec or off-spec automatically, or set by hand.
local TALENT_MODES = {
	auto = "Automatic",
	show = "Tank spec",
	offspec = "Off-spec",
	hide = "Hide both boxes",
}
local TALENT_ORDER = { "auto", "show", "offspec", "hide" }

-- Tank checklist tab: general options, then only the logged-in class's checks and choices.
local function ReadyOptions()
	local ready = ReadyModule()
	if not ready.TANK_CLASSES[ready.class] then
		return {
			none = {
				type = "description",
				order = 1,
				name = "|cff999999The tank checklist is for warriors, paladins and druids. Log in on one of them to set it up.|r",
			},
		}
	end
	ready:Setup()
	local args = {
		intro = {
			type = "description",
			order = 1,
			name = "|cff999999One icon per check. A red icon that bounces needs doing: click it (or its key binding) to fix it. Blue means another player's buff covers you. Paladins: out of combat, right-click the aura, blessing or a seal to pick another one. Key bindings: Esc > Options > Key Bindings > ForeverTank.|r",
		},
		shown = { type = "toggle", name = "Show the checklist", desc = "Same as /ft ready.", order = 2 },
		locked = { type = "toggle", name = "Lock position", order = 3 },
		showWhen = {
			type = "select",
			name = "Show",
			order = 4,
			values = { always = "Always", inGroup = "Only in a group", tankRole = "Only when I'm a tank (role or Main Tank)" },
			sorting = { "always", "inGroup", "tankRole" },
		},
		talentsPrimary = {
			type = "select",
			name = "Primary talents",
			desc = "Automatic: a tank spec (paladin: Holy Shield, warrior: Shield Slam) shows the checklist and the tank consumables; any other spec hides the checklist and switches the consumables to your off-spec items. Druids always count as tanks, so pick Off-spec for a cat set. Tank spec or Off-spec sets it by hand.",
			order = 4.1,
			values = TALENT_MODES,
			sorting = TALENT_ORDER,
			get = function()
				return FT.db.profile.ready.talents.primary
			end,
			set = function(_, value)
				FT.db.profile.ready.talents.primary = value
				FT:ApplySettings()
			end,
		},
		talentsSecondary = {
			type = "select",
			name = "Secondary talents",
			desc = "The same for your second talent set (dual spec).",
			order = 4.2,
			values = TALENT_MODES,
			sorting = TALENT_ORDER,
			get = function()
				return FT.db.profile.ready.talents.secondary
			end,
			set = function(_, value)
				FT.db.profile.ready.talents.secondary = value
				FT:ApplySettings()
			end,
		},
		iconSize = { type = "range", name = "Icon size", order = 5, min = 20, max = 48, step = 1 },
		warnSeconds = {
			type = "range",
			name = "Running out warning (seconds)",
			desc = "A buff with less time left than this turns yellow.",
			order = 6,
			min = 10,
			max = 300,
			step = 5,
		},
		alerts = {
			type = "select",
			name = "Alerts",
			desc = "How loudly an icon asks for something. Subtle: it bounces. Noisy: also a sound and a glow when something drops off in combat. Extreme: also a big icon in the middle of the screen that fades out.",
			order = 7,
			values = { off = "Off (colour only)", subtle = "Subtle (bounce)", noisy = "Noisy (+ sound and glow)", extreme = "Extreme (+ screen flash)" },
			sorting = { "off", "subtle", "noisy", "extreme" },
		},
		testFlash = {
			type = "execute",
			name = "Place the flash",
			desc = "Shows the extreme alert flash for a few seconds: drag it where you want it.",
			order = 7.5,
			func = function()
				ready:TestFlash()
			end,
		},
		dimOk = { type = "toggle", name = "Fade icons that need nothing", order = 8, width = "full" },
		formOutOfCombat = {
			type = "toggle",
			name = "Ask for stance or form out of combat too",
			desc = "Off: Defensive Stance and Bear Form are only asked for in combat, so questing and travelling don't nag.",
			order = 9,
			width = "full",
		},
		menuUp = {
			type = "toggle",
			name = "Right-click menus open upward",
			desc = "For a checklist at the bottom of your screen.",
			order = 10,
			width = "full",
		},
		checksHeader = { type = "header", name = "Checks", order = 20 },
	}
	for i, check in ipairs(ready.checks) do
		if not check.bar then -- consumables have their own tab
			args["check_" .. check.key] = {
				type = "toggle",
				name = check.label,
				order = 20 + i,
				width = "full",
				get = function()
					return FT.db.profile.ready.checks[check.key] ~= false
				end,
				set = function(_, value)
					if value then
						FT.db.profile.ready.checks[check.key] = nil
					else
						FT.db.profile.ready.checks[check.key] = false
					end
					FT:ApplySettings()
				end,
			}
		end
	end
	if ready.ClassOptions then
		args.class = {
			type = "group",
			name = "",
			inline = true,
			order = 41,
			args = ready:ClassOptions(),
		}
	end
	return args
end

-- Consumables tab: the box, where missing ones nag, and the item for each slot.
local function ConsumablesOptions()
	local ready = ReadyModule()
	if not ready.consumableSlots then
		return {
			none = {
				type = "description",
				order = 1,
				name = "|cff999999Consumables are part of the tank checklist, for warriors, paladins and druids.|r",
			},
		}
	end
	local function settings()
		return FT.db.profile.ready.consumables
	end
	-- Which set the slot options below edit: the active one until the player picks.
	local editing
	local function set()
		return editing or ready:SpecRole()
	end
	local function choices()
		return ready:ConsumableChoices(set())
	end
	local function default(slot)
		return ready:ConsumableDefault(slot, set())
	end
	local function save(slot, field, value)
		local slots = choices()
		local entry = slots[slot.key] or {}
		entry[field] = value
		slots[slot.key] = next(entry) and entry or nil
		FT:ApplySettings()
	end
	local function inChoices(slot, value)
		for _, id in ipairs(slot.choices) do
			if id == value then
				return true
			end
		end
		return false
	end

	local args = {
		intro = {
			type = "description",
			order = 1,
			name = "|cff999999One icon per consumable, in its own box. The timer shows how long the buff lasts and the number how many you carry. A missing one turns red and bounces: click it (or its key binding) to use the item. The potion shows its cooldown. Each slot starts with a pick for your class; change it below, and Reset to defaults brings the picks back.|r",
		},
		shown = {
			type = "toggle",
			name = "Show the consumables box",
			desc = "Same as /ft cons.",
			order = 2,
			get = function()
				return settings().shown
			end,
			set = function(_, value)
				settings().shown = value
				FT:ApplySettings()
			end,
		},
		locked = {
			type = "toggle",
			name = "Lock position",
			order = 3,
			get = function()
				return settings().locked
			end,
			set = function(_, value)
				settings().locked = value
				FT:ApplySettings()
			end,
		},
		nagWhere = {
			type = "select",
			name = "Ask for missing ones",
			desc = "Where a missing consumable turns red and bounces. Elsewhere its icon stays faded but still shows timers and counts.",
			order = 4,
			values = { raid = "In raids", instance = "In dungeons and raids", always = "Everywhere" },
			sorting = { "raid", "instance", "always" },
			get = function()
				return settings().nagWhere
			end,
			set = function(_, value)
				settings().nagWhere = value
				FT:ApplySettings()
			end,
		},
		menuUp = {
			type = "select",
			name = "Right-click menu opens",
			desc = "Which way the item menu opens from an icon. Pick Up if the box sits at the bottom of your screen.",
			order = 4.5,
			values = { down = "Down", up = "Up" },
			sorting = { "down", "up" },
			get = function()
				return settings().menuUp and "up" or "down"
			end,
			set = function(_, value)
				settings().menuUp = value == "up"
			end,
		},
		offspec = {
			type = "toggle",
			name = "Show in my off-spec",
			desc = "In an off-spec talent set (see Primary and Secondary talents in the Tank checklist tab) the checklist hides. With this on, the consumables box stays and shows your off-spec items.",
			order = 4.7,
			width = "full",
			get = function()
				return settings().offspec
			end,
			set = function(_, value)
				settings().offspec = value
				FT:ApplySettings()
			end,
		},
		editSet = {
			type = "select",
			name = "Items for",
			desc = "Each set has its own items. The box uses the one for your active talents.",
			order = 4.8,
			values = { tank = "Tank spec", offspec = "Off-spec" },
			sorting = { "tank", "offspec" },
			get = set,
			set = function(_, value)
				editing = value
			end,
		},
		editSetNote = {
			type = "description",
			order = 4.9,
			name = function()
				return "|cff999999Active now: " .. (ready:SpecRole() == "offspec" and "off-spec" or "tank spec") .. ".|r"
			end,
		},
		reset = {
			type = "execute",
			name = "Reset to defaults",
			desc = "Back to the picks for your class in this set, with every slot on.",
			order = 5,
			confirm = true,
			confirmText = "Reset every consumable slot in this set to the default for your class?",
			func = function()
				ready:ResetConsumables(set())
			end,
		},
	}

	for i, slot in ipairs(ready.consumableSlots) do
		if slot.tank or slot.offspec then
			local base = 10 * i + 10
			local function missing()
				return default(slot) == nil -- this set has no such slot
			end
			args[slot.key .. "Header"] = { type = "header", name = slot.label, order = base, hidden = missing }
			args[slot.key .. "On"] = {
				type = "toggle",
				name = "Show",
				order = base + 1,
				hidden = missing,
				get = function()
					return ready:ConsumableOn(slot, set())
				end,
				set = function(_, value)
					save(slot, "off", (not value) or nil)
				end,
			}
			args[slot.key .. "Item"] = {
				type = "select",
				name = "Item",
				order = base + 2,
				hidden = missing,
				values = function()
					local values = {}
					for _, id in ipairs(slot.choices) do
						local name = ready:ItemName(id) or ("Item " .. id)
						values[id] = id == default(slot) and (name .. " |cff999999(default)|r") or name
					end
					values.other = "|cff999999Other (type it below)|r"
					return values
				end,
				sorting = function()
					local order = {}
					for _, id in ipairs(slot.choices) do
						order[#order + 1] = id
					end
					order[#order + 1] = "other"
					return order
				end,
				get = function()
					local saved = choices()[slot.key]
					local item = saved and saved.item
					if item == nil then
						return default(slot)
					end
					return inChoices(slot, item) and item or "other"
				end,
				set = function(_, value)
					if value == "other" then
						return -- the box below sets it
					end
					save(slot, "item", value ~= default(slot) and value or nil)
				end,
			}
			args[slot.key .. "Other"] = {
				type = "input",
				name = "Other item (name or ID)",
				desc = "Any item: type its exact name, or its item ID. Leave empty to use the list.",
				order = base + 3,
				hidden = missing,
				get = function()
					local saved = choices()[slot.key]
					local item = saved and saved.item
					if item == nil or inChoices(slot, item) then
						return ""
					end
					return tostring(item)
				end,
				set = function(_, value)
					value = value and value:match("^%s*(.-)%s*$") or ""
					save(slot, "item", value ~= "" and (tonumber(value) or value) or nil)
				end,
			}
			args[slot.key .. "Warn"] = {
				type = "description",
				order = base + 4,
				name = "|cffff4444Item not found, so the default is used. Check the name, or use the item ID.|r",
				hidden = function()
					if set() ~= ready:ConsumableRole() then
						return true -- only the active set's items are looked up
					end
					local _, notFound = ready:ConsumableItem(slot)
					return not notFound
				end,
			}
		end
	end

	local function enchants()
		return FT.db.profile.ready.enchants
	end
	args.enchantsHeader = { type = "header", name = "Enchants", order = 200 }
	args.enchantsShown = {
		type = "toggle",
		name = "Show the enchant icon",
		desc = "The last icon in the box. It turns red when something you wear has no enchant; its tooltip names the slots and a recommended enchant for each. Any enchant counts. Gear is checked out of combat only.",
		order = 201,
		width = "full",
		get = function()
			return enchants().shown
		end,
		set = function(_, value)
			enchants().shown = value
			FT:ApplySettings()
		end,
	}
	args.enchantsTooltip = {
		type = "toggle",
		name = "Recommended enchant on gear tooltips",
		desc = "Adds the class guides' pick for that slot to the tooltip of items you're wearing, and their other good options. It's advice only: nothing is marked as wrong.",
		order = 201.3,
		width = "full",
		get = function()
			return enchants().tooltip
		end,
		set = function(_, value)
			enchants().tooltip = value
		end,
	}
	args.enchantsStyle = {
		type = "select",
		name = "Recommend for tanking",
		desc = "Which enchants to recommend in a tank spec. The off-spec has one set of its own.",
		order = 201.6,
		values = { defensive = "Defensive", offensive = "Offensive (threat)" },
		sorting = { "defensive", "offensive" },
		get = function()
			return enchants().style
		end,
		set = function(_, value)
			enchants().style = value
			FT:ApplySettings()
		end,
	}
	args.enchantsSlots = {
		type = "multiselect",
		name = "Slots to check",
		desc = "Untick a slot to ignore it: the icon skips it and its tooltip gets no recommendation. Shoulders are skipped for Ret, which has no pick there.",
		order = 202,
		disabled = function()
			return not enchants().shown and not enchants().tooltip
		end,
		values = function()
			local values = {}
			for i, slot in ipairs(ready.enchantSlots) do
				values[i] = slot.label
			end
			return values
		end,
		get = function(_, i)
			return not enchants().ignore[ready.enchantSlots[i].key]
		end,
		set = function(_, i, value)
			enchants().ignore[ready.enchantSlots[i].key] = not value
			FT:ApplySettings()
		end,
	}
	return args
end

local function PlanModule()
	return FT:GetModule("Plan")
end

-- Raid plan editing is for the leader or an assist (anyone while solo, to draft).
local function PlanLocked()
	return not FT.db.profile.plan.enabled or not PlanModule():CanEdit()
end

local function PlanTargets()
	local plan = PlanModule()
	local values, order = { [""] = "|cff999999(none)|r" }, { "" }
	for _, key in ipairs(plan:TargetKeys()) do
		local icon = plan:TargetIcon(key)
		values[key] = (icon and (icon .. " ") or "") .. plan:TargetName(key)
		order[#order + 1] = key
	end
	return values, order
end

-- One assignment row: target, tank name, and a picker that fills the name from the group.
local function PlanRow(i)
	return {
		type = "group",
		name = "",
		inline = true,
		order = 10 + i,
		disabled = PlanLocked,
		args = {
			target = {
				type = "select",
				name = i == 1 and "Target" or "",
				order = 1,
				width = 0.9,
				values = function()
					return (PlanTargets())
				end,
				sorting = function()
					return select(2, PlanTargets())
				end,
				get = function()
					local row = PlanModule():Get().rows[i]
					return row and row.target or ""
				end,
				set = function(_, value)
					PlanModule():SetRow(i, "target", value)
				end,
			},
			tank = {
				type = "input",
				name = i == 1 and "Tank" or "",
				order = 2,
				width = 1,
				get = function()
					local row = PlanModule():Get().rows[i]
					return row and row.tank or ""
				end,
				set = function(_, value)
					PlanModule():SetRow(i, "tank", strtrim(value or ""))
				end,
			},
			pick = {
				type = "select",
				name = i == 1 and "Pick from group" or "",
				order = 3,
				width = 0.9,
				values = function()
					local values = { [""] = "|cff999999pick...|r" }
					for _, member in ipairs(PlanModule():GroupMembers()) do
						values[member.name] = member.isTank and (member.name .. " |cff3377ff(tank)|r") or member.name
					end
					return values
				end,
				sorting = function()
					local order = { "" }
					for _, member in ipairs(PlanModule():GroupMembers()) do
						order[#order + 1] = member.name
					end
					return order
				end,
				get = function()
					return ""
				end,
				set = function(_, value)
					if value ~= "" then
						PlanModule():SetRow(i, "tank", value)
					end
				end,
			},
		},
	}
end

local function PlanOptions()
	local args = {
		who = {
			type = "description",
			order = 1,
			name = function()
				if PlanModule():CanEdit() then
					return "|cff999999Set who tanks what and add a note, then Send to group. Everyone in the group with ForeverTank sees it with /ft plan; Post to chat covers the rest. Addon messages and chat are blocked during boss fights, so send it before the pull.|r"
				end
				return "|cffff9933Only the group leader or an assist can edit and send the raid plan. You see the plan they send with /ft plan.|r"
			end,
		},
		assignments = { type = "header", name = "Tank assignments", order = 2 },
		noteHeader = { type = "header", name = "Note", order = 30 },
		note = {
			type = "input",
			name = "",
			desc = format("Up to %d characters.", PlanModule().MAX_NOTE),
			multiline = 8,
			width = "full",
			order = 31,
			disabled = PlanLocked,
			get = function()
				return PlanModule():Get().note
			end,
			set = function(_, value)
				PlanModule():SetNote(value or "")
			end,
		},
		actions = { type = "header", name = "", order = 40 },
		send = {
			type = "execute",
			name = "Send to group",
			desc = "Sends the plan to everyone in the group who has ForeverTank. During a boss fight it goes out when the fight ends.",
			order = 41,
			disabled = PlanLocked,
			func = function()
				PlanModule():Send()
			end,
		},
		post = {
			type = "execute",
			name = "Post to chat",
			desc = "Posts the plan in party or raid chat, for players without ForeverTank. Not possible during a boss fight.",
			order = 42,
			disabled = PlanLocked,
			func = function()
				PlanModule():PostToChat()
			end,
		},
		clear = {
			type = "execute",
			name = "Clear",
			desc = "Empties the assignments and the note here. Send to group afterwards to clear it for everyone.",
			order = 43,
			confirm = true,
			confirmText = "Clear the raid plan?",
			disabled = PlanLocked,
			func = function()
				PlanModule():Clear()
			end,
		},
		window = { type = "header", name = "Window", order = 50 },
		shown = {
			type = "toggle",
			name = "Show the plan window",
			desc = "Same as /ft plan. The window can stay open during the fight.",
			order = 51,
			get = function()
				return PlanModule():IsWindowShown()
			end,
			set = function(_, value)
				PlanModule():ShowWindow(value)
			end,
		},
		locked = { type = "toggle", name = "Lock position", order = 52 },
		openOnReceive = { type = "toggle", name = "Open when a new plan arrives", order = 53, width = "full" },
		showAtPull = { type = "toggle", name = "Open at the pull (if there is a plan)", order = 54, width = "full" },
	}
	for i = 1, PlanModule().MAX_ROWS do
		args["row" .. i] = PlanRow(i)
	end
	return args
end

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
		name = FT.title,
		childGroups = "tab",
		args = {
			general = {
				type = "group",
				name = "General",
				order = 1,
				args = {
					features = { type = "header", name = "Features", order = 1 },
					threat = FeatureToggle("threat", "Threat windows", "Mob threat: a bar per mob in combat with you or your group. Target threat: who is on your target's threat list.", 2),
					pull = FeatureToggle("pull", "Pull timer", "Pull countdown panel and /ft pull.", 3),
					autoMark = FeatureToggle("autoMark", "Auto-marker", "Mark your target in combat. Forever doesn't let addons place markers, so it does nothing there.", 4),
					plan = FeatureToggle("plan", "Raid plan", "Tank assignments and a note shared with your group.", 4.5),
					ready = FeatureToggle("ready", "Tank checklist", "Icons for your stance, form, aura, seal and buffs, adapted to your class. Click one to fix it.", 4.6),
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
					loginMessage = {
						type = "toggle",
						name = "Show login message",
						desc = "Print one line in chat when you log in or /reload.",
						order = 6,
						width = "full",
						get = function()
							return FT.db.profile.loginMessage
						end,
						set = function(_, value)
							FT.db.profile.loginMessage = value
						end,
					},
					frames = { type = "header", name = "Frames", order = 10 },
					lock = {
						type = "execute",
						name = "Lock / unlock frames",
						desc = "Unlock to drag the threat windows, pull panel, raid plan window and tank checklist. Same as /ft lock.",
						order = 11,
						func = function()
							FT:SlashCommand("lock")
						end,
					},
				},
			},

			threat = {
				type = "group",
				name = "Threat",
				order = 2,
				get = threatGet,
				set = threatSet,
				disabled = function()
					return not FT.db.profile.threat.enabled
				end,
				args = {
					behavior = { type = "header", name = "Mob threat window: behavior", order = 1 },
					mobIntro = {
						type = "description",
						order = 1.5,
						name = "|cff999999One bar per mob fighting you or your group.|r",
					},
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
						desc = "Not for other tanks (Tank role or Main Tank): a mob going to them is shown in blue without an alert.",
						order = 5,
						width = "full",
					},

					layout = { type = "header", name = "Mob threat window: layout", order = 10 },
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

					looks = { type = "header", name = "Both windows: appearance", order = 0.1 },
					looksIntro = {
						type = "description",
						order = 0.2,
						name = "|cff999999Used by the Mob threat and Target threat windows.|r",
					},
					texture = {
						type = "select",
						name = "Bar texture",
						order = 0.3,
						values = function()
							return FT.Media:List("statusbar")
						end,
					},
					font = {
						type = "select",
						name = "Font",
						order = 0.4,
						values = function()
							return FT.Media:List("font")
						end,
					},
					fontSize = { type = "range", name = "Font size", order = 0.5, min = 6, max = 24, step = 1 },
					lsmNote = {
						type = "description",
						name = function()
							if FT.Media:HasLSM() then
								return "|cff999999Includes textures and fonts shared by your other addons (LibSharedMedia).|r"
							end
							return "|cff999999More textures and fonts appear here when another addon provides LibSharedMedia (e.g. a UI pack).|r"
						end,
						order = 0.6,
					},

					tableHeader = { type = "header", name = "Target threat window", order = 40 },
					tableIntro = {
						type = "description",
						order = 41,
						name = "|cff999999Your target's threat list: you, the other tanks, and anyone above the tank's threat. In combat the game hides exact numbers, so only players already above the tank are listed. Same as /ft table.|r",
					},
					tableShown = {
						type = "toggle",
						name = "Show this window",
						order = 42,
						get = function()
							return FT.db.profile.threat.table.shown
						end,
						set = function(_, value)
							FT.db.profile.threat.table.shown = value
							FT:ApplySettings()
						end,
					},
					tableLocked = {
						type = "toggle",
						name = "Lock position",
						order = 43,
						get = function()
							return FT.db.profile.threat.table.locked
						end,
						set = function(_, value)
							FT.db.profile.threat.table.locked = value
							FT:ApplySettings()
						end,
					},
					tableMaxOthers = {
						type = "range",
						name = "Rows for non-tanks",
						desc = "Tanks always show. This caps the rows for other players, so a bad pull in a 40-player raid can't fill the screen.",
						order = 44,
						min = 1,
						max = 10,
						step = 1,
						get = function()
							return FT.db.profile.threat.table.maxOthers
						end,
						set = function(_, value)
							FT.db.profile.threat.table.maxOthers = value
							FT:ApplySettings()
						end,
					},
					tableWidth = {
						type = "range",
						name = "Window width",
						order = 45,
						min = 140,
						max = 400,
						step = 1,
						get = function()
							return FT.db.profile.threat.table.width
						end,
						set = function(_, value)
							FT.db.profile.threat.table.width = value
							FT:ApplySettings()
						end,
					},
					tableGrowUp = {
						type = "select",
						name = "Grow direction",
						desc = "Which way the window gets taller when rows are added. Down keeps the top edge in place, up keeps the bottom edge in place.",
						order = 46,
						values = { down = "Down", up = "Up" },
						get = function()
							return FT.db.profile.threat.table.growUp and "up" or "down"
						end,
						set = function(_, value)
							FT.db.profile.threat.table.growUp = value == "up"
							FT:ApplySettings()
						end,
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
			plan = {
				type = "group",
				name = "Raid plan",
				order = 5,
				get = planGet,
				set = planSet,
				disabled = function()
					return not FT.db.profile.plan.enabled
				end,
				args = PlanOptions(),
			},
			ready = {
				type = "group",
				name = "Tank checklist",
				order = 6,
				get = readyGet,
				set = readySet,
				disabled = function()
					return not FT.db.profile.ready.enabled
				end,
				args = ReadyOptions(),
			},
			consumables = {
				type = "group",
				name = "Consumables",
				order = 7,
				disabled = function()
					return not FT.db.profile.ready.enabled
				end,
				args = ConsumablesOptions(),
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

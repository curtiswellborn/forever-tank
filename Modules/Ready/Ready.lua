-- ForeverTank - Tank checklist (engine)
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Checks that a tank is ready: self-buffs, stance or form, aura, seal, and nothing on you that
-- lowers your threat. Only the logged-in class's checks exist: each file in Classes/ returns
-- early for other classes. ReadyUI.lua draws one clickable icon per check.
--
-- Aura data can be hidden in combat on Forever, so auras are read whenever they're readable and
-- cached with their expiry. In combat the cache counts down, and a successful cast of a tracked
-- spell by the player renews it.
--
-- A check is a table:
--   key, label          settings key and name shown in tooltips and settings
--   Known(check)        true when the player can use it (hidden otherwise)
--   Evaluate(check)     returns state, remaining (seconds or nil), info (table or nil)
--                       states: ok, covered, expiring, missing, bad, idle
--                       info.caster: who cast the buff when it isn't yours
--                       info.suggest: spell name the click should cast (e.g. another aura)
--                       info.icon: texture to show instead of Icon(check), also in combat
--   Action(check)       secure attributes for the icon ({ type1 = "spell", spell1 = name, ... })
--                       or nil for warning-only checks
--   Icon(check)         texture
--   bar                 "checklist" (default) or "consumables": which box shows the icon
--   stateText           own tooltip texts per state (table), instead of the usual ones
--   Notes(check)        extra tooltip lines (list of strings), built on hover
--   clickText           tooltip line for the click (string or function(check))
--   OnRightClick(check, button)  out of combat: open a menu (Ready:ShowMenu) to change it
--   OnRemove(check)     after a right-click that removes the buff (Action gives type2, macrotext2)
--   rightClickText      tooltip line for the right-click
-- More states for consumables: none (missing and none in your bags), cooldown (potion).
-- For the enchant icon: unenchanted (red, no bounce).
-- info.count: number in your bags; info.item: item ID, named in the tooltip.

local _, ns = ...
local FT = ns.FT

local Ready = FT:NewModule("Ready", "AceEvent-3.0")
ns.Ready = Ready

local _, PLAYER_CLASS = UnitClass("player")
Ready.class = PLAYER_CLASS
Ready.TANK_CLASSES = { WARRIOR = true, PALADIN = true, DRUID = true }
Ready.checks = {}

local GetTime, InCombatLockdown, C_Timer = GetTime, InCombatLockdown, C_Timer
local format, pairs, ipairs, type = string.format, pairs, ipairs, type

local issecretvalue = issecretvalue or function()
	return false
end

-- The value, or nil when it's missing or hidden.
local function Plain(v)
	if v == nil or issecretvalue(v) then
		return nil
	end
	return v
end
Ready.Plain = Plain

local QUESTION_MARK = 134400

---------------------------------------------------------------------------
-- Spells
---------------------------------------------------------------------------

local nameCache = {}

-- Localized spell name for an id; `fallback` (English) when the client doesn't know the id.
function Ready:SpellName(id, fallback)
	if not id then
		return fallback
	end
	if nameCache[id] then
		return nameCache[id]
	end
	local name
	if C_Spell and C_Spell.GetSpellInfo then
		local info = C_Spell.GetSpellInfo(id)
		name = info and info.name
	elseif GetSpellInfo then
		name = GetSpellInfo(id)
	end
	name = Plain(name)
	if name then
		nameCache[id] = name
	end
	return name or fallback
end

-- spell = { id = 465, en = "Devotion Aura" }
function Ready:Name(spell)
	return spell and self:SpellName(spell.id, spell.en)
end

function Ready:Icon(spell)
	if not spell then
		return QUESTION_MARK
	end
	local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(spell.id)
	if not icon and GetSpellTexture then
		icon = GetSpellTexture(spell.id)
	end
	return Plain(icon) or QUESTION_MARK
end

local function IdKnown(id)
	return id ~= nil and ((IsPlayerSpell and IsPlayerSpell(id)) or (IsSpellKnown and IsSpellKnown(id))) and true or false
end

-- True when the player knows any rank of the spell.
function Ready:Knows(spell)
	if not spell then
		return false
	end
	if IdKnown(spell.id) then
		return true
	end
	local name = self:Name(spell)
	if name and C_Spell and C_Spell.GetSpellInfo then
		local info = C_Spell.GetSpellInfo(name) -- resolves by name only for spells in the spellbook
		return info ~= nil and IdKnown(Plain(info.spellID))
	end
	return false
end

---------------------------------------------------------------------------
-- Talent groups: show the boxes in a tank spec, or as the player sets it per group
---------------------------------------------------------------------------

-- A talent only tank builds take. Druids have none (Feral is both bear and cat), so a druid
-- counts as a tank in any spec unless the player hides a talent group.
local TANK_TALENT = {
	PALADIN = { id = 20925, en = "Holy Shield" },
	WARRIOR = { id = 23922, en = "Shield Slam" },
}
local TANK_TALENT_LEVEL = 40 -- below this the talent can't be taken yet, so the boxes stay

-- 1 = primary, 2 = secondary talents (1 on a client without dual spec).
function Ready:TalentGroup()
	local get = GetActiveTalentGroup or (C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup)
	local ok, group = false, nil
	if get then
		ok, group = pcall(get)
	end
	return (ok and Plain(group) == 2) and 2 or 1
end

function Ready:InTankSpec()
	local talent = TANK_TALENT[PLAYER_CLASS]
	if not talent or (Plain(UnitLevel("player")) or 0) < TANK_TALENT_LEVEL then
		return true
	end
	return self:Knows(talent)
end

-- The "Primary talents" and "Secondary talents" settings: "auto" (tank spec or off-spec, by
-- talent), "show" (always the tank spec), "offspec" (always the off-spec) or "hide" (both boxes).
function Ready:TalentMode()
	local talents = self.db and self.db.talents
	return talents and talents[self:TalentGroup() == 2 and "secondary" or "primary"] or "auto"
end

-- "tank" or "offspec": in an off-spec the checklist hides and the consumables switch to the
-- off-spec items.
function Ready:SpecRole()
	local mode = self:TalentMode()
	if mode == "offspec" then
		return "offspec"
	elseif mode == "auto" and not self:InTankSpec() then
		return "offspec"
	end
	return "tank"
end

-- True when the checklist shows for the active talent group.
function Ready:TalentsAllow()
	local mode = self:TalentMode()
	if mode == "show" then
		return true
	elseif mode == "hide" or mode == "offspec" then
		return false
	end
	return self:InTankSpec()
end

function Ready:TalentsChanged()
	self:QueueLayout()
end

---------------------------------------------------------------------------
-- Aura cache
---------------------------------------------------------------------------

local auras = {} -- name -> { expires (0 = no end), duration, mine, caster }
local durations = {} -- name -> full duration last seen on the buff
local tracked = {} -- name -> { duration = fallback seconds, targeted = can be cast on others, group = exclusive group }
local groups = {} -- group name -> { [name] = true }
local pendingSelf = {} -- name -> GetTime() an icon was clicked to cast it on yourself
local formNames = {} -- name -> true for stances, forms and paladin auras
local lastForm -- name of the active form when it was last readable
Ready.scanInfo = { hidden = false, count = 0, at = 0 }

-- Registers a buff so a successful cast renews it while aura data is hidden.
-- opts.targeted: can be cast on others (then only a click on our own icon counts)
-- opts.group: casting one removes the player's other buffs in the same group (seals)
function Ready:TrackBuff(spell, duration, opts)
	local name = self:Name(spell)
	if not name then
		return
	end
	opts = opts or {}
	tracked[name] = { duration = duration, targeted = opts.targeted, group = opts.group }
	if opts.group then
		groups[opts.group] = groups[opts.group] or {}
		groups[opts.group][name] = true
	end
end

function Ready:TrackForm(spell)
	local name = self:Name(spell)
	if name then
		formNames[name] = true
	end
end

local function IsMine(source)
	if source == nil then
		return false
	end
	if source == "player" then
		return true
	end
	return Plain(UnitIsUnit(source, "player")) == true
end

-- True while the game hides aura data (in combat on Forever). Reading auras then raises an
-- error instead of returning hidden values, so ask first.
function Ready:AurasHidden()
	local api = C_Secrets and C_Secrets.ShouldAurasBeSecret
	if not api then
		return false
	end
	local ok, secret = pcall(api)
	if not ok or secret == nil or issecretvalue(secret) then
		return true
	end
	return secret == true
end

local GetAura = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex

function Ready:ScanAuras()
	if not GetAura then
		return
	end
	if self:AurasHidden() then
		self.scanInfo.hidden = true
		return false
	end
	local fresh, count = {}, 0
	for i = 1, 40 do
		local ok, data = pcall(GetAura, "player", i, "HELPFUL")
		if not ok then
			-- Hidden after all: keep the last readable snapshot.
			self.scanInfo.hidden = true
			return false
		end
		if not data then
			break
		end
		local name = Plain(data.name)
		if not name then
			self.scanInfo.hidden = true
			return false
		end
		count = count + 1
		local old = auras[name]
		local expires = Plain(data.expirationTime)
		if expires == nil then
			expires = old and old.expires or 0
		end
		local duration = Plain(data.duration) or 0
		local source = Plain(data.sourceUnit)
		local mine = IsMine(source)
		local entry = {
			expires = expires,
			duration = duration,
			mine = mine,
			caster = not mine and source and Plain(UnitName(source)) or nil,
		}
		if not fresh[name] or (mine and not fresh[name].mine) then
			fresh[name] = entry
		end
		if duration > 0 and mine then
			durations[name] = duration
		end
	end
	auras = fresh
	self.scanInfo.hidden = false
	self.scanInfo.count = count
	self.scanInfo.at = GetTime()
	return true
end

-- The cached buff, or nil when it's gone or has run out.
function Ready:Aura(name)
	local entry = name and auras[name]
	if entry and entry.expires > 0 and entry.expires <= GetTime() then
		auras[name] = nil
		return nil
	end
	return entry
end

-- Forgets a buff right away (e.g. after clicking to remove Salvation).
function Ready:DropAura(name)
	if name then
		auras[name] = nil
	end
end

-- The best of several buffs that count the same (e.g. Mark of the Wild or Gift of the Wild):
-- yours first, then the one that lasts longest.
function Ready:FindBuff(names)
	local best, bestName
	for _, name in ipairs(names) do
		local entry = self:Aura(name)
		if entry then
			if not best or (entry.mine and not best.mine)
				or (entry.mine == best.mine and (entry.expires == 0 or (best.expires ~= 0 and entry.expires > best.expires))) then
				best, bestName = entry, name
			end
		end
	end
	return best, bestName
end

-- Generic state for "this buff should be on you".
function Ready:BuffState(names)
	local entry = self:FindBuff(names)
	if not entry then
		return "missing"
	end
	local remaining = entry.expires > 0 and (entry.expires - GetTime()) or nil
	-- The cache entry doubles as the info table (caster, mine), so nothing is allocated here.
	if remaining and remaining <= self.db.warnSeconds then
		return "expiring", remaining, entry
	end
	return entry.mine and "ok" or "covered", remaining, entry
end

-- A list of spell names, built once (checks run twice a second, so they reuse it).
function Ready:Names(...)
	local list = {}
	for i = 1, select("#", ...) do
		list[#list + 1] = self:Name((select(i, ...)))
	end
	return list
end

-- Name of the active stance, form or paladin aura (last readable value in combat).
function Ready:ActiveForm()
	if not (GetNumShapeshiftForms and GetShapeshiftFormInfo) then
		return nil
	end
	local count = Plain(GetNumShapeshiftForms())
	if not count then
		return lastForm
	end
	for i = 1, count do
		local _, active, _, spellID = GetShapeshiftFormInfo(i)
		if active ~= nil and issecretvalue(active) then
			return lastForm
		end
		if active then
			lastForm = self:SpellName(Plain(spellID))
			return lastForm
		end
	end
	lastForm = nil
	return nil
end

function Ready:InCombat()
	return InCombatLockdown() or Plain(UnitAffectingCombat("player")) == true
end

-- A stance or form that isn't up: missing in combat, and out of combat only if the player
-- asked for that (so travelling or questing doesn't nag).
function Ready:FormMissingState()
	if self:InCombat() or self.db.formOutOfCombat then
		return "missing"
	end
	return "idle"
end

---------------------------------------------------------------------------
-- Checks
---------------------------------------------------------------------------

-- Class files add a setup function; it runs once at login, when spell data is available.
Ready.setups = {}

function Ready:Setup()
	if self.setupDone then
		return
	end
	self.setupDone = true
	self.db = FT.db.profile.ready
	for _, setup in ipairs(self.setups) do
		setup()
	end
end

function Ready:AddCheck(check)
	check.order = check.order or (#self.checks + 1)
	self.checks[#self.checks + 1] = check
	table.sort(self.checks, function(a, b)
		return a.order < b.order
	end)
end

-- Checks shown right now in one box: known to the player and not switched off in settings.
function Ready:ActiveChecks(bar)
	local list = {}
	for _, check in ipairs(self.checks) do
		if (check.bar or "checklist") == bar and self.db.checks[check.key] ~= false and (not check.Known or check:Known()) then
			list[#list + 1] = check
		end
	end
	return list
end

-- Called by the icons before they cast something on yourself.
function Ready:NoteSelfCast(spellName)
	if spellName then
		pendingSelf[spellName] = GetTime()
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

-- UNIT_AURA can fire many times a second in combat: just mark the cache stale and let the
-- half-second tick rescan once. While the data is hidden in combat, don't rescan at all.
local auraDirty = false

function Ready:UNIT_AURA(_, unit)
	if unit == "player" then
		auraDirty = true
	end
end

function Ready:Tick()
	-- While auras are hidden, auraDirty stays set so the first tick after they come back rescans.
	if auraDirty and not self:AurasHidden() then
		auraDirty = false
		self:ScanAuras()
	end
	self:Update()
end

function Ready:UNIT_SPELLCAST_SUCCEEDED(_, unit, _, spellID)
	if unit ~= "player" then
		return
	end
	local name = self:SpellName(Plain(spellID))
	if not name then
		return
	end
	if formNames[name] then
		lastForm = name
	end
	local track = tracked[name]
	if track then
		local clicked = pendingSelf[name]
		pendingSelf[name] = nil
		if not track.targeted or (clicked and GetTime() - clicked < 3) then
			if track.group then
				for other in pairs(groups[track.group]) do
					local entry = auras[other]
					if entry and entry.mine then
						auras[other] = nil
					end
				end
			end
			local duration = durations[name] or track.duration or 0
			auras[name] = { expires = duration > 0 and (GetTime() + duration) or 0, duration = duration, mine = true }
		end
	end
	if self.OnConsumableCast then
		self:OnConsumableCast(name)
	end
	self:Update()
end

function Ready:UPDATE_SHAPESHIFT_FORM()
	self:ActiveForm()
	self:Update()
end

function Ready:SPELLS_CHANGED()
	self:QueueLayout()
end

function Ready:PLAYER_EQUIPMENT_CHANGED()
	if self.EnchantsChanged then
		self:EnchantsChanged()
	end
	self:Update()
end

function Ready:PLAYER_REGEN_DISABLED()
	self:Update()
end

function Ready:PLAYER_REGEN_ENABLED()
	auraDirty = false
	self:ScanAuras()
	if self.RefreshConsumables then
		self:RefreshConsumables()
	end
	self:ApplyVisibility()
	self:Update()
end

-- Fires often in raids: only re-check visibility; buffs are rescanned on the next tick.
function Ready:GROUP_ROSTER_UPDATE()
	auraDirty = true
	self:ApplyVisibility()
end

---------------------------------------------------------------------------
-- /ft ready probe: what the game hands out for your own auras right now
---------------------------------------------------------------------------

local function Show(v)
	if v == nil then
		return "nil"
	end
	return issecretvalue(v) and "hidden" or tostring(v)
end

function Ready:Probe()
	FT:Print(format("Checklist probe: in combat %s, class %s, checks %d.", tostring(self:InCombat()), tostring(PLAYER_CLASS), #self.checks))
	local hidden = self:AurasHidden()
	local data = GetAura and not hidden and select(2, pcall(GetAura, "player", 1, "HELPFUL"))
	if hidden then
		print("  buffs: hidden by the game right now (the checklist counts down from its last look)")
	elseif type(data) == "table" then
		print(format("  first buff: name %s, expires %s, source %s, spell %s",
			Show(data.name), Show(data.expirationTime), Show(data.sourceUnit), Show(data.spellId)))
	else
		print("  first buff: none")
	end
	if GetNumShapeshiftForms then
		local count = GetNumShapeshiftForms()
		local _, active = GetShapeshiftFormInfo(1)
		print(format("  forms: %s, form 1 active %s, active form %s", Show(count), Show(active), tostring(self:ActiveForm())))
	end
	print(format("  last aura scan: %s, %d buffs, %.0fs ago", self.scanInfo.hidden and "hidden" or "readable",
		self.scanInfo.count, GetTime() - self.scanInfo.at))
	for _, check in ipairs(self.checks) do
		local known = not check.Known or check:Known()
		local state, remaining, info = check:Evaluate()
		print(format("  %s: %s%s%s%s%s", check.label, known and state or "not known",
			remaining and format(" (%ds)", remaining) or "",
			info and info.count and format(", %d in bags", info.count) or "",
			info and info.caster and (" by " .. info.caster) or "",
			info and info.suggest and (", use " .. info.suggest) or ""))
	end
	local group = self:TalentGroup()
	print(format("  talents: %s group, setting %s, tank spec %s, checklist shown %s, consumables for %s",
		group == 2 and "secondary" or "primary", tostring(self:TalentMode()), tostring(self:InTankSpec()),
		tostring(self:TalentsAllow()), self:SpecRole()))
	if self.ProbeConsumables then
		self:ProbeConsumables()
	end
	if self.ProbeEnchants then
		self:ProbeEnchants()
	end
end

function Ready:SlashCommand(arg)
	if arg == "probe" then
		return self:Probe()
	end
	if not self.TANK_CLASSES[PLAYER_CLASS] then
		return FT:Print("The tank checklist is for warriors, paladins and druids.")
	end
	self.db.shown = not self.db.shown
	self:ApplySettings()
	FT:Print(self.db.shown and "Tank checklist shown." or "Tank checklist hidden. /ft ready shows it again.")
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

local ticker

-- Older versions had two switches, bounce and sound; they become one alert level.
local function MigrateAlerts(db)
	local bounce, sound = rawget(db, "bounce"), rawget(db, "sound")
	if bounce == nil and sound == nil then
		return
	end
	if rawget(db, "alerts") == nil then
		db.alerts = (sound and "noisy") or (bounce == false and "off") or "subtle"
	end
	db.bounce, db.sound = nil, nil
end

function Ready:ApplySettings()
	self.db = FT.db.profile.ready
	MigrateAlerts(self.db)
	if not self.TANK_CLASSES[PLAYER_CLASS] then
		return
	end
	self:ScanAuras()
	if self.RefreshConsumables then
		self:RefreshConsumables()
	end
	if self.EnchantsChanged then
		self:EnchantsChanged()
	end
	self:QueueLayout()
end

function Ready:OnEnable()
	self.db = FT.db.profile.ready
	if not self.TANK_CLASSES[PLAYER_CLASS] then
		return -- nothing to check for this class
	end
	self:Setup()
	self:RegisterEvent("UNIT_AURA")
	self:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
	self:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
	self:RegisterEvent("SPELLS_CHANGED")
	self:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
	self:RegisterEvent("PLAYER_REGEN_DISABLED")
	self:RegisterEvent("PLAYER_REGEN_ENABLED")
	self:RegisterEvent("GROUP_ROSTER_UPDATE")
	self:RegisterEvent("PLAYER_ROLES_ASSIGNED", "GROUP_ROSTER_UPDATE")
	local register = ns.Threat and ns.Threat.SafeRegister
	if register then -- not every client has these; SPELLS_CHANGED also fires on a swap
		register(self, "ACTIVE_TALENT_GROUP_CHANGED", "TalentsChanged")
		register(self, "PLAYER_TALENT_UPDATE", "TalentsChanged")
	end
	if self.EnableConsumables then
		self:EnableConsumables()
	end
	self:ScanAuras()
	self:ActiveForm()
	self:QueueLayout()
	ticker = ticker or C_Timer.NewTicker(0.5, function()
		if Ready:IsEnabled() and Ready:IsPanelShown() then
			Ready:Tick()
		end
	end)
end

function Ready:OnDisable()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
	self:HidePanel()
end

-- ForeverTank - Threat engine
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Data engine (no UI; the bars live in Bars.lua). While the player is in combat it tracks every hostile mob that
-- is on the threat table of the player or a group member, keyed by GUID, and reads
-- UnitDetailedThreatSituation for the player, party/raid members and pets.
--
-- Consumers:
--   Threat:GetMobs()   -> sorted array of mob records (see the mob fields below). The table is
--                         reused between updates: read it, don't keep or modify it.
--   Threat.MESSAGE     -> AceEvent message fired as (message, mobs, listChanged) whenever any
--                         value changes. listChanged is true when mobs were added or removed,
--                         or the sort order changed.
--
-- Secret values: on WoW Forever the numbers from UnitDetailedThreatSituation are "secret" in
-- combat. Addon code may store them and hand them to widgets (FontString text, StatusBar value),
-- but any boolean test, comparison or maths on them raises an error. So the engine:
--   * decides who holds aggro from UnitThreatSituation (a plain 0-3 status),
--   * keeps playerScaledPct only for display (it may be secret),
--   * fills the exact fields below only when the client hands out plain numbers (exact = true).
--
-- Mob record fields:
--   guid, name (may be secret), seq (join order this fight), unit (best unit token now, nil if
--   unseen), nameplate (nameplate token or nil), visible, lastSeen,
--   state          "held" | "close" | "lost" | "tanked" (another group tank has it) |
--                  "outside" (nobody in the group has it) | "unknown"   (drives the bar colour)
--   playerStatus   0-3 from UnitThreatSituation, nil if hidden
--   playerTanking, playerScaledPct (display only, may be secret)
--   aggroUnit, aggroName (may be secret), aggroClass, aggroIsPlayer, aggroIsTank
--                  (aggroUnit nil if nobody in the group; aggroName is then the mob's target),
--   exact          true when the fields below are filled:
--     playerThreat, playerRank, topOtherUnit, topOtherName, topOtherThreat,
--     leadRaw, leadPct  (+ = player ahead, - = player behind; % of the larger of the two)
--   sortKey
-- Threat values are as the API returns them (Classic clients scale them by 100).

local _, ns = ...
local FT = ns.FT

local Threat = FT:NewModule("Threat", "AceEvent-3.0")
ns.Threat = Threat

Threat.MESSAGE = "ForeverTank_ThreatUpdated"

local UPDATE_INTERVAL = 0.2 -- throttled refresh while in combat
local EVENT_DELAY = 0.1 -- minimum gap for event-driven refreshes (at most 10 per second)
local STALE_TIMEOUT = 10 -- drop a mob no unit token has seen for this many seconds
local WATCH_INTERVAL = 2 -- /ft threat watch print interval
local MAX_NAMEPLATES = 40

local CreateFrame, GetTime, wipe, pairs, ipairs, sort, max = CreateFrame, GetTime, wipe, pairs, ipairs, table.sort, math.max
local format, pcall, print, select = string.format, pcall, print, select
local UnitGUID, UnitExists, UnitName, UnitClass, UnitIsUnit = UnitGUID, UnitExists, UnitName, UnitClass, UnitIsUnit
local UnitCanAttack, UnitIsPlayer, UnitIsDead, UnitAffectingCombat = UnitCanAttack, UnitIsPlayer, UnitIsDead, UnitAffectingCombat
local UnitDetailedThreatSituation, UnitThreatSituation = UnitDetailedThreatSituation, UnitThreatSituation
local issecretvalue = issecretvalue or function()
	return false
end
local IsInRaid, GetNumGroupMembers, GetNumSubgroupMembers = IsInRaid, GetNumGroupMembers, GetNumSubgroupMembers
local InCombatLockdown = InCombatLockdown

local mobs = {} -- guid -> mob record
local sorted = {} -- sorted array handed to consumers
local prevOrder = {} -- guids of the last sorted list, for listChanged
local roster = {} -- [1] = "player", then pet, group members and their pets
local plates = {} -- active nameplate unit tokens
local seen = {} -- guid -> unit token, rebuilt every refresh

local active = false -- true while the player is in combat
local pending = false -- an event asked for a refresh
local elapsed = 0
local seq = 0
local lastWatch = 0

local driver = CreateFrame("Frame")
driver:Hide()

---------------------------------------------------------------------------
-- Group roster
---------------------------------------------------------------------------

local function BuildRoster()
	wipe(roster)
	roster[1] = "player"
	roster[2] = "pet"
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			local unit = "raid" .. i
			if not UnitIsUnit(unit, "player") then
				roster[#roster + 1] = unit
				roster[#roster + 1] = "raidpet" .. i
			end
		end
	else
		for i = 1, GetNumSubgroupMembers() do
			roster[#roster + 1] = "party" .. i
			roster[#roster + 1] = "partypet" .. i
		end
	end
end

---------------------------------------------------------------------------
-- Mob updates
---------------------------------------------------------------------------

local changed -- set by Set() during a refresh

local function Set(mob, key, value)
	if mob[key] ~= value then
		mob[key] = value
		changed = true
	end
end

-- Same as Set, for values that may be secret (those can't be compared, so always store).
local function SetAny(mob, key, value)
	if issecretvalue(value) or issecretvalue(mob[key]) then
		mob[key] = value
		changed = true
	else
		Set(mob, key, value)
	end
end

-- Returns v if addon code may test it, nil if the game hides it.
local function Plain(v)
	if issecretvalue(v) then
		return nil
	end
	return v
end

local function AllPlain(...)
	for i = 1, select("#", ...) do
		if issecretvalue((select(i, ...))) then
			return false
		end
	end
	return true
end

-- A boolean API result that may be secret: returns `ifHidden` when the game hides it.
local function IsTrue(v, ifHidden)
	if issecretvalue(v) then
		return ifHidden or false
	end
	return v and true or false
end
Threat.IsTrue = IsTrue

-- Table key for a mob unit: its GUID, or "plate:nameplateN" when the game hides the GUID (as
-- in dungeons). A non-nameplate unit with a hidden GUID is matched to its nameplate; nil if
-- there's none.
local PLATE_PREFIX, BOSS_PREFIX, LOST_PREFIX = "plate:", "boss:", "lost:"
local lostCount = 0 -- mobs that lost their nameplate in combat get keys lost:1, lost:2, ...
local BOSS_LIST, BOSS_UNITS = {}, {}
for i = 1, 5 do
	BOSS_LIST[i] = "boss" .. i
	BOSS_UNITS["boss" .. i] = true
end
function Threat:KeyFor(unit)
	if not unit or not UnitExists(unit) then
		return nil
	end
	local guid = UnitGUID(unit)
	if guid ~= nil and not issecretvalue(guid) then
		return guid
	end
	if plates[unit] then
		return PLATE_PREFIX .. unit
	end
	for plate in pairs(plates) do
		if IsTrue(UnitIsUnit(unit, plate)) then
			return PLATE_PREFIX .. plate
		end
	end
	-- Bosses often have no nameplate on screen; boss1-5 tokens are stable during an encounter.
	if BOSS_UNITS[unit] then
		return BOSS_PREFIX .. unit
	end
	for _, boss in ipairs(BOSS_LIST) do
		if UnitExists(boss) and IsTrue(UnitIsUnit(unit, boss)) then
			return BOSS_PREFIX .. boss
		end
	end
	return nil
end

local function RemoveMob(guid)
	if mobs[guid] then
		mobs[guid] = nil
		changed = true
	end
end

-- True if a group member is a tank: they picked the Tank role, or the raid leader made them
-- Main Tank. Hidden values count as "not a tank".
local UnitGroupRolesAssigned, GetPartyAssignment = UnitGroupRolesAssigned, GetPartyAssignment
local function IsTank(unit)
	local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
	if not issecretvalue(role) and role == "TANK" then
		return true
	end
	return GetPartyAssignment ~= nil and IsTrue(GetPartyAssignment("MAINTANK", unit))
end
Threat.IsTank = IsTank

-- A plate-keyed mob whose nameplate came back (often under a new nameplateN token): the
-- record it left behind, matched by name, or the only one left when names are hidden.
local function FindLost(unit)
	local name = Plain(UnitName(unit))
	local match, count = nil, 0
	for key, mob in pairs(mobs) do
		if key:sub(1, #LOST_PREFIX) == LOST_PREFIX then
			count = count + 1
			local lostName = Plain(mob.name)
			if name and lostName == name then
				return mob
			end
			match = mob
		end
	end
	return count == 1 and not name and match or nil
end

-- Reads the threat table of one mob unit. Returns false if nobody in the group is on it.
local function UpdateMob(guid, unit, now)
	-- Who holds aggro: UnitThreatSituation status 2 or 3 means the mob is attacking that unit.
	local pRawStatus = UnitThreatSituation("player", unit)
	local pStatus = Plain(pRawStatus)
	local _, pDetailStatus, pScaled, _, pValue = UnitDetailedThreatSituation("player", unit)
	-- A nil check is allowed even on a secret value.
	local onList = pStatus ~= nil or pDetailStatus ~= nil
	local exact = pValue ~= nil and AllPlain(pDetailStatus, pScaled, pValue)
	local playerThreat = exact and pValue or 0

	local holder = pStatus and pStatus >= 2 and "player" or nil
	-- Set when the game hides some status: then "nobody in the group has aggro" can't be known.
	local statusHidden = pRawStatus ~= nil and pStatus == nil
	local statusKnown = pStatus ~= nil -- at least one plain status was read
	local topUnit, topValue = nil, 0
	local rank = 1
	for i = 2, #roster do
		local member = roster[i]
		if UnitExists(member) then
			local rawStatus = UnitThreatSituation(member, unit)
			local status = Plain(rawStatus)
			if rawStatus ~= nil and status == nil then
				statusHidden = true
			end
			if status then
				onList = true
				statusKnown = true
				if status >= 2 and not holder then
					holder = member
				end
			end
			if exact then
				local _, mStatus, _, _, value = UnitDetailedThreatSituation(member, unit)
				if not AllPlain(mStatus, value) then
					exact = false
				elseif mStatus ~= nil then
					onList = true
					value = value or 0
					if value > topValue then
						topUnit, topValue = member, value
					end
					if value > playerThreat then
						rank = rank + 1
					end
				end
			end
		end
	end
	if not onList then
		return false
	end

	local mob = mobs[guid]
	if not mob and guid:sub(1, #PLATE_PREFIX) == PLATE_PREFIX then
		mob = FindLost(unit)
		if mob then
			mobs[mob.guid] = nil
			mob.prevKey, mob.guid = mob.guid, guid
			mobs[guid] = mob
			changed = true
		end
	end
	if not mob then
		seq = seq + 1
		mob = { guid = guid, seq = seq }
		mobs[guid] = mob
		changed = true
	end

	local name = UnitName(unit)
	if name == nil then
		name = mob.name or "?"
	end
	SetAny(mob, "name", name)
	Set(mob, "unit", unit)
	Set(mob, "nameplate", plates[unit] and unit or nil)
	Set(mob, "visible", true)
	mob.lastSeen = now

	Set(mob, "playerStatus", pStatus)
	Set(mob, "playerTanking", holder == "player")
	SetAny(mob, "playerScaledPct", pScaled)
	Set(mob, "exact", exact)

	local leadPct
	if exact then
		local denom = max(playerThreat, topValue)
		leadPct = denom > 0 and (playerThreat - topValue) / denom * 100 or 0
		Set(mob, "playerThreat", playerThreat)
		Set(mob, "playerRank", rank)
		Set(mob, "topOtherUnit", topUnit)
		Set(mob, "topOtherName", topUnit and UnitName(topUnit) or nil)
		Set(mob, "topOtherThreat", topValue)
		Set(mob, "leadRaw", playerThreat - topValue)
	else
		Set(mob, "playerThreat", nil)
		Set(mob, "playerRank", nil)
		Set(mob, "topOtherUnit", nil)
		Set(mob, "topOtherName", nil)
		Set(mob, "topOtherThreat", nil)
		Set(mob, "leadRaw", nil)
	end
	Set(mob, "leadPct", leadPct)

	local state
	local holderIsTank = holder ~= nil and holder ~= "player" and IsTank(holder)
	local outsiderName
	if holder == "player" then
		local warn = Threat.db and Threat.db.warnThreshold or 20
		if pStatus == 2 or (leadPct and leadPct < warn) then
			state = "close" -- tanking, but someone is at or above your threat
		else
			state = "held"
		end
	elseif holder then
		state = holderIsTank and "tanked" or "lost"
	elseif statusKnown and not statusHidden then
		-- Every status is known and nobody in the group has aggro: someone outside the group
		-- (another raid at a world boss, an escort NPC) is tanking it.
		state = "outside"
		local mobTarget = unit .. "target"
		if UnitExists(mobTarget) then
			outsiderName = UnitName(mobTarget)
		end
	else
		state = "unknown" -- the client hides the status
	end
	Set(mob, "state", state)

	Set(mob, "aggroUnit", holder)
	if holder then
		SetAny(mob, "aggroName", UnitName(holder))
	else
		SetAny(mob, "aggroName", outsiderName)
	end
	Set(mob, "aggroClass", holder and Plain(select(2, UnitClass(holder))) or nil)
	Set(mob, "aggroIsPlayer", holder == "player")
	Set(mob, "aggroIsTank", holderIsTank)
	return true
end

-- A unit with a hidden GUID and no nameplate (e.g. your target, out of nameplate range while it
-- chases a healer) can still be read: if it is a mob that lost its nameplate, its lost: record
-- is updated from this unit so its colour stays live.
local function LostKeyFor(unit)
	if not UnitExists(unit) or IsTrue(UnitIsPlayer(unit)) or IsTrue(UnitIsDead(unit))
		or not IsTrue(UnitCanAttack("player", unit), true) then
		return nil
	end
	local mob = FindLost(unit)
	return mob and mob.guid or nil
end

local function Consider(unit, now)
	-- nil: hidden GUID, no nameplate and no lost record, so the mob can't be keyed
	local guid = Threat:KeyFor(unit) or LostKeyFor(unit)
	if not guid or seen[guid] then
		return
	end
	seen[guid] = unit

	if IsTrue(UnitIsPlayer(unit)) or not IsTrue(UnitCanAttack("player", unit), true) then
		return
	end
	-- Hidden combat flag: let the threat status decide.
	if IsTrue(UnitIsDead(unit)) or not IsTrue(UnitAffectingCombat(unit), true) or not UpdateMob(guid, unit, now) then
		RemoveMob(guid)
	end
end

---------------------------------------------------------------------------
-- Sorting
---------------------------------------------------------------------------

-- Higher key = safer for the tank. The state sets the band (lost < unknown < close < held);
-- the exact lead, when the client gives one, orders mobs inside a band.
local STATE_BASE = { lost = -1000, unknown = -600, close = -300, held = 0 }
-- Mobs another tank (or someone outside the group) holds need nothing from you: they always
-- sort below your own mobs, whichever sort order is chosen.
local OTHERS = { tanked = 1, outside = 2 }

local function SortKey(mob)
	return (STATE_BASE[mob.state] or -600) + (mob.leadPct or 0)
end

local function OthersRank(mob)
	return OTHERS[mob.state] or 0
end

local function LowestFirst(a, b)
	local ra, rb = OthersRank(a), OthersRank(b)
	if ra ~= rb then
		return ra < rb
	end
	if a.sortKey ~= b.sortKey then
		return a.sortKey < b.sortKey
	end
	return a.seq < b.seq
end

local function HighestFirst(a, b)
	local ra, rb = OthersRank(a), OthersRank(b)
	if ra ~= rb then
		return ra < rb
	end
	if a.sortKey ~= b.sortKey then
		return a.sortKey > b.sortKey
	end
	return a.seq < b.seq
end

local function BuildSorted()
	wipe(sorted)
	for _, mob in pairs(mobs) do
		mob.sortKey = SortKey(mob)
		sorted[#sorted + 1] = mob
	end
	local order = Threat.db and Threat.db.sortOrder
	sort(sorted, order == "highestFirst" and HighestFirst or LowestFirst)

	local listChanged = #sorted ~= #prevOrder
	for i, mob in ipairs(sorted) do
		if prevOrder[i] ~= mob.guid then
			listChanged = true
			prevOrder[i] = mob.guid
		end
	end
	for i = #sorted + 1, #prevOrder do
		prevOrder[i] = nil
	end
	return listChanged
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------

function Threat:Refresh()
	if not active then
		return
	end
	local now = GetTime()
	wipe(seen)

	-- Nameplates first, so a mob's unit token is its nameplate whenever it has one.
	for unit in pairs(plates) do
		Consider(unit, now)
	end
	for _, boss in ipairs(BOSS_LIST) do
		Consider(boss, now)
	end
	Consider("target", now)
	Consider("focus", now)
	Consider("mouseover", now)
	for i = 2, #roster do
		Consider(roster[i] .. "target", now)
	end

	-- Mobs no unit token can see right now keep their last values until they go stale.
	for guid, mob in pairs(mobs) do
		if not seen[guid] then
			if now - mob.lastSeen > STALE_TIMEOUT then
				RemoveMob(guid)
			else
				Set(mob, "visible", false)
				Set(mob, "unit", nil)
				Set(mob, "nameplate", nil)
			end
		end
	end

	local listChanged = BuildSorted()
	if changed or listChanged then
		changed = false
		self:SendMessage(self.MESSAGE, sorted, listChanged)
	end

	if self.watch and now - lastWatch >= WATCH_INTERVAL then
		lastWatch = now
		self:PrintMobs()
	end
end

function Threat:RequestRefresh()
	if active then
		pending = true
	end
end

driver:SetScript("OnUpdate", function(_, dt)
	elapsed = elapsed + dt
	if elapsed >= UPDATE_INTERVAL or (pending and elapsed >= EVENT_DELAY) then
		elapsed = 0
		pending = false
		Threat:Refresh()
	end
end)

function Threat:GetMobs()
	return sorted
end

---------------------------------------------------------------------------
-- Combat state
---------------------------------------------------------------------------

-- Safe to call more than once per fight (the bars call it at the pull).
function Threat:StartTracking()
	if active then
		return
	end
	active = true
	seq = 0
	changed = true -- the first refresh always notifies, so the bars redraw in combat even with no mobs
	BuildRoster()
	elapsed = UPDATE_INTERVAL -- refresh on the next frame
	driver:Show()
end

function Threat:StopTracking()
	local hadMobs = #sorted > 0
	active = false
	pending = false
	driver:Hide()
	wipe(mobs)
	wipe(sorted)
	wipe(prevOrder)
	changed = false
	if hadMobs then
		self:SendMessage(self.MESSAGE, sorted, true)
	end
end

function Threat:PLAYER_REGEN_DISABLED()
	self:StartTracking()
end

function Threat:PLAYER_REGEN_ENABLED()
	self:StopTracking()
end

function Threat:GROUP_ROSTER_UPDATE()
	BuildRoster()
	self:RequestRefresh()
end

function Threat:NAME_PLATE_UNIT_ADDED(_, unit)
	plates[unit] = true
	self:RequestRefresh()
end

function Threat:NAME_PLATE_UNIT_REMOVED(_, unit)
	plates[unit] = nil
	-- A plate-keyed mob can't be followed by this token any more (it gets reused). Nameplates
	-- also vanish when a tall mob's plate leaves the top of the screen (low ceilings), so in
	-- combat the record stays under a lost: key with its last values until it goes stale, and
	-- is picked up again when its nameplate comes back.
	local key = PLATE_PREFIX .. unit
	local mob = mobs[key]
	if mob then
		mobs[key] = nil
		changed = true
		if active and not IsTrue(UnitIsDead(unit)) then
			lostCount = lostCount + 1
			mob.prevKey, mob.guid = mob.guid, LOST_PREFIX .. lostCount
			mob.visible, mob.unit, mob.nameplate = false, nil, nil
			mobs[mob.guid] = mob
		end
	end
	self:RequestRefresh()
end


---------------------------------------------------------------------------
-- Enable / disable
---------------------------------------------------------------------------

-- Registers an event only if this client knows it (unknown events raise an error).
local probe = CreateFrame("Frame")
local function IsEventValid(event)
	local ok = pcall(probe.RegisterEvent, probe, event)
	probe:UnregisterAllEvents()
	return ok
end

function Threat:SafeRegister(event, method)
	if IsEventValid(event) then
		self:RegisterEvent(event, method)
	end
end

function Threat:OnEnable()
	self.db = FT.db.profile.threat

	wipe(plates)
	for i = 1, MAX_NAMEPLATES do
		local unit = "nameplate" .. i
		if UnitExists(unit) then
			plates[unit] = true
		end
	end

	self:SafeRegister("PLAYER_REGEN_DISABLED")
	self:SafeRegister("PLAYER_REGEN_ENABLED")
	self:SafeRegister("GROUP_ROSTER_UPDATE")
	self:SafeRegister("UNIT_PET", "GROUP_ROSTER_UPDATE")
	self:SafeRegister("NAME_PLATE_UNIT_ADDED")
	self:SafeRegister("NAME_PLATE_UNIT_REMOVED")
	-- No COMBAT_LOG_EVENT_UNFILTERED: Forever forbids addons from registering it (the attempt
	-- raises ADDON_ACTION_FORBIDDEN, which pcall can't catch). Dead mobs drop out through
	-- UnitIsDead and the stale timeout instead.
	for _, event in ipairs({
		"UNIT_THREAT_LIST_UPDATE",
		"UNIT_THREAT_SITUATION_UPDATE",
		"PLAYER_TARGET_CHANGED",
		"PLAYER_FOCUS_CHANGED",
		"UPDATE_MOUSEOVER_UNIT",
		"UNIT_TARGET",
	}) do
		self:SafeRegister(event, "RequestRefresh")
	end

	if InCombatLockdown() then
		self:StartTracking()
	end
end

function Threat:OnDisable()
	-- AceEvent unregisters this module's events on disable.
	self:StopTracking()
	self.watch = false
end

function Threat:IsTracking()
	return active
end

function Threat:ApplySettings()
	self.db = FT.db.profile.threat
	if active then
		self:RequestRefresh() -- re-sort with a new sort order
	end
	local bars = self:GetModule("Bars", true)
	if bars and bars:IsEnabled() then
		bars:ApplySettings()
	end
	local tbl = self:GetModule("Table", true)
	if tbl and tbl:IsEnabled() then
		tbl:ApplySettings()
	end
end

---------------------------------------------------------------------------
-- /ft threat (debug output until the bars exist)
---------------------------------------------------------------------------

local STATE_TEXT = { held = "holding", close = "losing it", lost = "lost", unknown = "unknown", tanked = "other tank", outside = "outside group" }

-- print() a line that may contain secret values; falls back to `fallback` if the game refuses.
local function SafePrint(fallback, fmt, ...)
	local ok, line = pcall(format, fmt, ...)
	if not ok or not pcall(print, line) then
		print(fallback)
	end
end

function Threat:PrintMobs()
	if #sorted == 0 then
		FT:Print(active and "Threat: no mobs tracked." or "Threat: not in combat.")
		return
	end
	FT:Print(format("Threat: %d mob(s)%s", #sorted, sorted[1].exact and "" or " (exact numbers hidden by the game)"))
	for i, mob in ipairs(sorted) do
		-- aggroName may be secret: no boolean tests on it, and format it inside a pcall
		local aggro = "nobody in group"
		if mob.aggroIsPlayer then
			aggro = "you"
		elseif mob.aggroName ~= nil then
			aggro = mob.aggroName
		end
		local ok, info = pcall(format, "%s%s  status %s  aggro: %s",
			STATE_TEXT[mob.state] or "?",
			mob.visible and "" or " (unseen)",
			mob.playerStatus or "-",
			aggro)
		if not ok then
			info = format("%s  status %s  aggro: (hidden)", STATE_TEXT[mob.state] or "?", mob.playerStatus or "-")
		end
		if mob.exact then
			info = info .. format("  rank #%d  you %.0f%% (%.0f)  lead %+.0f%% (%+.0f) vs %s",
				mob.playerRank,
				mob.playerScaledPct or 0,
				mob.playerThreat / 100,
				mob.leadPct,
				mob.leadRaw / 100,
				mob.topOtherName or "-")
		end
		SafePrint(format("  %d. (hidden name)  %s", i, info), "  %d. %s  %s", i, mob.name, info)
	end
end

function Threat:SlashCommand(arg)
	if not self:IsEnabled() then
		return FT:Print("Threat module is disabled. /ft toggle threat to enable it.")
	end
	if arg == "click" then
		local bars = self:GetModule("Bars", true)
		return bars and bars:DebugClicks()
	end
	if arg == "probe" then
		-- What the game hands out for the current target (plain, hidden or nil).
		local function Show(v)
			if v == nil then
				return "nil"
			end
			return issecretvalue(v) and "hidden" or tostring(v)
		end
		local unit = "target"
		if not UnitExists(unit) then
			return FT:Print("Probe: target a mob first.")
		end
		local _, dStatus, dPct = UnitDetailedThreatSituation("player", unit)
		FT:Print(format("Probe: tracking %s, nameplates %d, key %s", tostring(active), (function()
			local n = 0
			for _ in pairs(plates) do
				n = n + 1
			end
			return n
		end)(), tostring(self:KeyFor(unit))))
		print(format("  GUID %s | can attack %s | in combat %s | dead %s",
			Show(UnitGUID(unit)), Show(UnitCanAttack("player", unit)), Show(UnitAffectingCombat(unit)), Show(UnitIsDead(unit))))
		print(format("  threat status %s | detailed status %s | pct %s | boss encounter %s | boss1 %s",
			Show(UnitThreatSituation("player", unit)), Show(dStatus), Show(dPct),
			Show(IsEncounterInProgress and IsEncounterInProgress()), Show(UnitExists("boss1"))))
		return
	end
	if arg == "watch" then
		self.watch = not self.watch
		lastWatch = 0
		return FT:Print("Threat watch " .. (self.watch and "on (prints every 2s in combat)." or "off."))
	end
	self:PrintMobs()
end

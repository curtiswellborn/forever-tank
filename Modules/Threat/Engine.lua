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
-- Mob record fields:
--   guid, name, seq (join order this fight), unit (best unit token now, nil if unseen),
--   nameplate (nameplate token or nil), visible, lastSeen,
--   playerTanking, playerStatus, playerScaledPct, playerRawPct, playerThreat, playerRank,
--   topOtherUnit, topOtherName, topOtherThreat   (highest non-player group member or pet),
--   leadRaw, leadPct      (+ = player ahead, - = player behind; % of the larger of the two),
--   aggroUnit, aggroName, aggroClass, aggroIsPlayer   (aggroUnit nil if nobody in the group),
--   sortKey
-- Threat values are as the API returns them (Classic clients scale them by 100).

local _, ns = ...
local FT = ns.FT

local Threat = FT:NewModule("Threat", "AceEvent-3.0")
ns.Threat = Threat

Threat.MESSAGE = "ForeverTank_ThreatUpdated"

local UPDATE_INTERVAL = 0.2 -- throttled refresh while in combat
local EVENT_DELAY = 0.05 -- minimum gap for event-driven refreshes
local STALE_TIMEOUT = 10 -- drop a mob no unit token has seen for this many seconds
local WATCH_INTERVAL = 2 -- /ft threat watch print interval
local MAX_NAMEPLATES = 40

local CreateFrame, GetTime, wipe, pairs, ipairs, sort, max = CreateFrame, GetTime, wipe, pairs, ipairs, table.sort, math.max
local format, pcall, print, select = string.format, pcall, print, select
local UnitGUID, UnitExists, UnitName, UnitClass, UnitIsUnit = UnitGUID, UnitExists, UnitName, UnitClass, UnitIsUnit
local UnitCanAttack, UnitIsPlayer, UnitIsDead, UnitAffectingCombat = UnitCanAttack, UnitIsPlayer, UnitIsDead, UnitAffectingCombat
local UnitDetailedThreatSituation = UnitDetailedThreatSituation
local IsInRaid, GetNumGroupMembers, GetNumSubgroupMembers = IsInRaid, GetNumGroupMembers, GetNumSubgroupMembers
local InCombatLockdown, CombatLogGetCurrentEventInfo = InCombatLockdown, CombatLogGetCurrentEventInfo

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

local function RemoveMob(guid)
	if mobs[guid] then
		mobs[guid] = nil
		changed = true
	end
end

-- Reads the threat table of one mob unit. Returns false if nobody in the group is on it.
local function UpdateMob(guid, unit, now)
	local pTank, pStatus, pScaled, pRaw, pValue = UnitDetailedThreatSituation("player", unit)
	local onList = pStatus ~= nil
	local playerThreat = pValue or 0

	local holder = pTank and "player" or nil
	local topUnit, topValue = nil, 0
	local rank = 1
	for i = 2, #roster do
		local member = roster[i]
		if UnitExists(member) then
			local tank, status, _, _, value = UnitDetailedThreatSituation(member, unit)
			if status ~= nil then
				onList = true
				value = value or 0
				if tank then
					holder = member
				end
				if value > topValue then
					topUnit, topValue = member, value
				end
				if value > playerThreat then
					rank = rank + 1
				end
			end
		end
	end
	if not onList then
		return false
	end

	local mob = mobs[guid]
	if not mob then
		seq = seq + 1
		mob = { guid = guid, seq = seq }
		mobs[guid] = mob
		changed = true
	end

	Set(mob, "name", UnitName(unit) or mob.name or "?")
	Set(mob, "unit", unit)
	Set(mob, "nameplate", plates[unit] and unit or nil)
	Set(mob, "visible", true)
	mob.lastSeen = now

	Set(mob, "playerTanking", pTank and true or false)
	Set(mob, "playerStatus", pStatus)
	Set(mob, "playerScaledPct", pScaled or 0)
	Set(mob, "playerRawPct", pRaw or 0)
	Set(mob, "playerThreat", playerThreat)
	Set(mob, "playerRank", rank)

	Set(mob, "topOtherUnit", topUnit)
	Set(mob, "topOtherName", topUnit and UnitName(topUnit) or nil)
	Set(mob, "topOtherThreat", topValue)

	local denom = max(playerThreat, topValue)
	Set(mob, "leadRaw", playerThreat - topValue)
	Set(mob, "leadPct", denom > 0 and (playerThreat - topValue) / denom * 100 or 0)

	Set(mob, "aggroUnit", holder)
	Set(mob, "aggroName", holder and UnitName(holder) or nil)
	Set(mob, "aggroClass", holder and select(2, UnitClass(holder)) or nil)
	Set(mob, "aggroIsPlayer", holder == "player")
	return true
end

local function Consider(unit, now)
	local guid = UnitGUID(unit)
	if not guid or seen[guid] then
		return
	end
	seen[guid] = unit

	if UnitIsPlayer(unit) or not UnitCanAttack("player", unit) then
		return
	end
	if UnitIsDead(unit) or not UnitAffectingCombat(unit) or not UpdateMob(guid, unit, now) then
		RemoveMob(guid)
	end
end

---------------------------------------------------------------------------
-- Sorting
---------------------------------------------------------------------------

-- Higher key = safer for the tank. Mobs the player doesn't hold always rank below held ones.
local function SortKey(mob)
	if mob.aggroIsPlayer then
		return mob.leadPct
	end
	return mob.leadPct - 1000
end

local function LowestFirst(a, b)
	if a.sortKey ~= b.sortKey then
		return a.sortKey < b.sortKey
	end
	return a.seq < b.seq
end

local function HighestFirst(a, b)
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
	self:RequestRefresh()
end

function Threat:COMBAT_LOG_EVENT_UNFILTERED()
	if not active then
		return
	end
	local _, subEvent, _, _, _, _, _, destGUID = CombatLogGetCurrentEventInfo()
	if (subEvent == "UNIT_DIED" or subEvent == "UNIT_DESTROYED" or subEvent == "PARTY_KILL") and mobs[destGUID] then
		RemoveMob(destGUID)
		pending = true
	end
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
	self:SafeRegister("COMBAT_LOG_EVENT_UNFILTERED")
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
end

---------------------------------------------------------------------------
-- /ft threat (debug output until the bars exist)
---------------------------------------------------------------------------

local function Pct(v)
	return format("%+.0f%%", v or 0)
end

function Threat:PrintMobs()
	if #sorted == 0 then
		FT:Print(active and "Threat: no mobs tracked." or "Threat: not in combat.")
		return
	end
	FT:Print(format("Threat: %d mob(s)", #sorted))
	for i, mob in ipairs(sorted) do
		local aggro = mob.aggroIsPlayer and "you" or mob.aggroName or "nobody in group"
		print(format(
			"  %d. %s%s  rank #%d  you %.0f%% (%.0f)  lead %s (%+.0f) vs %s  aggro: %s",
			i,
			mob.name,
			mob.visible and "" or " (unseen)",
			mob.playerRank,
			mob.playerScaledPct,
			mob.playerThreat / 100,
			Pct(mob.leadPct),
			mob.leadRaw / 100,
			mob.topOtherName or "-",
			aggro
		))
	end
end

function Threat:SlashCommand(arg)
	if not self:IsEnabled() then
		return FT:Print("Threat module is disabled. /ft toggle threat to enable it.")
	end
	if arg == "watch" then
		self.watch = not self.watch
		lastWatch = 0
		return FT:Print("Threat watch " .. (self.watch and "on (prints every 2s in combat)." or "off."))
	end
	self:PrintMobs()
end

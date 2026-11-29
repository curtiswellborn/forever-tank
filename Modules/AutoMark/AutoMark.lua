-- ForeverTank - Auto-marker
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Puts the chosen raid marker on the player's target, only while the player is in combat:
-- at the pull and on every target change during combat. Retargeting before the pull never
-- marks anything.
-- Modes: "whenFree" marks only if no living hostile mob carries the marker (taunt-swaps don't
-- move the kill marker); "follow" moves the marker to every new target.
-- When marking isn't allowed it does nothing, silently (set autoMark.debug for reasons).

local _, ns = ...
local FT = ns.FT

local AutoMark = FT:NewModule("AutoMark", "AceEvent-3.0")

local UnitGUID, UnitExists, UnitCanAttack, UnitIsPlayer, UnitIsDead, UnitIsUnit = UnitGUID, UnitExists, UnitCanAttack, UnitIsPlayer, UnitIsDead, UnitIsUnit
local UnitClassification, UnitCreatureType, GetRaidTargetIndex, SetRaidTarget = UnitClassification, UnitCreatureType, GetRaidTargetIndex, SetRaidTarget
local IsInGroup, IsInRaid, UnitIsGroupLeader, UnitIsGroupAssistant = IsInGroup, IsInRaid, UnitIsGroupLeader, UnitIsGroupAssistant
local GetNumGroupMembers, GetNumSubgroupMembers = GetNumGroupMembers, GetNumSubgroupMembers

local issecretvalue = issecretvalue or function()
	return false
end

local MAX_NAMEPLATES = 40

local db
local inCombat = false -- own flag: InCombatLockdown() is still false during PLAYER_REGEN_DISABLED
-- On Forever, GetRaidTargetIndex is a secret value in combat: addon code can only tell whether a
-- unit has some marker (a nil check), not which one. So the module remembers the mob it marked.
local markedGUID

local function PlainGUID(unit)
	local guid = UnitGUID(unit)
	if issecretvalue(guid) then
		return nil
	end
	return guid
end

local function Debug(...)
	FT:Debug("autoMark", ...)
end

local function CanMark()
	-- Forever forbids SetRaidTarget from addon code (ADDON_ACTION_FORBIDDEN), and a forbidden
	-- call can break other secure actions, such as using bag items, until a reload.
	if FT.isForever then
		return false, "the game doesn't let addons set markers on Forever"
	end
	if db.groupOnly and not IsInGroup() then
		return false, "not in a group"
	end
	if IsInRaid() and not (UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")) then
		return false, "raid needs leader or assist"
	end
	return true
end

local function IsMarkableTarget()
	local unit = "target"
	if not UnitExists(unit) then
		return false, "no target"
	end
	if not UnitCanAttack("player", unit) then
		return false, "target is friendly"
	end
	if UnitIsPlayer(unit) then
		return false, "target is a player"
	end
	if UnitIsDead(unit) then
		return false, "target is dead"
	end
	local class = UnitClassification(unit)
	if issecretvalue(class) then
		class = nil
	end
	local creature = UnitCreatureType(unit) -- can be secret on Forever: then assume not a critter
	if issecretvalue(creature) then
		creature = nil
	end
	if class == "trivial" or class == "minus" or creature == "Critter" then
		return false, "target is a critter or trivial"
	end
	return true
end

-- Every unit token that might show a living hostile mob carrying the marker.
local function ForEachMobUnit(fn)
	for i = 1, MAX_NAMEPLATES do
		if fn("nameplate" .. i) then
			return true
		end
	end
	if fn("focus") or fn("mouseover") or fn("pettarget") then
		return true
	end
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			if fn("raid" .. i .. "target") then
				return true
			end
		end
	else
		for i = 1, GetNumSubgroupMembers() do
			if fn("party" .. i .. "target") then
				return true
			end
		end
	end
	return false
end

-- True if a living hostile mob other than the target carries the marker. When the game hides
-- marker indexes, only the mob this module marked can be recognised.
local function MarkerInUse(marker)
	return ForEachMobUnit(function(unit)
		if not UnitExists(unit) or UnitIsUnit(unit, "target") or not UnitCanAttack("player", unit) or UnitIsDead(unit) then
			return false
		end
		local index = GetRaidTargetIndex(unit)
		if issecretvalue(index) then
			return markedGUID ~= nil and PlainGUID(unit) == markedGUID
		end
		return index == marker
	end)
end

function AutoMark:TryMark()
	if not inCombat then
		return
	end
	local ok, reason = CanMark()
	if not ok then
		return Debug("skip:", reason)
	end
	ok, reason = IsMarkableTarget()
	if not ok then
		return Debug("skip:", reason)
	end

	local marker = db.marker
	-- A nil check works even on a hidden index: any marker on the target means leave it alone
	-- (it's either ours already or someone else's).
	local index = GetRaidTargetIndex("target")
	Debug("target marker:", index == nil and "none" or issecretvalue(index) and "hidden by the game" or tostring(index))
	if index ~= nil then
		return Debug("skip: target already has a marker")
	end
	if db.mode == "whenFree" and MarkerInUse(marker) then
		return Debug("skip: marker is on another living mob")
	end
	SetRaidTarget("target", marker)
	markedGUID = PlainGUID("target")
	Debug("marked target")
end

function AutoMark:PLAYER_REGEN_DISABLED()
	inCombat = true
	markedGUID = nil
	self:TryMark()
end

function AutoMark:PLAYER_REGEN_ENABLED()
	inCombat = false
	markedGUID = nil
end

function AutoMark:PLAYER_TARGET_CHANGED()
	self:TryMark()
end

function AutoMark:ApplySettings()
	db = FT.db.profile.autoMark
end

function AutoMark:OnEnable()
	self:ApplySettings()
	inCombat = InCombatLockdown() or UnitAffectingCombat("player") or false
	self:RegisterEvent("PLAYER_REGEN_DISABLED")
	self:RegisterEvent("PLAYER_REGEN_ENABLED")
	self:RegisterEvent("PLAYER_TARGET_CHANGED")
end

function AutoMark:OnDisable()
	inCombat = false
end

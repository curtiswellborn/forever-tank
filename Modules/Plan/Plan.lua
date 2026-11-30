-- ForeverTank - Raid plan
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Tank assignments (raid marker or label -> tank) and a free-text note that the group leader
-- or an assist shares with every ForeverTank user in the group. The viewer window lives in
-- PlanUI.lua; editing happens in the settings panel (Config/Options.lua).
--
-- Sync: AceComm addon messages on the group channel.
--   PLAN  the whole plan; accepted only from the leader or an assist, and only if newer.
--   REQ   asks for the current plan (sent after joining a group or a /reload in one).
-- Forever blocks addon messages and chat during chat lockdown (boss encounters), so sends
-- made then are queued and go out when it ends.

local _, ns = ...
local FT = ns.FT

local Plan = FT:NewModule("Plan", "AceEvent-3.0", "AceComm-3.0")
ns.Plan = Plan

local AceSerializer = LibStub("AceSerializer-3.0")

local PREFIX = "ForeverTank"
local PROTOCOL = 1
local MAX_ROWS = 8
local MAX_NOTE = 1000
local MAX_TANK = 48
local CHAT_CHUNK = 250
local REQUEST_DELAY = 3 -- seconds after joining a group before asking for the plan
local RETRY_INTERVAL = 5 -- seconds between tries to flush a queued send
local REPLY_INTERVAL = 5 -- answer plan requests at most this often (seconds)

Plan.MAX_ROWS = MAX_ROWS
Plan.MAX_NOTE = MAX_NOTE

local IsInGroup, IsInRaid, UnitIsGroupLeader, UnitIsGroupAssistant = IsInGroup, IsInRaid, UnitIsGroupLeader, UnitIsGroupAssistant
local GetNumGroupMembers, GetNumSubgroupMembers, GetUnitName, UnitName = GetNumGroupMembers, GetNumSubgroupMembers, GetUnitName, UnitName
local GetServerTime, GetTime, C_Timer = GetServerTime, GetTime, C_Timer
local format, type, tostring, max, random = string.format, type, tostring, math.max, math.random

local issecretvalue = issecretvalue or function()
	return false
end

-- Assignment targets: raid markers 1-8 plus a few labels. Keys are what the plan stores.
local TARGET_ORDER = { "m8", "m7", "m6", "m5", "m4", "m3", "m2", "m1", "boss", "adds", "kite" }
local LABELS = { boss = "Boss", adds = "Adds", kite = "Kite" }

local function MarkerIndex(key)
	return type(key) == "string" and tonumber(key:match("^m(%d)$")) or nil
end

-- Display name of a target key ("Skull", "Boss").
function Plan:TargetName(key)
	local index = MarkerIndex(key)
	if index then
		return _G["RAID_TARGET_" .. index] or ("Marker " .. index)
	end
	return LABELS[key]
end

function Plan:TargetIcon(key)
	local index = MarkerIndex(key)
	return index and format("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_%d:0|t", index) or nil
end

function Plan:TargetKeys()
	return TARGET_ORDER
end

local db -- profile.plan (window settings)

-- The current plan (per character, so a received plan survives /reload).
function Plan:Get()
	return FT.db.char.plan
end

function Plan:HasContent()
	local plan = self:Get()
	if plan.note ~= "" then
		return true
	end
	for i = 1, MAX_ROWS do
		local row = plan.rows[i]
		if row and (row.target or (row.tank and row.tank ~= "")) then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Group helpers
---------------------------------------------------------------------------

local function GroupChannel()
	local instance = LE_PARTY_CATEGORY_INSTANCE
	if instance and IsInGroup(instance) then
		return "INSTANCE_CHAT"
	elseif IsInRaid() then
		return "RAID"
	elseif IsInGroup() then
		return "PARTY"
	end
	return nil
end

local function PlainName(name)
	if name == nil or issecretvalue(name) then
		return nil
	end
	return name
end

local function PlayerName()
	return PlainName(UnitName("player")) or ""
end

-- Leader, or assist in a raid. Solo counts as allowed (to draft a plan).
function Plan:CanEdit()
	if not IsInGroup() then
		return true
	end
	return UnitIsGroupLeader("player") or (IsInRaid() and UnitIsGroupAssistant("player")) or false
end

local function ShortName(name)
	return Ambiguate and Ambiguate(name, "none") or (name:match("^[^-]+") or name)
end

-- Group unit token for an addon message sender ("Name" or "Name-Realm").
local function UnitForSender(sender)
	local short = ShortName(sender)
	local raid = IsInRaid()
	local count = raid and GetNumGroupMembers() or GetNumSubgroupMembers()
	local prefix = raid and "raid" or "party"
	for i = 1, count do
		local unit = prefix .. i
		local full = PlainName(GetUnitName(unit, true))
		if full and (full == sender or ShortName(full) == short) then
			return unit
		end
	end
	return nil
end

local function SenderAllowed(sender)
	local unit = UnitForSender(sender)
	if not unit then
		return false
	end
	return UnitIsGroupLeader(unit) or (IsInRaid() and UnitIsGroupAssistant(unit)) or false
end

-- Group members as { name, isTank }, tanks first, for the tank picker in the settings.
function Plan:GroupMembers()
	local list = {}
	local function Add(unit)
		local name = PlainName(UnitName(unit))
		if name then
			local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
			local isTank = not issecretvalue(role) and role == "TANK"
			if not isTank and GetPartyAssignment then
				local mainTank = GetPartyAssignment("MAINTANK", unit)
				isTank = not issecretvalue(mainTank) and mainTank and true or false
			end
			list[#list + 1] = { name = name, isTank = isTank }
		end
	end
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			Add("raid" .. i)
		end
	else
		Add("player")
		for i = 1, GetNumSubgroupMembers() do
			Add("party" .. i)
		end
	end
	table.sort(list, function(a, b)
		if a.isTank ~= b.isTank then
			return a.isTank
		end
		return a.name < b.name
	end)
	return list
end

---------------------------------------------------------------------------
-- Chat lockdown
---------------------------------------------------------------------------

-- True while the game blocks addon messages and chat (boss encounters on Forever).
function Plan:InLockdown()
	local check = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
	if not check then
		return false
	end
	local locked = check()
	if issecretvalue(locked) then
		return true
	end
	return locked and true or false
end

local queuedSend = false -- a PLAN send waits for lockdown to end
local retryTicker

local function StopRetry()
	if retryTicker then
		retryTicker:Cancel()
		retryTicker = nil
	end
end

function Plan:FlushQueue()
	if not queuedSend or self:InLockdown() then
		return
	end
	queuedSend = false
	StopRetry()
	self:Broadcast()
	FT:Print("Raid plan sent to the group (it was waiting for the fight to end).")
end

local function QueueSend()
	queuedSend = true
	if not retryTicker then
		retryTicker = C_Timer.NewTicker(RETRY_INTERVAL, function()
			Plan:FlushQueue()
		end)
	end
end

---------------------------------------------------------------------------
-- Sending and receiving
---------------------------------------------------------------------------

local function Encode(kind, data)
	return AceSerializer:Serialize(PROTOCOL, kind, data)
end

-- Sends the current plan as it is (no new revision).
function Plan:Broadcast()
	local channel = GroupChannel()
	if not channel then
		return false
	end
	if self:InLockdown() then
		QueueSend()
		return false
	end
	local plan = self:Get()
	self:SendCommMessage(PREFIX, Encode("PLAN", {
		rev = plan.rev,
		author = plan.author,
		rows = plan.rows,
		note = plan.note,
	}), channel)
	return true
end

-- Send to group: stamps a new revision, then broadcasts (or queues during lockdown).
function Plan:Send()
	if not IsInGroup() then
		return FT:Print("Join a group to send the raid plan.")
	end
	if not self:CanEdit() then
		return FT:Print("|cffff5555Only the group leader or an assist can send the raid plan.|r")
	end
	local plan = self:Get()
	plan.rev = max(GetServerTime(), (plan.rev or 0) + 1)
	plan.author = PlayerName()
	if self:InLockdown() then
		QueueSend()
		FT:Print("Addon messages are blocked during this fight. The raid plan goes out when it ends.")
	elseif self:Broadcast() then
		FT:Print("Raid plan sent to the group.")
	end
	self:Refresh()
end

local lastPlanAt = 0 -- GetTime() of the last PLAN message seen from someone else

-- Answers plan requests at most once every REPLY_INTERVAL seconds: when a raid forms, many
-- players ask at once, and one send reaches them all.
local lastReplyAt, replyPending = -REPLY_INTERVAL, false

local function SendReply()
	replyPending = false
	lastReplyAt = GetTime()
	Plan:Broadcast()
end

local function ReplyToRequest()
	if replyPending then
		return -- a reply is already scheduled and will cover this request
	end
	local wait = lastReplyAt + REPLY_INTERVAL - GetTime()
	if wait <= 0 then
		SendReply()
	else
		replyPending = true
		C_Timer.After(wait, SendReply)
	end
end

function Plan:Request()
	local channel = GroupChannel()
	if channel and not self:InLockdown() then
		self:SendCommMessage(PREFIX, Encode("REQ", true), channel)
	end
end

local function CleanText(value, maxLen)
	if type(value) ~= "string" then
		return ""
	end
	return value:sub(1, maxLen)
end

-- Builds a clean plan from received data, or nil if it's malformed.
local function CleanPlan(data)
	if type(data) ~= "table" or type(data.rev) ~= "number" or type(data.rows) ~= "table" then
		return nil
	end
	local rows = {}
	for i = 1, MAX_ROWS do
		local row = data.rows[i]
		if type(row) == "table" then
			local target = (MarkerIndex(row.target) or LABELS[row.target]) and row.target or nil
			rows[i] = { target = target, tank = CleanText(row.tank, MAX_TANK) }
		end
	end
	return {
		rev = data.rev,
		author = CleanText(data.author, MAX_TANK),
		rows = rows,
		note = CleanText(data.note, MAX_NOTE),
	}
end

function Plan:OnCommReceived(prefix, message, _, sender)
	if prefix ~= PREFIX or type(sender) ~= "string" then
		return
	end
	if ShortName(sender) == PlayerName() then
		return -- our own message echoed back
	end
	local ok, version, kind, data = AceSerializer:Deserialize(message)
	if not ok or version ~= PROTOCOL then
		return -- malformed, or a newer ForeverTank speaking a protocol we don't know
	end

	if kind == "REQ" then
		local plan = self:Get()
		if (plan.rev or 0) == 0 or not self:CanEdit() then
			return
		end
		if UnitIsGroupLeader("player") then
			ReplyToRequest()
		else
			-- An assist answers only if nobody else (the leader) did in the meantime.
			local asked = GetTime()
			C_Timer.After(1 + random() * 2, function()
				if lastPlanAt < asked then
					ReplyToRequest()
				end
			end)
		end
		return
	end

	if kind == "PLAN" then
		lastPlanAt = GetTime()
		if not SenderAllowed(sender) then
			return FT:Debug("plan", "ignored a plan from", sender, "(not leader or assist)")
		end
		local incoming = CleanPlan(data)
		local plan = self:Get()
		if not incoming or incoming.rev <= (plan.rev or 0) then
			return
		end
		plan.rev = incoming.rev
		plan.author = incoming.author ~= "" and incoming.author or ShortName(sender)
		plan.rows = incoming.rows
		plan.note = incoming.note
		FT:Print(format("Raid plan updated by %s. /ft plan shows it.", plan.author))
		if db.openOnReceive then
			self:ShowWindow(true)
		end
		self:Refresh()
	end
end

---------------------------------------------------------------------------
-- Post to chat (for players without ForeverTank)
---------------------------------------------------------------------------

-- Splits text into chat-sized pieces, preferring to break at spaces.
local function Chunks(text, size)
	local pieces = {}
	for line in (text .. "\n"):gmatch("(.-)\r?\n") do
		while #line > size do
			local cut = line:sub(1, size):match("^.*() ") or (size + 1)
			if cut <= 1 then
				cut = size + 1
			end
			pieces[#pieces + 1] = line:sub(1, cut - 1)
			line = line:sub(cut):gsub("^ +", "")
		end
		if line:match("%S") then
			pieces[#pieces + 1] = line
		end
	end
	return pieces
end

function Plan:ChatLines()
	local plan = self:Get()
	local lines = {}
	for i = 1, MAX_ROWS do
		local row = plan.rows[i]
		if row and row.target and row.tank ~= "" then
			local index = MarkerIndex(row.target)
			local icon = index and format("{rt%d} ", index) or ""
			lines[#lines + 1] = format("%s%s: %s", icon, self:TargetName(row.target), row.tank)
		end
	end
	for _, piece in ipairs(Chunks(plan.note or "", CHAT_CHUNK)) do
		lines[#lines + 1] = piece
	end
	return lines
end

function Plan:PostToChat()
	local channel = GroupChannel()
	if not channel then
		return FT:Print("Join a group to post the raid plan in chat.")
	end
	if not self:CanEdit() then
		return FT:Print("|cffff5555Only the group leader or an assist can post the raid plan.|r")
	end
	if self:InLockdown() then
		return FT:Print("|cffff5555Chat is blocked during this fight. Post the plan after it ends.|r")
	end
	local lines = self:ChatLines()
	if #lines == 0 then
		return FT:Print("The raid plan is empty.")
	end
	local send = ChatThrottleLib and function(text)
		ChatThrottleLib:SendChatMessage("NORMAL", PREFIX, text, channel)
	end or function(text)
		SendChatMessage(text, channel)
	end
	send("Raid plan:")
	for _, text in ipairs(lines) do
		send(text)
	end
end

---------------------------------------------------------------------------
-- Editing (called by the settings panel)
---------------------------------------------------------------------------

function Plan:SetRow(i, field, value)
	local plan = self:Get()
	local row = plan.rows[i] or {}
	plan.rows[i] = row
	if field == "target" then
		row.target = value ~= "" and value or nil
	else
		row.tank = CleanText(value, MAX_TANK)
	end
	self:Refresh()
end

function Plan:SetNote(text)
	self:Get().note = CleanText(text, MAX_NOTE)
	self:Refresh()
end

function Plan:Clear()
	local plan = self:Get()
	plan.rows = {}
	plan.note = ""
	self:Refresh()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local wasInGroup = false

function Plan:GROUP_ROSTER_UPDATE()
	local inGroup = IsInGroup()
	if inGroup and not wasInGroup then
		C_Timer.After(REQUEST_DELAY, function()
			if Plan:IsEnabled() then
				Plan:Request()
			end
		end)
	end
	wasInGroup = inGroup
	self:Refresh() -- leader or assist may have changed
end

function Plan:PLAYER_REGEN_DISABLED()
	if db.showAtPull and self:HasContent() then
		self:ShowWindow(true)
	end
end

function Plan:LockdownMayHaveEnded()
	self:FlushQueue()
end

-- Registers an event only if this client knows it (an unknown event raises an error).
local probe = CreateFrame("Frame")
local function EventExists(event)
	local ok = pcall(probe.RegisterEvent, probe, event)
	probe:UnregisterAllEvents()
	return ok
end

function Plan:SlashCommand(arg)
	if arg == "send" then
		return self:Send()
	elseif arg == "post" then
		return self:PostToChat()
	end
	self:ShowWindow(not self:IsWindowShown())
end

function Plan:Refresh()
	self:RefreshWindow()
	local registry = LibStub("AceConfigRegistry-3.0", true)
	if registry then
		registry:NotifyChange("ForeverTank")
	end
end

function Plan:ApplySettings()
	db = FT.db.profile.plan
	self:ApplyWindowSettings()
end

function Plan:OnEnable()
	db = FT.db.profile.plan
	self:RegisterComm(PREFIX)
	self:RegisterEvent("GROUP_ROSTER_UPDATE")
	self:RegisterEvent("PLAYER_REGEN_DISABLED")
	self:RegisterEvent("PLAYER_REGEN_ENABLED", "LockdownMayHaveEnded")
	if EventExists("ENCOUNTER_END") then
		self:RegisterEvent("ENCOUNTER_END", "LockdownMayHaveEnded")
	end
	self:ApplySettings()

	wasInGroup = IsInGroup()
	if wasInGroup then
		C_Timer.After(REQUEST_DELAY, function()
			if Plan:IsEnabled() then
				Plan:Request()
			end
		end)
	end
end

function Plan:OnDisable()
	self:UnregisterAllComm()
	queuedSend = false
	StopRetry()
	self:HideWindowForDisable()
end

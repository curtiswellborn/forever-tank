-- ForeverTank - Threat table
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- A small window with the threat table of your target: you, the other tanks, and anyone whose
-- threat is above the tank's. In a big raid that's the part that matters, so the rest of the
-- group stays out of it.
--
-- In combat on Forever every threat number is secret: it can be drawn (bar length, % text) but
-- not compared, so rows are ordered by the plain status from UnitThreatSituation: whoever has
-- aggro, then tanks, then players above the tank (status 1). When the numbers are plain (out of
-- combat, other clients) the rest is ranked by threat too.
--
-- A plain (non-secure) frame: it can be shown, hidden and resized in combat. Its ticker runs
-- only while it's shown.

local _, ns = ...
local FT = ns.FT
local Threat = ns.Threat

local Table = Threat:NewModule("Table", "AceEvent-3.0")

local Style, Media = FT.Style, FT.Media
local TITLE_H, FOOTER_H = Style.TITLE_H, Style.FOOTER_H
local INSET, MIN_ROW_H, ROW_GAP = 4, 14, 1
local rowHeight = MIN_ROW_H -- grows with the font size, set by StyleRows
local MAX_ROWS = 16
local UPDATE_INTERVAL = 0.5

local format, pcall, sort, wipe, ipairs = string.format, pcall, table.sort, wipe, ipairs
local UnitExists, UnitName, UnitClass, UnitIsUnit = UnitExists, UnitName, UnitClass, UnitIsUnit
local UnitCanAttack, UnitIsDead, UnitIsPlayer = UnitCanAttack, UnitIsDead, UnitIsPlayer
local UnitThreatSituation, UnitDetailedThreatSituation = UnitThreatSituation, UnitDetailedThreatSituation
local issecretvalue = issecretvalue or function()
	return false
end

local COLOR_AGGRO_TANK = { 0.2, 0.75, 0.3 } -- a tank has aggro: fine
local COLOR_TANK = { 0.25, 0.5, 0.95 }
local COLOR_DANGER = { 0.9, 0.2, 0.2 } -- above the tank's threat, or a non-tank has aggro
local COLOR_OTHER = { 0.45, 0.45, 0.5 }

local window, chrome, mobText, message
local rows = {}
local units = {} -- group unit tokens: player, pet, then members and their pets
local entries = {} -- one reusable entry per roster slot
local shown = {} -- entries to draw this update, in order
local ticker
local rosterDirty = true

local function db()
	return FT.db.profile.threat.table
end

local function Plain(v)
	if issecretvalue(v) then
		return nil
	end
	return v
end

local function IsTrue(v)
	return not issecretvalue(v) and v and true or false
end

---------------------------------------------------------------------------
-- Roster
---------------------------------------------------------------------------

local function BuildRoster()
	rosterDirty = false
	wipe(units)
	units[1] = "player"
	units[2] = "pet"
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			local unit = "raid" .. i
			if not UnitIsUnit(unit, "player") then
				units[#units + 1] = unit
				units[#units + 1] = "raidpet" .. i
			end
		end
	else
		for i = 1, GetNumSubgroupMembers() do
			units[#units + 1] = "party" .. i
			units[#units + 1] = "partypet" .. i
		end
	end
	for i = #entries + 1, #units do
		entries[i] = {}
	end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

-- The corner that stays put while rows come and go: the top, or the bottom when growing up.
local function FixedCorner()
	return db().growUp and "BOTTOMLEFT" or "TOPLEFT"
end

-- Pins the window by its fixed corner where it is now, and saves that. The game anchors a dragged
-- window by whatever point is nearest, so its height would otherwise change in both directions.
local function SavePosition()
	local corner = FixedCorner()
	local x = window:GetLeft()
	local y = db().growUp and window:GetBottom() or window:GetTop()
	if not x or not y then
		return
	end
	window:ClearAllPoints()
	window:SetPoint(corner, UIParent, "BOTTOMLEFT", x, y)
	db().position = { corner, "BOTTOMLEFT", x, y }
end

local function CreateRow(i)
	local row = CreateFrame("StatusBar", nil, window)
	row:SetMinMaxValues(0, 100)
	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAllPoints()
	row.bg:SetColorTexture(0.12, 0.12, 0.14, 0.9)
	row.name = row:CreateFontString(nil, "OVERLAY")
	row.name:SetPoint("LEFT", 3, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.right = row:CreateFontString(nil, "OVERLAY")
	row.right:SetPoint("RIGHT", -3, 0)
	row.right:SetJustifyH("RIGHT")
	rows[i] = row
	return row
end

local function SetFontSafe(fs, font, size)
	if not fs:SetFont(font, size, "OUTLINE") then
		fs:SetFontObject(GameFontHighlightSmall)
	end
end

-- The threat bars' texture, font and font size (Appearance settings), so the windows match.
local function StyleRows()
	local settings = FT.db.profile.threat
	local texture = Media:Fetch("statusbar", settings.texture)
	local font = Media:Fetch("font", settings.font)
	local size = settings.fontSize or 11
	rowHeight = math.max(MIN_ROW_H, size + 3)
	for i, row in ipairs(rows) do
		row:SetHeight(rowHeight)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", INSET, -(TITLE_H + INSET + (i - 1) * (rowHeight + ROW_GAP)))
		row:SetPoint("RIGHT", -INSET, 0)
		row.name:SetPoint("RIGHT", -size * 4, 0) -- room for "100%" or "aggro"
		row:SetStatusBarTexture(texture)
		SetFontSafe(row.name, font, size)
		SetFontSafe(row.right, font, size)
	end
	SetFontSafe(message, font, size)
end

local function CreateWindow()
	window = CreateFrame("Frame", "ForeverTankThreatTable", UIParent)
	window:SetMovable(true)
	window:SetClampedToScreen(true)
	window:SetFrameStrata("MEDIUM")
	window:SetWidth(200)
	window:Hide() -- frames start shown, and then the first Show wouldn't run OnShow (the ticker)

	chrome = Style:SkinWindow(window, {
		title = "Target threat",
		canMove = function()
			return not db().locked
		end,
		onMoved = SavePosition,
		onLock = function()
			db().locked = not db().locked
			Style:SetLocked(chrome, db().locked)
			LibStub("AceConfigRegistry-3.0"):NotifyChange("ForeverTank")
		end,
	})

	-- The mob's name may be secret, so it gets its own font string (no string joins).
	mobText = chrome.title:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	mobText:SetPoint("LEFT", chrome.title.text, "RIGHT", 6, 0)
	mobText:SetPoint("RIGHT", -6, 0)
	mobText:SetJustifyH("LEFT")
	mobText:SetWordWrap(false)

	message = window:CreateFontString(nil, "OVERLAY")
	message:SetJustifyH("LEFT")
	message:SetTextColor(0.6, 0.6, 0.6)

	for i = 1, MAX_ROWS do
		CreateRow(i)
	end
	StyleRows()

	window:SetScript("OnShow", function()
		if not ticker then
			ticker = C_Timer.NewTicker(UPDATE_INTERVAL, function()
				Table:Update()
			end)
		end
		Table:Update()
	end)
	window:SetScript("OnHide", function()
		if ticker then
			ticker:Cancel()
			ticker = nil
		end
	end)
end

---------------------------------------------------------------------------
-- Update
---------------------------------------------------------------------------

-- 0: has aggro, 1: tank, 2: above the tank's threat, 3: the rest.
local function Bucket(e)
	if e.status and e.status >= 2 then
		return 0
	elseif e.tank then
		return 1
	elseif e.status == 1 then
		return 2
	end
	return 3
end

local function Before(a, b)
	if a.bucket ~= b.bucket then
		return a.bucket < b.bucket
	end
	if a.value and b.value and a.value ~= b.value then
		return a.value > b.value
	end
	return a.index < b.index
end

local function SafeText(fs, fmt, value)
	local ok, text = pcall(format, fmt, value)
	return ok and pcall(fs.SetText, fs, text) or false
end

local function ClassColor(unit)
	local class = Plain(select(2, UnitClass(unit)))
	local colors = CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS
	local c = class and colors and colors[class]
	if c then
		return c.r, c.g, c.b
	end
	return 1, 1, 1
end

local function Draw(row, e)
	local color
	if e.bucket == 0 then
		color = e.tank and COLOR_AGGRO_TANK or COLOR_DANGER
	elseif e.bucket == 1 then
		color = COLOR_TANK
	elseif e.bucket == 2 then
		color = COLOR_DANGER
	else
		color = COLOR_OTHER
	end
	row:SetStatusBarColor(color[1], color[2], color[3])
	if e.scaled == nil or not pcall(row.SetValue, row, e.scaled) then
		row:SetValue(0)
	end
	row.name:SetText(UnitName(e.unit))
	row.name:SetTextColor(ClassColor(e.unit))
	if e.bucket == 0 then
		row.right:SetText("aggro")
	elseif e.scaled == nil or not SafeText(row.right, "%.0f%%", e.scaled) then
		row.right:SetText("")
	end
	row:Show()
end

local function Layout(count, text)
	for i = count + 1, MAX_ROWS do
		rows[i]:Hide()
	end
	local height = TITLE_H + FOOTER_H + INSET * 2 + count * (rowHeight + ROW_GAP)
	if text then
		message:ClearAllPoints()
		message:SetPoint("TOPLEFT", INSET + 3, -(TITLE_H + INSET + count * (rowHeight + ROW_GAP) + 1))
		message:SetText(text)
		message:Show()
		height = height + rowHeight
	else
		message:Hide()
	end
	window:SetHeight(height)
end

function Table:Update()
	if not window or not window:IsShown() then
		return
	end
	local mob = "target"
	if not UnitExists(mob) or IsTrue(UnitIsPlayer(mob)) or IsTrue(UnitIsDead(mob))
		or not IsTrue(UnitCanAttack("player", mob)) then
		mobText:SetText("")
		return Layout(0, "Target a mob to see its threat.")
	end
	mobText:SetText(UnitName(mob))
	if rosterDirty then
		BuildRoster()
	end

	wipe(shown)
	local exact = true -- all numbers plain: the rest of the group can be ranked
	for i, unit in ipairs(units) do
		if UnitExists(unit) then
			local rawStatus = UnitThreatSituation(unit, mob)
			if rawStatus ~= nil then -- on the mob's threat table (a nil check works on secrets)
				local e = entries[i]
				local _, _, scaled, _, value = UnitDetailedThreatSituation(unit, mob)
				e.unit, e.index = unit, i
				e.status = Plain(rawStatus)
				e.tank = unit == "player" or Threat.IsTank(unit)
				e.scaled = scaled
				e.value = Plain(value)
				if value ~= nil and e.value == nil then
					exact = false
				end
				e.bucket = Bucket(e)
				shown[#shown + 1] = e
			end
		end
	end
	if #shown == 0 then
		return Layout(0, "Nobody in your group is on its threat list.")
	end
	sort(shown, Before)

	local limit = db().maxOthers or 5
	local count, others = 0, 0
	for _, e in ipairs(shown) do
		-- Tanks and whoever has aggro always show; others only when they're above the tank
		-- (or, with plain numbers, the highest few).
		local wanted = e.bucket <= 2 or (exact and (e.value or 0) > 0)
		if wanted and e.bucket >= 2 then
			others = others + 1
			wanted = others <= limit
		end
		if wanted and count < MAX_ROWS then
			count = count + 1
			Draw(rows[count], e)
		end
	end
	local anyClose = false
	for _, e in ipairs(shown) do
		if e.bucket == 2 or (e.bucket == 0 and not e.tank) then
			anyClose = true
			break
		end
	end
	Layout(count, (not anyClose and not exact) and "Nobody above the tank." or nil)
end

---------------------------------------------------------------------------
-- Settings, commands, events
---------------------------------------------------------------------------

function Table:ApplySettings()
	local settings = db()
	if not window then
		if not settings.shown then
			return -- built the first time it's opened
		end
		CreateWindow()
	end
	window:ClearAllPoints()
	local p = settings.position
	if p then
		window:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	else
		window:SetPoint(FixedCorner(), UIParent, "CENTER", -360, 100)
	end
	window:SetWidth(settings.width or 200)
	StyleRows()
	Style:SetLocked(chrome, settings.locked)
	window:SetShown(settings.shown and self:IsEnabled())
	self:Update()
	if p and p[1] ~= FixedCorner() then
		SavePosition() -- the direction changed, or the position is from an older version
	end
end

function Table:Toggle(on)
	local settings = db()
	if on == nil then
		on = not settings.shown
	end
	settings.shown = on
	self:ApplySettings()
	LibStub("AceConfigRegistry-3.0"):NotifyChange("ForeverTank")
end

function Table:PLAYER_TARGET_CHANGED()
	self:Update()
end

function Table:GROUP_ROSTER_UPDATE()
	rosterDirty = true -- rebuilt on the next update, not per event
end

function Table:OnEnable()
	self:RegisterEvent("PLAYER_TARGET_CHANGED")
	self:RegisterEvent("GROUP_ROSTER_UPDATE")
	self:ApplySettings()
end

function Table:OnDisable()
	if window then
		window:Hide()
	end
end

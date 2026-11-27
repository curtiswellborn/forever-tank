-- ForeverTank - Threat bars (UI)
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Stacked bars, one per tracked mob, fed by the threat engine (Engine.lua).
--
-- How clicking works with combat lockdown:
--   Each bar slot has a secure click button (SecureUnitButtonTemplate, type1 = "target") at a
--   fixed position. Its "unit" attribute can only be changed out of combat, so slots are bound
--   ahead of time to nearby hostile nameplates, and re-bound at the pull with engaged mobs first.
--   On top of each secure button sits a plain display bar. When the mob shown in a slot is not
--   the unit that slot's button would target, the display bar swallows the click instead, so a
--   click never targets the wrong mob. Such bars show a small "x" until combat ends.
--
-- Modes (setting threat.combatMode):
--   clickable: a mob keeps its slot for the whole fight; new mobs take an empty slot.
--   livesort:  bars re-sort continuously; clicks are disabled in combat.

local _, ns = ...
local FT = ns.FT
local Threat = ns.Threat
local Media = FT.Media

local Bars = Threat:NewModule("Bars", "AceEvent-3.0")

local CreateFrame, InCombatLockdown, C_Timer = CreateFrame, InCombatLockdown, C_Timer
local UnitGUID, UnitExists, UnitCanAttack, UnitIsPlayer, UnitIsDead = UnitGUID, UnitExists, UnitCanAttack, UnitIsPlayer, UnitIsDead
local UnitAffectingCombat, UnitClassification, UnitCreatureType, UnitIsUnit = UnitAffectingCombat, UnitClassification, UnitCreatureType, UnitIsUnit
local RegisterStateDriver, PlaySound, GetTime = RegisterStateDriver, PlaySound, GetTime
local format, floor, max, ipairs, pairs, wipe, sort, tinsert = string.format, math.floor, math.max, ipairs, pairs, wipe, table.sort, table.insert

local MAX_NAMEPLATES = 40
local PREBIND_DELAY = 0.2
local SOUND_COOLDOWN = 1.5

local COLOR_SAFE = { 0.15, 0.7, 0.2 }
local COLOR_WARN = { 0.95, 0.7, 0.1 }
local COLOR_LOST = { 0.85, 0.15, 0.15 }

local db
local anchor, title, hint
local secure = {} -- slot -> secure click button
local visual = {} -- slot -> display bar
local boundUnit = {} -- slot -> unit token set on the secure button
local boundGUID = {} -- slot -> GUID that token pointed to when it was bound
local slotGUID = {} -- slot -> GUID of the mob shown there (clickable mode)
local wasHolding = {} -- GUID -> the player held aggro at the last update
local layoutPending = false
local slotCount = 0 -- slots in the last applied layout
local prebindQueued = false
local lastSound = 0

---------------------------------------------------------------------------
-- Run-after-combat queue (works even while the module is disabled)
---------------------------------------------------------------------------

local afterCombat = {}
local afterCombatFrame = CreateFrame("Frame")
afterCombatFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
afterCombatFrame:SetScript("OnEvent", function()
	for i, fn in ipairs(afterCombat) do
		afterCombat[i] = nil
		fn()
	end
end)

local function RunOutOfCombat(fn)
	if InCombatLockdown() then
		afterCombat[#afterCombat + 1] = fn
	else
		fn()
	end
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function CreateAnchor()
	anchor = CreateFrame("Frame", "ForeverTankThreatFrame", UIParent, "SecureHandlerStateTemplate")
	anchor:SetMovable(true)
	anchor:SetClampedToScreen(true)
	anchor:SetFrameStrata("MEDIUM")

	-- Drag handle, shown only while unlocked.
	title = CreateFrame("Frame", nil, anchor)
	title:SetHeight(18)
	title:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 2)
	title:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT", 0, 2)
	title:EnableMouse(true)
	title:RegisterForDrag("LeftButton")
	title:SetScript("OnDragStart", function()
		if not InCombatLockdown() and not db.locked then
			anchor:StartMoving()
		end
	end)
	title:SetScript("OnDragStop", function()
		anchor:StopMovingOrSizing()
		Bars:SavePosition()
	end)
	local bg = title:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.1, 0.3, 0.5, 0.8)
	title.text = title:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	title.text:SetPoint("CENTER")
	title.text:SetText("Threat bars: drag here, then /ft lock")

	-- Live-sort hint: clicks are off in combat.
	hint = anchor:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT", 0, 2)
	hint:SetText("click-to-target off in combat")
	hint:Hide()
end

local function CreateSlot(i)
	local button = CreateFrame("Button", "ForeverTankThreatClick" .. i, anchor, "SecureUnitButtonTemplate")
	button:RegisterForClicks("LeftButtonUp")
	button:SetAttribute("type1", "target")
	button:SetFrameLevel(anchor:GetFrameLevel() + 1)
	secure[i] = button

	local v = CreateFrame("Frame", nil, anchor)
	v:SetFrameLevel(anchor:GetFrameLevel() + 5)
	v:EnableMouse(true) -- swallows clicks until the slot is safe to click through
	v.bg = v:CreateTexture(nil, "BACKGROUND")
	v.bg:SetAllPoints()
	v.bg:SetColorTexture(0, 0, 0, 0.55)

	v.bar = CreateFrame("StatusBar", nil, v)
	v.bar:SetAllPoints()
	v.bar:SetMinMaxValues(0, 100)

	v.right = v.bar:CreateFontString(nil, "OVERLAY")
	v.right:SetPoint("RIGHT", -4, 0)
	v.right:SetJustifyH("RIGHT")
	v.noclick = v.bar:CreateFontString(nil, "OVERLAY")
	v.noclick:SetPoint("RIGHT", v.right, "LEFT", -4, 0)
	v.left = v.bar:CreateFontString(nil, "OVERLAY")
	v.left:SetPoint("LEFT", 4, 0)
	v.left:SetPoint("RIGHT", v.noclick, "LEFT", -4, 0)
	v.left:SetJustifyH("LEFT")
	v.left:SetWordWrap(false)

	v.flash = v.bar:CreateTexture(nil, "OVERLAY")
	v.flash:SetAllPoints()
	v.flash:SetColorTexture(1, 0.2, 0.2, 1)
	v.flash:SetBlendMode("ADD")
	v.flash:Hide()
	v.flashAnim = v.flash:CreateAnimationGroup()
	local fade = v.flashAnim:CreateAnimation("Alpha")
	fade:SetFromAlpha(0.9)
	fade:SetToAlpha(0)
	fade:SetDuration(0.7)
	v.flashAnim:SetScript("OnPlay", function()
		v.flash:Show()
	end)
	v.flashAnim:SetScript("OnFinished", function()
		v.flash:Hide()
	end)

	visual[i] = v
end

---------------------------------------------------------------------------
-- Layout (secure parts: out of combat only)
---------------------------------------------------------------------------

local function SetFontSafe(fs, font, size)
	if not fs:SetFont(font, size, "OUTLINE") then
		fs:SetFontObject(GameFontHighlightSmall)
	end
end

function Bars:ApplyLooks()
	local texture = Media:Fetch("statusbar", db.texture)
	local font = Media:Fetch("font", db.font)
	for _, v in ipairs(visual) do
		v.bar:SetStatusBarTexture(texture)
		SetFontSafe(v.left, font, db.fontSize)
		SetFontSafe(v.right, font, db.fontSize)
		SetFontSafe(v.noclick, font, db.fontSize)
		v.noclick:SetText("|cff888888x|r")
	end
end

function Bars:ApplyVisibility()
	local condition
	if not db.locked then
		condition = "show"
	elseif db.hideOutOfCombat and db.groupOnly then
		condition = "[combat,group] show; hide"
	elseif db.hideOutOfCombat then
		condition = "[combat] show; hide"
	elseif db.groupOnly then
		condition = "[group] show; hide"
	else
		condition = "show"
	end
	RegisterStateDriver(anchor, "visibility", condition)
	title:SetShown(not db.locked)
end

function Bars:ApplyLayout()
	if InCombatLockdown() then
		layoutPending = true
		return
	end
	layoutPending = false

	slotCount = db.maxBars
	local n, w, h, gap = db.maxBars, db.barWidth, db.barHeight, db.spacing
	anchor:SetScale(db.scale)
	anchor:SetSize(w, n * h + (n - 1) * gap)
	anchor:ClearAllPoints()
	local p = db.position
	if p then
		anchor:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	else
		anchor:SetPoint("CENTER", UIParent, "CENTER", 320, 0)
	end

	for i = 1, max(n, #secure) do
		if i <= n then
			if not secure[i] then
				CreateSlot(i)
			end
			local button, v = secure[i], visual[i]
			local offset = (i - 1) * (h + gap)
			button:ClearAllPoints()
			if db.growUp then
				button:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, offset)
			else
				button:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, -offset)
			end
			button:SetSize(w, h)
			button:Show()
			v:SetAllPoints(button)
			v:Show()
		else
			self:Bind(i, nil)
			secure[i]:Hide()
			visual[i]:Hide()
			slotGUID[i] = nil
		end
	end

	self:ApplyLooks()
	self:ApplyVisibility()
	self:Prebind(false)
	self:Render()
end

function Bars:ApplySettings()
	db = FT.db.profile.threat
	self:ApplyLooks() -- textures and fonts are safe in combat
	self:ApplyLayout()
	self:Render()
end

function Bars:SavePosition()
	local point, _, relativePoint, x, y = anchor:GetPoint()
	db.position = { point, relativePoint, x, y }
end

---------------------------------------------------------------------------
-- Binding secure buttons to units (out of combat only)
---------------------------------------------------------------------------

function Bars:Bind(i, unit)
	local button = secure[i]
	if not button or InCombatLockdown() then
		return
	end
	if boundUnit[i] ~= unit then
		button:SetAttribute("unit", unit)
		boundUnit[i] = unit
	end
	boundGUID[i] = unit and UnitGUID(unit) or nil
end

local function IsCandidate(unit)
	if not UnitExists(unit) or UnitIsPlayer(unit) or UnitIsDead(unit) or not UnitCanAttack("player", unit) then
		return false
	end
	local class = UnitClassification(unit)
	return class ~= "trivial" and class ~= "minus" and UnitCreatureType(unit) ~= "Critter"
end

local candidates, engaged = {}, {}

local function EngagedFirst(a, b)
	if engaged[a] ~= engaged[b] then
		return engaged[a]
	end
	return a < b
end

-- Binds slots to nearby hostile nameplates: the target's plate first, then (at the pull)
-- mobs already in combat, then the rest.
function Bars:Prebind(atPull)
	if InCombatLockdown() or not anchor then
		return
	end
	wipe(candidates)
	wipe(engaged)
	if db.combatMode == "clickable" then
		local targetPlate
		for i = 1, MAX_NAMEPLATES do
			local unit = "nameplate" .. i
			if IsCandidate(unit) then
				if UnitIsUnit(unit, "target") then
					targetPlate = unit
				else
					candidates[#candidates + 1] = unit
					engaged[unit] = atPull and UnitAffectingCombat(unit) and true or false
				end
			end
		end
		sort(candidates, EngagedFirst)
		if targetPlate then
			tinsert(candidates, 1, targetPlate)
		end
	end
	for i = 1, slotCount do
		self:Bind(i, candidates[i])
	end
end

function Bars:QueuePrebind()
	if prebindQueued or InCombatLockdown() then
		return
	end
	prebindQueued = true
	C_Timer.After(PREBIND_DELAY, function()
		prebindQueued = false
		if Bars:IsEnabled() and not InCombatLockdown() then
			Bars:Prebind(false)
			Bars:Render()
		end
	end)
end

---------------------------------------------------------------------------
-- Slot assignment (clickable mode)
---------------------------------------------------------------------------

local byGUID = {}

local function FindSlot(guid)
	local n = slotCount
	for i = 1, n do -- the slot that was bound to this mob
		if not slotGUID[i] and boundGUID[i] == guid then
			return i
		end
	end
	for i = 1, n do -- the first slot not reserved for anyone
		if not slotGUID[i] and not boundGUID[i] then
			return i
		end
	end
	for i = n, 1, -1 do -- otherwise the bottom-most empty slot
		if not slotGUID[i] then
			return i
		end
	end
end

function Bars:AssignSlots(mobs)
	for i = 1, slotCount do
		local guid = slotGUID[i]
		if guid and not byGUID[guid] then
			slotGUID[i] = nil
		end
	end
	local placed = {}
	for i = 1, slotCount do
		if slotGUID[i] then
			placed[slotGUID[i]] = true
		end
	end
	for _, mob in ipairs(mobs) do
		if not placed[mob.guid] then
			local slot = FindSlot(mob.guid)
			if slot then
				slotGUID[slot] = mob.guid
				placed[mob.guid] = true
			end
		end
	end
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------

local function ClassHex(class)
	local colors = CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS
	local c = class and colors[class]
	if not c then
		return "ffffff"
	end
	return format("%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
end

local function AggroAlert(v, mob)
	if wasHolding[mob.guid] and not mob.aggroIsPlayer and mob.aggroUnit then
		v.flashAnim:Stop()
		v.flashAnim:Play()
		local now = GetTime()
		if now - lastSound > SOUND_COOLDOWN then
			lastSound = now
			local sound = SOUNDKIT and SOUNDKIT.RAID_WARNING
			if sound then
				PlaySound(sound, "Master")
			end
		end
	end
end

local function Fill(v, mob, rank)
	local color
	if not mob.aggroIsPlayer then
		color = COLOR_LOST
	elseif mob.leadPct < db.warnThreshold then
		color = COLOR_WARN
	else
		color = COLOR_SAFE
	end
	v.bar:SetStatusBarColor(color[1], color[2], color[3])

	-- Full bar = safe. While tanking the fill is the lead; otherwise how close you are to
	-- taking the mob back.
	local fill = mob.aggroIsPlayer and mob.leadPct or mob.playerScaledPct
	v.bar:SetValue(max(fill or 0, 3))

	local name = mob.name
	if not mob.aggroIsPlayer and mob.aggroName then
		name = format("%s |cff%s» %s|r", name, ClassHex(mob.aggroClass), mob.aggroName)
	end
	v.left:SetText(format("#%d %s", rank, name))
	v.right:SetText(format("%.0f%%  %+.0f%%", mob.playerScaledPct or 0, mob.leadPct or 0))

	if db.aggroAlert then
		AggroAlert(v, mob)
	end
	wasHolding[mob.guid] = mob.aggroIsPlayer
end

local PREVIEW = {
	{ name = "Example: held", aggroIsPlayer = true, leadPct = 62, playerScaledPct = 100 },
	{ name = "Example: close", aggroIsPlayer = true, leadPct = 12, playerScaledPct = 100 },
	{ name = "Example: lost", aggroIsPlayer = false, aggroName = "Healer", aggroClass = "PRIEST", leadPct = -25, playerScaledPct = 75 },
}

local function SetClickable(v, clickable)
	v:EnableMouse(not clickable)
	v.noclick:SetShown(not clickable)
end

function Bars:Render()
	if not anchor or not db then
		return
	end
	local mobs = Threat:GetMobs()
	local live = db.combatMode == "livesort"
	local inCombat = InCombatLockdown()

	wipe(byGUID)
	local rank = {}
	for index, mob in ipairs(mobs) do
		byGUID[mob.guid] = mob
		rank[mob.guid] = index
	end
	if not live then
		self:AssignSlots(mobs)
	end

	local preview = not db.locked and #mobs == 0 and not inCombat
	for i = 1, slotCount do
		local v = visual[i]
		local mob
		if live then
			mob = mobs[i]
		else
			mob = slotGUID[i] and byGUID[slotGUID[i]]
		end

		if mob then
			v:SetAlpha(1)
			Fill(v, mob, rank[mob.guid])
			local unit = boundUnit[i]
			SetClickable(v, not live and unit ~= nil and UnitGUID(unit) == mob.guid)
		elseif preview then
			local sample = PREVIEW[(i - 1) % #PREVIEW + 1]
			sample.guid = "preview" .. i
			v:SetAlpha(1)
			local savedAlert = db.aggroAlert
			db.aggroAlert = false
			Fill(v, sample, i)
			db.aggroAlert = savedAlert
			SetClickable(v, false)
			v.noclick:Hide()
		else
			v:SetAlpha(0)
			SetClickable(v, false)
		end
	end
	hint:SetShown(live and db.locked and inCombat and #mobs > 0)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

function Bars:OnThreatUpdate()
	self:Render()
end

function Bars:PLAYER_REGEN_DISABLED()
	wipe(slotGUID)
	wipe(wasHolding)
	-- This handler runs just before combat lockdown starts, so slots can still be re-bound.
	self:Prebind(true)
	Threat:StartTracking()
	self:Render()
end

function Bars:PLAYER_REGEN_ENABLED()
	wipe(slotGUID)
	wipe(wasHolding)
	if layoutPending then
		self:ApplyLayout()
	else
		self:Prebind(false)
		self:Render()
	end
end

function Bars:OnUnitsChanged()
	if InCombatLockdown() then
		self:Render() -- clickability may have changed
	else
		self:QueuePrebind()
	end
end

function Bars:OnEnable()
	db = FT.db.profile.threat
	if not anchor then
		CreateAnchor()
	end
	Media:WatchLSM()
	self:RegisterMessage(Threat.MESSAGE, "OnThreatUpdate")
	self:RegisterEvent("PLAYER_REGEN_DISABLED")
	self:RegisterEvent("PLAYER_REGEN_ENABLED")
	self:RegisterEvent("NAME_PLATE_UNIT_ADDED", "OnUnitsChanged")
	self:RegisterEvent("NAME_PLATE_UNIT_REMOVED", "OnUnitsChanged")
	self:RegisterEvent("PLAYER_TARGET_CHANGED", "OnUnitsChanged")
	RunOutOfCombat(function()
		if Bars:IsEnabled() then
			Bars:ApplyLayout()
		end
	end)
end

function Bars:OnDisable()
	wipe(slotGUID)
	wipe(wasHolding)
	RunOutOfCombat(function()
		if not Bars:IsEnabled() and anchor then
			UnregisterStateDriver(anchor, "visibility")
			anchor:Hide()
		end
	end)
end

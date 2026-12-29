-- ForeverTank - Threat bars (UI)
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Stacked bars, one per tracked mob, fed by the threat engine (Engine.lua).
--
-- How clicking works with combat lockdown:
--   Each bar slot has a secure click button (SecureActionButtonTemplate, type1 = "target") at a
--   fixed position. Its "unit" attribute can only be changed out of combat, so slots are bound
--   ahead of time to nearby hostile nameplates, and re-bound at the pull with engaged mobs first.
--   On top of each secure button sits a plain display bar. When the mob shown in a slot is not
--   the unit that slot's button would target, the display bar swallows the click instead, so a
--   click never targets the wrong mob. Such bars show a small "x" until combat ends.
--   Forever ignores targeting by nameplate token, so there the buttons run "/targetexact Name"
--   instead. With several mobs of the same name, a click targets one of them (the game picks).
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

local issecretvalue = issecretvalue or function()
	return false
end

-- The key the engine uses for this unit's mob (GUID, or nameplate token when the GUID is hidden).
local function PlainGUID(unit)
	return Threat:KeyFor(unit)
end

local MAX_NAMEPLATES = 40
local TARGET_BORDER = 2 -- px
local PREBIND_DELAY = 0.2
local SOUND_COOLDOWN = 1.5

local COLOR_SAFE = { 0.15, 0.7, 0.2 }
local COLOR_WARN = { 0.95, 0.7, 0.1 }
local COLOR_LOST = { 0.85, 0.15, 0.15 }
local COLOR_UNKNOWN = { 0.45, 0.45, 0.45 }
local COLOR_TANKED = { 0.2, 0.45, 0.95 } -- another tank in the group has it
local COLOR_OUTSIDE = { 0.5, 0.4, 0.6 } -- someone outside the group has it
local COLOR_UNSEEN = { 0.32, 0.32, 0.36 } -- no unit shows the mob right now: last values only

local db
local anchor, title, hint, empty
local secure = {} -- slot -> secure click button
local visual = {} -- slot -> display bar
local boundUnit = {} -- slot -> unit token set on the secure button
local boundGUID = {} -- slot -> GUID that token pointed to when it was bound
local boundName = {} -- slot -> mob name in the button's /targetexact macro (Forever)
local hasMacro = {} -- slot -> the button has a /targetexact macro (Forever)
local plateName = {} -- nameplate token -> name seen while it was readable

-- Forever ignores targeting by nameplate token (TargetUnit("nameplateN") and "/target
-- nameplateN" do nothing), so there the buttons target by exact name instead.
local BY_NAME = FT.isForever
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

local Style = FT.Style
local TITLE_H, FOOTER_H, PAD = Style.TITLE_H, Style.FOOTER_H, Style.PAD
local MIN_WIDTH, MAX_WIDTH, MAX_ROWS = 80, 500, 20
local GRIP_TEXTURE = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-"
local chrome -- title bar, footer and lock button from Style:SkinWindow
local grips = {}
local sizing = false

-- The display bars must not be anchored to the secure window or buttons: a frame anchored to a
-- protected frame becomes protected itself, and then EnableMouse (used to let clicks through)
-- is blocked in combat. So they hang off `mirror`, a plain frame that copies the window's
-- position. The window can't move in combat, so the copy stays exact.
local mirror
local mirrorLeft, mirrorTop, mirrorW, mirrorH

local function SyncMirror()
	local left, top = anchor:GetLeft(), anchor:GetTop()
	if not left or not top then
		return
	end
	local w, h = anchor:GetSize()
	if left ~= mirrorLeft or top ~= mirrorTop or w ~= mirrorW or h ~= mirrorH then
		mirrorLeft, mirrorTop, mirrorW, mirrorH = left, top, w, h
		mirror:ClearAllPoints()
		-- mirror is a child of the window, so it shares its scale and these offsets line up
		mirror:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
		mirror:SetSize(w, h)
	end
end

local function Clamp(value, low, high)
	return math.min(math.max(value, low), high)
end

local function CreateGrip(corner)
	local grip = CreateFrame("Button", nil, anchor)
	grip:SetSize(14, 14)
	grip:SetPoint(corner, anchor, corner, 0, 0)
	grip:SetFrameLevel(anchor:GetFrameLevel() + 10)
	grip:SetNormalTexture(GRIP_TEXTURE .. "Up")
	grip:SetHighlightTexture(GRIP_TEXTURE .. "Highlight")
	grip:SetPushedTexture(GRIP_TEXTURE .. "Down")
	if corner == "BOTTOMLEFT" then -- mirror the right-hand grip art
		grip:GetNormalTexture():SetTexCoord(1, 0, 0, 1)
		grip:GetHighlightTexture():SetTexCoord(1, 0, 0, 1)
		grip:GetPushedTexture():SetTexCoord(1, 0, 0, 1)
	end
	grip:SetScript("OnMouseDown", function()
		if not InCombatLockdown() and not db.locked then
			sizing = true
			anchor:StartSizing(corner)
		end
	end)
	grip:SetScript("OnMouseUp", function()
		if sizing then
			anchor:StopMovingOrSizing()
			sizing = false
			Bars:FinishResize()
		end
	end)
	grips[#grips + 1] = grip
end

local function CreateAnchor()
	anchor = CreateFrame("Frame", "ForeverTankThreatFrame", UIParent, "SecureHandlerStateTemplate")
	anchor:SetMovable(true)
	anchor:SetResizable(true)
	anchor:SetClampedToScreen(true)
	anchor:SetFrameStrata("MEDIUM")
	anchor:SetScript("OnSizeChanged", function()
		if sizing then
			Bars:ResizeFromFrame()
		end
	end)

	chrome = Style:SkinWindow(anchor, {
		title = "Mob threat",
		canMove = function()
			return not InCombatLockdown() and not db.locked
		end,
		onMoved = function()
			Bars:SavePosition()
		end,
		onLock = function()
			Bars:ToggleLock()
		end,
	})
	title = chrome.title

	mirror = CreateFrame("Frame", nil, anchor)
	mirror:SetScript("OnUpdate", SyncMirror) -- follows drags and UI scale changes; cheap when idle

	-- Live-sort hint: clicks are off in combat.
	hint = title:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("RIGHT", -6, 0)
	hint:SetText("no clicks in combat")
	hint:Hide()

	-- Shown in a locked window with no bars, so it doesn't look broken.
	empty = anchor:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	empty:SetPoint("CENTER", 0, (FOOTER_H - TITLE_H) / 2)
	empty:Hide()

	CreateGrip("BOTTOMLEFT")
	CreateGrip("BOTTOMRIGHT")
end

local function CreateSlot(i)
	local button = CreateFrame("Button", "ForeverTankThreatClick" .. i, anchor, "SecureActionButtonTemplate")
	-- Register both down and up: the secure handler acts on only one of them (which one depends
	-- on useOnKeyDown and the ActionButtonUseKeyDown setting), so registering one side alone can
	-- leave the click doing nothing.
	button:RegisterForClicks("AnyUp", "AnyDown")
	button:SetAttribute("useOnKeyDown", false)
	button:SetAttribute("type1", BY_NAME and "macro" or "target")
	button:SetFrameLevel(anchor:GetFrameLevel() + 1)
	-- /ft threat click turns this on: logs every click the secure button receives.
	button:HookScript("OnClick", function(self, mouseButton, down)
		if Bars.logClicks then
			-- Hooks run after the secure handler, so this shows whether the click targeted the unit.
			local unit = self:GetAttribute("unit")
			local rawName = unit and UnitName(unit)
			FT:Print(format("slot %d: name %s, remembered %s, has macro %s", i,
				rawName == nil and "none" or (issecretvalue(rawName) and "hidden" or "readable"),
				tostring(unit and plateName[unit]), tostring(hasMacro[i])))
			local targeted = unit and UnitExists(unit) and UnitIsUnit("target", unit)
			if issecretvalue(targeted) then
				targeted = "hidden"
			end
			FT:Print(format("click on slot %d: %s %s, unit %s (exists %s), type1 %s, macro %s, target is that unit: %s", i,
				tostring(mouseButton), down and "down" or "up", tostring(unit), tostring(unit and UnitExists(unit)),
				tostring(self:GetAttribute("type1")), (function()
					local macro = self:GetAttribute("macrotext1")
					return macro ~= nil and issecretvalue(macro) and "(hidden name)" or tostring(macro)
				end)(), tostring(targeted)))
			-- The target can change a moment later, so check again.
			C_Timer.After(0.3, function()
				local later = unit and UnitExists(unit) and UnitIsUnit("target", unit)
				if issecretvalue(later) then
					later = "hidden"
				end
				local targetName = UnitName("target")
				if targetName ~= nil and issecretvalue(targetName) then
					targetName = "hidden"
				end
				FT:Print(format("slot %d, 0.3 s later: target is that unit: %s, your target: %s", i, tostring(later), tostring(targetName or "none")))
			end)
		end
	end)
	secure[i] = button

	local v = CreateFrame("Frame", "ForeverTankThreatBar" .. i, anchor)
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

	-- Border around the bar of the player's current target.
	v.border = {}
	for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local edge = v.bar:CreateTexture(nil, "OVERLAY", nil, 7)
		edge:SetColorTexture(1, 0.85, 0.1, 1)
		edge:Hide()
		v.border[side] = edge
	end
	local b = v.border
	b.TOP:SetPoint("TOPLEFT")
	b.TOP:SetPoint("TOPRIGHT")
	b.TOP:SetHeight(TARGET_BORDER)
	b.BOTTOM:SetPoint("BOTTOMLEFT")
	b.BOTTOM:SetPoint("BOTTOMRIGHT")
	b.BOTTOM:SetHeight(TARGET_BORDER)
	b.LEFT:SetPoint("TOPLEFT")
	b.LEFT:SetPoint("BOTTOMLEFT")
	b.LEFT:SetWidth(TARGET_BORDER)
	b.RIGHT:SetPoint("TOPRIGHT")
	b.RIGHT:SetPoint("BOTTOMRIGHT")
	b.RIGHT:SetWidth(TARGET_BORDER)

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
	-- Same font and grey as the message in the Target threat window.
	SetFontSafe(empty, font, db.fontSize)
	empty:SetTextColor(0.6, 0.6, 0.6)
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
	for _, grip in ipairs(grips) do
		grip:SetShown(not db.locked)
	end
	Style:SetLocked(chrome, db.locked)
end

local function WindowHeight(rows)
	return TITLE_H + FOOTER_H + 2 * PAD + rows * db.barHeight + (rows - 1) * db.spacing
end

-- Positions the slots inside the window (out of combat only).
function Bars:LayoutSlots()
	local n, w, h, gap = db.maxBars, db.barWidth, db.barHeight, db.spacing
	slotCount = n
	SyncMirror()
	for i = 1, max(n, #secure) do
		if i <= n then
			if not secure[i] then
				CreateSlot(i)
			end
			local button, v = secure[i], visual[i]
			local offset = (i - 1) * (h + gap)
			button:ClearAllPoints()
			v:ClearAllPoints()
			if db.growUp then
				button:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", PAD, FOOTER_H + PAD + offset)
				v:SetPoint("BOTTOMLEFT", mirror, "BOTTOMLEFT", PAD, FOOTER_H + PAD + offset)
			else
				button:SetPoint("TOPLEFT", anchor, "TOPLEFT", PAD, -(TITLE_H + PAD + offset))
				v:SetPoint("TOPLEFT", mirror, "TOPLEFT", PAD, -(TITLE_H + PAD + offset))
			end
			button:SetSize(w, h)
			button:Show()
			v:SetSize(w, h)
			v:Show()
		else
			self:Bind(i, nil)
			secure[i]:Hide()
			visual[i]:Hide()
			slotGUID[i] = nil
		end
	end
	self:ApplyLooks()
end

function Bars:ApplyLayout()
	if InCombatLockdown() then
		layoutPending = true
		return
	end
	layoutPending = false

	anchor:SetScale(db.scale)
	anchor:SetSize(db.barWidth + 2 * PAD, WindowHeight(db.maxBars))
	local minW, minH = MIN_WIDTH + 2 * PAD, WindowHeight(1)
	local maxW, maxH = MAX_WIDTH + 2 * PAD, WindowHeight(MAX_ROWS)
	if anchor.SetResizeBounds then
		anchor:SetResizeBounds(minW, minH, maxW, maxH)
	else
		anchor:SetMinResize(minW, minH)
		anchor:SetMaxResize(maxW, maxH)
	end
	anchor:ClearAllPoints()
	local p = db.position
	if p then
		anchor:SetPoint(p[1], UIParent, p[2], p[3], p[4])
	else
		anchor:SetPoint("CENTER", UIParent, "CENTER", 320, 0)
	end

	self:LayoutSlots()
	self:ApplyVisibility()
	self:Prebind(false)
	self:Render()
end

-- While dragging a grip: width sets the bar width, height sets how many bars fit.
function Bars:ResizeFromFrame()
	local w, h = anchor:GetSize()
	db.barWidth = Clamp(floor(w - 2 * PAD + 0.5), MIN_WIDTH, MAX_WIDTH)
	local rowHeight = db.barHeight + db.spacing
	db.maxBars = Clamp(floor((h - TITLE_H - FOOTER_H - 2 * PAD + db.spacing) / rowHeight), 1, MAX_ROWS)
	self:LayoutSlots()
	self:Render()
end

function Bars:FinishResize()
	self:SavePosition()
	self:ApplyLayout() -- snap to whole rows
	LibStub("AceConfigRegistry-3.0"):NotifyChange("ForeverTank")
end

function Bars:ToggleLock()
	if InCombatLockdown() then
		FT:Print("The Mob threat window can't be locked or unlocked in combat.")
		return
	end
	db.locked = not db.locked
	self:ApplyVisibility()
	self:Render()
	self:NoteHidden()
	LibStub("AceConfigRegistry-3.0"):NotifyChange("ForeverTank")
end

-- Explains why a just-locked window vanished.
function Bars:NoteHidden()
	if db.locked and db.hideOutOfCombat and not InCombatLockdown() then
		FT:Print("Mob threat window locked. It's hidden until combat (/ft config > Threat > \"Hide when not in combat\").")
	end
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
		button:SetAttribute("unit1", unit)
		boundUnit[i] = unit
	end
	boundGUID[i] = unit and PlainGUID(unit) or nil
	if BY_NAME then
		-- Forever won't target by nameplate token, so the button runs "/targetexact Name".
		-- In dungeons the name can be hidden; then use the one seen when the plate appeared, and
		-- as a last try hand the hidden name to the macro as is.
		local raw = unit and UnitName(unit)
		local name = raw
		if name ~= nil and issecretvalue(name) then
			name = plateName[unit]
		elseif name ~= nil then
			plateName[unit] = name
		end
		if name then
			if boundName[i] ~= name or not hasMacro[i] then
				button:SetAttribute("macrotext1", "/targetexact " .. name)
			end
			hasMacro[i] = true
		elseif raw ~= nil then
			hasMacro[i] = pcall(function()
				button:SetAttribute("macrotext1", "/targetexact " .. raw)
			end)
			if not hasMacro[i] then
				button:SetAttribute("macrotext1", nil)
			end
		else
			button:SetAttribute("macrotext1", nil)
			hasMacro[i] = false
		end
		boundName[i] = name
	end
end

-- Remembers each nameplate's name while it's readable (hidden names can't go in a macro).
function Bars:NAME_PLATE_UNIT_ADDED(_, unit)
	local name = unit and UnitName(unit)
	if name ~= nil and not issecretvalue(name) then
		plateName[unit] = name
	end
	self:OnUnitsChanged()
end

function Bars:NAME_PLATE_UNIT_REMOVED(_, unit)
	if unit then
		plateName[unit] = nil
	end
	self:OnUnitsChanged()
end

local function IsCandidate(unit)
	if not UnitExists(unit) or Threat.IsTrue(UnitIsPlayer(unit)) or Threat.IsTrue(UnitIsDead(unit))
		or not Threat.IsTrue(UnitCanAttack("player", unit), true) then
		return false
	end
	local class = UnitClassification(unit)
	if issecretvalue(class) then
		class = nil
	end
	local creature = UnitCreatureType(unit) -- can be secret on Forever: then assume not a critter
	if issecretvalue(creature) then
		creature = nil
	end
	return class ~= "trivial" and class ~= "minus" and creature ~= "Critter"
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
					engaged[unit] = atPull and Threat.IsTrue(UnitAffectingCombat(unit), true) or false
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

local function FindSlot(mob)
	local guid = mob.guid
	local n = slotCount
	for i = 1, n do -- the slot that was bound to this mob
		if not slotGUID[i] and boundGUID[i] == guid then
			return i
		end
	end
	if BY_NAME and mob.name ~= nil and not issecretvalue(mob.name) then
		for i = 1, n do -- a free slot whose /targetexact macro already names this mob
			local reserved = boundGUID[i]
			if not slotGUID[i] and boundName[i] == mob.name and not (reserved and byGUID[reserved]) then
				return i
			end
		end
	end
	for i = 1, n do -- the first empty slot not reserved for a mob that is in the fight
		local reserved = boundGUID[i]
		if not slotGUID[i] and not (reserved and byGUID[reserved]) then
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
	-- A mob the engine re-keyed (its nameplate vanished or came back) keeps its slot.
	for _, mob in ipairs(mobs) do
		local old = mob.prevKey
		if old and not byGUID[old] then
			for i = 1, slotCount do
				if slotGUID[i] == old then
					slotGUID[i] = mob.guid
				end
			end
		end
	end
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
			local slot = FindSlot(mob)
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
	-- No alert when another tank takes it (a taunt swap) or someone outside the group has it.
	if wasHolding[mob.guid] and not mob.aggroIsPlayer and mob.aggroUnit and not mob.aggroIsTank then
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

-- Sets text that may contain secret values (the game lets widgets show them, but addon code
-- can't read them). Returns false if the game refused.
local function SafeText(fs, fmt, ...)
	local ok, text = pcall(format, fmt, ...)
	return ok and pcall(fs.SetText, fs, text) or false
end

local STATE_COLOR = {
	held = COLOR_SAFE,
	close = COLOR_WARN,
	lost = COLOR_LOST,
	tanked = COLOR_TANKED,
	outside = COLOR_OUTSIDE,
	unknown = COLOR_UNKNOWN,
}
local STATE_TEXT = { held = "tanking", close = "losing it", lost = "lost", tanked = "tank", outside = "other group", unknown = "" }

local function Fill(v, mob, rank)
	-- An unseen mob (out of nameplate range, behind the camera) keeps its last values, which may
	-- be old: grey it out so a stale "tanking" never hides a mob chasing your healer.
	local unseen = mob.visible == false
	local color = unseen and COLOR_UNSEEN or STATE_COLOR[mob.state] or COLOR_UNKNOWN
	v.bar:SetStatusBarColor(color[1], color[2], color[3])

	-- Full bar = safe. While tanking the fill is the lead; otherwise how close you are to
	-- taking the mob back. Without exact numbers a held mob is full, and a lost one shows your
	-- threat % (handed straight to the bar, which may show a hidden value).
	if mob.leadPct then
		local fill = mob.aggroIsPlayer and mob.leadPct or mob.playerScaledPct
		v.bar:SetValue(max(fill or 0, 3))
	elseif mob.aggroIsPlayer then
		v.bar:SetValue(100)
	elseif mob.playerScaledPct == nil or not pcall(v.bar.SetValue, v.bar, mob.playerScaledPct) then
		v.bar:SetValue(3)
	end

	-- Who has it: class colour for group members, plain grey for someone outside the group.
	-- The name may be secret, so it only goes through SafeText.
	local hex, holderName = "", nil
	if not mob.aggroIsPlayer and mob.aggroName ~= nil then
		hex = mob.aggroUnit and ClassHex(mob.aggroClass) or "aaaaaa"
		holderName = mob.aggroName
	end
	local shown
	if holderName ~= nil then
		shown = SafeText(v.left, "#%d %s |cff%s» %s|r", rank, mob.name, hex, holderName)
			or SafeText(v.left, "#%d %s", rank, mob.name)
	else
		shown = SafeText(v.left, "#%d %s", rank, mob.name)
	end
	if not shown then
		v.left:SetText(format("#%d ?", rank))
	end

	if unseen then
		v.right:SetText("out of view")
	elseif mob.leadPct then
		v.right:SetText(format("%.0f%%  %+.0f%%", mob.playerScaledPct or 0, mob.leadPct))
	elseif mob.playerScaledPct == nil or not SafeText(v.right, "%.0f%%", mob.playerScaledPct) then
		v.right:SetText(STATE_TEXT[mob.state] or "")
	end

	if db.aggroAlert then
		AggroAlert(v, mob)
	end
	wasHolding[mob.guid] = mob.aggroIsPlayer
end

local PREVIEW = {
	{ name = "Example: held", state = "held", aggroIsPlayer = true, leadPct = 62, playerScaledPct = 100 },
	{ name = "Example: close", state = "close", aggroIsPlayer = true, leadPct = 12, playerScaledPct = 100 },
	{ name = "Example: lost", state = "lost", aggroIsPlayer = false, aggroUnit = "party1", aggroName = "Healer", aggroClass = "PRIEST", leadPct = -25, playerScaledPct = 75 },
	{ name = "Example: other tank", state = "tanked", aggroIsPlayer = false, aggroIsTank = true, aggroUnit = "party2", aggroName = "Tank", aggroClass = "WARRIOR", playerScaledPct = 40 },
}

local function SetTargeted(v, targeted)
	for _, edge in pairs(v.border) do
		edge:SetShown(targeted)
	end
end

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
	local targetGUID = PlainGUID("target")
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
			local clickable = unit ~= nil and PlainGUID(unit) == mob.guid
			if BY_NAME then
				if not clickable and boundName[i] and not issecretvalue(mob.name) then
					clickable = mob.name == boundName[i] -- the macro targets by name, so any slot with that name works
				end
				clickable = clickable and hasMacro[i] -- no readable name, no macro: show the "x"
			end
			SetClickable(v, not live and clickable)
			SetTargeted(v, targetGUID ~= nil and targetGUID == mob.guid)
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
			SetTargeted(v, i == 1) -- shows what the target border looks like
		else
			v:SetAlpha(0)
			SetClickable(v, false)
			SetTargeted(v, false)
		end
	end
	hint:SetShown(live and db.locked and inCombat and #mobs > 0)
	empty:SetText(inCombat and "No mobs on your threat table" or "Waiting for combat")
	empty:SetShown(#mobs == 0 and not preview)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- /ft threat click: why a click does or doesn't target (hover a bar, then run it)
---------------------------------------------------------------------------

local function FrameName(frame)
	if not frame then
		return "nothing"
	end
	return frame.GetDebugName and frame:GetDebugName() or frame:GetName() or tostring(frame)
end

function Bars:DebugClicks()
	if not anchor then
		return FT:Print("Threat bars aren't built yet.")
	end
	self.logClicks = true
	local foci = GetMouseFoci and GetMouseFoci() or { GetMouseFocus and GetMouseFocus() }
	local names = {}
	for _, frame in ipairs(foci) do
		names[#names + 1] = FrameName(frame)
	end
	FT:Print(format("Under the mouse: %s", #names > 0 and table.concat(names, ", ") or "nothing"))
	FT:Print(format("In combat: %s, KeyDown setting: %s. Click logging is on until /reload.", tostring(InCombatLockdown()), tostring(GetCVar and GetCVar("ActionButtonUseKeyDown"))))
	for i = 1, slotCount do
		local v, button = visual[i], secure[i]
		local unit = button:GetAttribute("unit")
		local guid = unit and PlainGUID(unit)
		local mob = slotGUID[i] and Threat:GetMobs() and byGUID[slotGUID[i]]
		print(format("  slot %d: mob %s%s | macro %s, name %s | unit %s (%s) | type1 %s | button shown %s visible %s protected %s | bar mouse %s protected %s",
			i,
			mob and tostring(mob.guid) or "-",
			mob and (mob.visible == false and " (out of view)" or "") or "",
			tostring(hasMacro[i]),
			boundName[i] and "readable" or "none",
			tostring(unit),
			unit and (guid and (mob and guid == mob.guid and "matches" or "other mob") or "no unit") or "-",
			tostring(button:GetAttribute("type1")),
			tostring(button:IsShown()),
			tostring(button:IsVisible()),
			tostring(button:IsProtected()),
			tostring(v:IsMouseEnabled()),
			tostring(v:IsProtected())))
	end
end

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

function Bars:PLAYER_TARGET_CHANGED()
	self:Render() -- move the target border right away
	self:OnUnitsChanged()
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
	self:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	self:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
	self:RegisterEvent("PLAYER_TARGET_CHANGED")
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

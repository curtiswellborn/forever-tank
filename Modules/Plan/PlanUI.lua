-- ForeverTank - Raid plan viewer
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- A window with the tank assignments and the note. It's a plain (non-secure) frame, so it can
-- stay open, and be shown or hidden, during combat. Rows naming the player are highlighted.

local _, ns = ...
local FT = ns.FT
local Plan = ns.Plan

local Style = FT.Style
local TITLE_H, FOOTER_H = Style.TITLE_H, Style.FOOTER_H
local INSET, ROW_H = 6, 16
local MIN_W, MIN_H, MAX_W, MAX_H = 160, 90, 600, 700
local GRIP_TEXTURE = "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-"

local format = string.format

local window, chrome, scroll, content, rowLines, noteText, emptyText

local function db()
	return FT.db.profile.plan
end

-- Text from other players is shown literally: no textures, links or colour codes.
local function Literal(text)
	return (text or ""):gsub("|", "||")
end

local function SavePosition()
	local point, _, relativePoint, x, y = window:GetPoint()
	db().position = { point, relativePoint, x, y }
end

local function CreateWindow()
	window = CreateFrame("Frame", "ForeverTankPlanWindow", UIParent)
	window:SetMovable(true)
	window:SetResizable(true)
	window:SetClampedToScreen(true)
	window:SetFrameStrata("MEDIUM")
	if window.SetResizeBounds then
		window:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
	end

	chrome = Style:SkinWindow(window, {
		title = "Raid plan",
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

	local close = CreateFrame("Button", nil, chrome.title)
	close:SetSize(TITLE_H, TITLE_H)
	close:SetPoint("RIGHT")
	close.text = close:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnClick", function()
		Plan:ShowWindow(false)
	end)
	close:SetScript("OnEnter", function(b)
		b.text:SetTextColor(1, 0.82, 0)
	end)
	close:SetScript("OnLeave", function(b)
		b.text:SetTextColor(1, 1, 1)
	end)

	-- Scrolls with the mouse wheel when the note is long.
	scroll = CreateFrame("ScrollFrame", nil, window)
	scroll:SetPoint("TOPLEFT", INSET, -(TITLE_H + 4))
	scroll:SetPoint("BOTTOMRIGHT", -INSET, FOOTER_H + 4)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange()
		local value = math.min(math.max(self:GetVerticalScroll() - delta * ROW_H * 2, 0), range)
		self:SetVerticalScroll(value)
	end)
	content = CreateFrame("Frame", nil, scroll)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)

	rowLines = {}
	for i = 1, Plan.MAX_ROWS do
		local line = CreateFrame("Frame", nil, content)
		line:SetHeight(ROW_H)
		line.mine = line:CreateTexture(nil, "BACKGROUND")
		line.mine:SetAllPoints()
		line.mine:SetColorTexture(1, 0.82, 0, 0.18)
		line.text = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		line.text:SetPoint("LEFT", 2, 0)
		line.text:SetPoint("RIGHT", -2, 0)
		line.text:SetJustifyH("LEFT")
		line.text:SetWordWrap(false)
		rowLines[i] = line
	end

	noteText = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	noteText:SetJustifyH("LEFT")
	noteText:SetJustifyV("TOP")
	noteText:SetWordWrap(true)

	emptyText = window:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	emptyText:SetPoint("TOPLEFT", INSET, -(TITLE_H + 6))
	emptyText:SetPoint("RIGHT", -INSET, 0)
	emptyText:SetJustifyH("LEFT")
	emptyText:SetText("No plan yet. The group leader or an assist sets it in /ft config > Raid plan and sends it.")

	local grip = CreateFrame("Button", nil, window)
	grip:SetSize(14, 14)
	grip:SetPoint("BOTTOMRIGHT")
	grip:SetFrameLevel(chrome.footer:GetFrameLevel() + 2)
	grip:SetNormalTexture(GRIP_TEXTURE .. "Up")
	grip:SetHighlightTexture(GRIP_TEXTURE .. "Highlight")
	grip:SetPushedTexture(GRIP_TEXTURE .. "Down")
	grip:SetScript("OnMouseDown", function()
		if not db().locked then
			window:StartSizing("BOTTOMRIGHT")
		end
	end)
	grip:SetScript("OnMouseUp", function()
		window:StopMovingOrSizing()
		local w, h = window:GetSize()
		db().width, db().height = math.floor(w + 0.5), math.floor(h + 0.5)
		SavePosition()
		Plan:RefreshWindow()
	end)
	window.grip = grip

	window:SetScript("OnSizeChanged", function()
		Plan:RefreshWindow()
	end)
end

-- Lays out the rows and note for the current plan.
function Plan:RefreshWindow()
	if not window or not window:IsShown() then
		return
	end
	local plan = self:Get()
	local width = math.max(scroll:GetWidth(), 1)
	content:SetWidth(width)

	local me = (UnitName("player") or ""):lower()
	local y = 0
	for i = 1, self.MAX_ROWS do
		local line = rowLines[i]
		local row = plan.rows[i]
		local tank = row and row.tank or ""
		if row and (row.target or tank ~= "") then
			local label = row.target and self:TargetName(row.target) or "-"
			local icon = row.target and self:TargetIcon(row.target)
			line.text:SetText(format("%s%s: |cffffffff%s|r", icon and (icon .. " ") or "", label, Literal(tank)))
			line.text:SetTextColor(0.85, 0.85, 0.85)
			local mine = me ~= "" and tank:lower():find(me, 1, true) ~= nil
			line.mine:SetShown(mine)
			line:ClearAllPoints()
			line:SetPoint("TOPLEFT", 0, -y)
			line:SetPoint("RIGHT", content, "RIGHT")
			line:Show()
			y = y + ROW_H
		else
			line:Hide()
		end
	end

	noteText:ClearAllPoints()
	noteText:SetPoint("TOPLEFT", 2, -(y + (y > 0 and 6 or 0)))
	noteText:SetWidth(width - 4)
	noteText:SetText(Literal(plan.note))
	local noteH = plan.note ~= "" and noteText:GetStringHeight() or 0
	content:SetHeight(math.max(y + 6 + noteH, 1))

	local empty = not self:HasContent()
	emptyText:SetShown(empty)
	scroll:SetShown(not empty)

	local by = plan.author and plan.author ~= "" and (" (" .. Literal(plan.author) .. ")") or ""
	chrome.title.text:SetText("Raid plan" .. by)
end

function Plan:IsWindowShown()
	return window ~= nil and window:IsShown()
end

function Plan:ShowWindow(show)
	db().shown = show and true or false
	if show and not window then
		self:ApplyWindowSettings()
	end
	if window then
		window:SetShown(db().shown)
		self:RefreshWindow()
	end
end

function Plan:ApplyWindowSettings()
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
		window:SetPoint("CENTER", UIParent, "CENTER", 260, 80)
	end
	window:SetSize(settings.width or 240, settings.height or 200)
	Style:SetLocked(chrome, settings.locked)
	window.grip:SetShown(not settings.locked)
	window:SetShown(settings.shown)
	self:RefreshWindow()
end

function Plan:HideWindowForDisable()
	if window then
		window:Hide()
	end
end

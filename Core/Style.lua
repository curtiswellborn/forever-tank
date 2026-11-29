-- ForeverTank - Style
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Shared window look for ForeverTank frames: dark panel, title bar, footer with a lock
-- button, and flat buttons. Used by the threat window and the pull timer panel.

local _, ns = ...
local FT = ns.FT

local Style = {}
FT.Style = Style

Style.TITLE_H = 18
Style.FOOTER_H = 16
Style.PAD = 2

local WINDOW_BG = { 0.05, 0.05, 0.06, 0.75 }
local BAR_BG = { 0.12, 0.12, 0.14, 0.95 }
local BUTTON_BG = { 0.2, 0.2, 0.23, 1 }

local function Fill(frame, color, layer)
	local texture = frame:CreateTexture(nil, layer or "BACKGROUND")
	texture:SetAllPoints()
	texture:SetColorTexture(color[1], color[2], color[3], color[4])
	return texture
end

-- Adds the window chrome to `frame`.
-- opts.title: title text
-- opts.canMove(): true when the window may be dragged right now
-- opts.onMoved(): called after a drag ends (save the position)
-- opts.onLock(): called when the footer lock button is clicked
-- Returns { title = titleBar, footer = footer, lockButton = button }.
function Style:SkinWindow(frame, opts)
	Fill(frame, WINDOW_BG)

	local title = CreateFrame("Frame", nil, frame)
	title:SetHeight(self.TITLE_H)
	title:SetPoint("TOPLEFT")
	title:SetPoint("TOPRIGHT")
	title:EnableMouse(true)
	title:RegisterForDrag("LeftButton")
	title:SetScript("OnDragStart", function()
		if opts.canMove() then
			frame:StartMoving()
		end
	end)
	title:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		opts.onMoved()
	end)
	Fill(title, BAR_BG)
	title.text = title:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	title.text:SetPoint("LEFT", 6, 0)
	title.text:SetText(opts.title)

	local footer = CreateFrame("Frame", nil, frame)
	footer:SetHeight(self.FOOTER_H)
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT")
	footer:SetFrameLevel(frame:GetFrameLevel() + 6)
	Fill(footer, BAR_BG)

	local lockButton = CreateFrame("Button", nil, footer)
	lockButton:SetSize(48, self.FOOTER_H)
	lockButton:SetPoint("RIGHT", -16, 0)
	lockButton.text = lockButton:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	lockButton.text:SetPoint("RIGHT")
	lockButton:SetScript("OnClick", opts.onLock)
	lockButton:SetScript("OnEnter", function(button)
		button.text:SetTextColor(1, 0.82, 0)
	end)
	lockButton:SetScript("OnLeave", function(button)
		button.text:SetTextColor(1, 1, 1)
	end)

	return { title = title, footer = footer, lockButton = lockButton }
end

function Style:SetLocked(parts, locked)
	parts.lockButton.text:SetText(locked and "unlock" or "lock")
end

-- A flat dark button with a hover highlight.
-- onClick(button, mouseButton); tooltip is optional text.
function Style:CreateButton(parent, text, width, height, onClick, tooltip)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(width, height)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	Fill(button, BUTTON_BG)
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.12)

	button.text = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	button.text:SetPoint("CENTER")
	button.text:SetText(text)
	button:SetScript("OnMouseDown", function(b)
		b.text:SetPoint("CENTER", 1, -1)
	end)
	button:SetScript("OnMouseUp", function(b)
		b.text:SetPoint("CENTER")
	end)
	button:SetScript("OnClick", onClick)
	if tooltip then
		button:SetScript("OnEnter", function(b)
			GameTooltip:SetOwner(b, "ANCHOR_TOP")
			GameTooltip:SetText(tooltip, 1, 1, 1, 1, true)
			GameTooltip:Show()
		end)
		button:SetScript("OnLeave", GameTooltip_Hide)
	end
	return button
end

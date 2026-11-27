-- ForeverTank - Auto-marker
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Marks only while the player is in combat.

local _, ns = ...
local FT = ns.FT

local AutoMark = FT:NewModule("AutoMark", "AceEvent-3.0")

function AutoMark:OnEnable()
	-- TODO: PLAYER_REGEN_DISABLED + PLAYER_TARGET_CHANGED -> SetRaidTarget("target", marker).
end

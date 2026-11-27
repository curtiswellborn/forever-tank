-- ForeverTank - Pull timer
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.
--
-- Uses C_PartyInfo.DoCountdown(seconds); 0 cancels.

local _, ns = ...
local FT = ns.FT

local PullTimer = FT:NewModule("PullTimer", "AceEvent-3.0")

function PullTimer:OnEnable()
	-- TODO: build the 5/10/15/20/custom/cancel panel.
end

-- TODO: implement PullTimer:Start(arg). Core's /ft pull calls it when it exists.

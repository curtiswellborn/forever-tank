-- ForeverTank - Threat bars
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.

local _, ns = ...
local FT = ns.FT

local Threat = FT:NewModule("Threat", "AceEvent-3.0")

function Threat:OnEnable()
	-- TODO: register UNIT_THREAT_LIST_UPDATE, nameplate and combat events.
end

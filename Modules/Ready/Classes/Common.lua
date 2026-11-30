-- ForeverTank - Tank checklist: checks for every tank class
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.

local _, ns = ...
local Ready = ns.Ready

if not Ready.TANK_CLASSES[Ready.class] then
	return
end

local SALVATION = { id = 1038, en = "Blessing of Salvation" }
local GREATER_SALVATION = { id = 25895, en = "Greater Blessing of Salvation" }

Ready.setups[#Ready.setups + 1] = function()
	local names = Ready:Names(SALVATION, GREATER_SALVATION)

	-- Blessing of Salvation lowers threat: a tank wants it off.
	Ready:AddCheck({
		key = "salvation",
		label = "No Blessing of Salvation on you",
		order = 100,
		Evaluate = function()
			local entry = Ready:FindBuff(names)
			if entry then
				return "bad", nil, entry
			end
			return "ok"
		end,
		Action = function()
			return {
				type1 = "macro",
				macrotext1 = "/cancelaura " .. Ready:Name(SALVATION) .. "\n/cancelaura " .. Ready:Name(GREATER_SALVATION),
			}
		end,
		OnClick = function()
			Ready:DropAura(Ready:Name(SALVATION))
			Ready:DropAura(Ready:Name(GREATER_SALVATION))
		end,
		Icon = function()
			return Ready:Icon(SALVATION)
		end,
		clickText = "Click: remove it.",
	})
end

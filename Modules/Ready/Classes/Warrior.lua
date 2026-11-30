-- ForeverTank - Tank checklist: warrior
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.

local _, ns = ...
local Ready = ns.Ready

if Ready.class ~= "WARRIOR" then
	return
end

local DEFENSIVE = { id = 71, en = "Defensive Stance" }
local BATTLE_SHOUT = { id = 6673, en = "Battle Shout" }
local SHIELD_ICON = "Interface\\Icons\\INV_Shield_06"

Ready.setups[#Ready.setups + 1] = function()
	Ready:TrackForm(DEFENSIVE)
	Ready:TrackBuff(BATTLE_SHOUT, 120)
	local shoutNames = Ready:Names(BATTLE_SHOUT)

	Ready:AddCheck({
		key = "defensiveStance",
		label = "Defensive Stance",
		order = 10,
		Known = function()
			return Ready:Knows(DEFENSIVE)
		end,
		Evaluate = function()
			if Ready:ActiveForm() == Ready:Name(DEFENSIVE) then
				return "ok"
			end
			return Ready:FormMissingState()
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(DEFENSIVE) }
		end,
		Icon = function()
			return Ready:Icon(DEFENSIVE)
		end,
	})

	-- Another warrior's shout counts too (they don't stack).
	Ready:AddCheck({
		key = "battleShout",
		label = "Battle Shout",
		order = 20,
		Known = function()
			return Ready:Knows(BATTLE_SHOUT)
		end,
		Evaluate = function()
			return Ready:BuffState(shoutNames)
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(BATTLE_SHOUT) }
		end,
		Icon = function()
			return Ready:Icon(BATTLE_SHOUT)
		end,
	})

	Ready:AddCheck({
		key = "shield",
		label = "Shield equipped",
		order = 30,
		Known = function()
			return IsEquippedItemType ~= nil
		end,
		Evaluate = function()
			if IsEquippedItemType("Shields") then
				return "ok"
			end
			return Ready:InCombat() and "bad" or "idle"
		end,
		Icon = function()
			return SHIELD_ICON
		end,
	})
end

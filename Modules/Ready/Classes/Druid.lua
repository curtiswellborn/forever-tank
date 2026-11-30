-- ForeverTank - Tank checklist: druid
-- Copyright (C) 2026 curtiswellborn. Licensed under the GNU GPL v3 or later; see LICENSE.

local _, ns = ...
local Ready = ns.Ready

if Ready.class ~= "DRUID" then
	return
end

local BEAR = { id = 5487, en = "Bear Form" }
local DIRE_BEAR = { id = 9634, en = "Dire Bear Form" }
local MARK = { id = 1126, en = "Mark of the Wild" }
local GIFT = { id = 21849, en = "Gift of the Wild" }
local THORNS = { id = 467, en = "Thorns" }

-- Dire Bear Form once learned, Bear Form before that.
local function BearSpell()
	return Ready:Knows(DIRE_BEAR) and DIRE_BEAR or BEAR
end

Ready.setups[#Ready.setups + 1] = function()
	Ready:TrackForm(BEAR)
	Ready:TrackForm(DIRE_BEAR)
	Ready:TrackBuff(MARK, 1800, { targeted = true })
	Ready:TrackBuff(THORNS, 600, { targeted = true })
	local markNames = Ready:Names(MARK, GIFT)
	local thornsNames = Ready:Names(THORNS)

	Ready:AddCheck({
		key = "bearForm",
		label = "Bear Form",
		order = 10,
		Known = function()
			return Ready:Knows(BEAR) or Ready:Knows(DIRE_BEAR)
		end,
		Evaluate = function()
			local form = Ready:ActiveForm()
			if form and (form == Ready:Name(BEAR) or form == Ready:Name(DIRE_BEAR)) then
				return "ok"
			end
			return Ready:FormMissingState()
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(BearSpell()) }
		end,
		Icon = function()
			return Ready:Icon(BearSpell())
		end,
	})

	-- Another druid's Mark or Gift of the Wild counts too.
	Ready:AddCheck({
		key = "markOfTheWild",
		label = "Mark of the Wild",
		order = 20,
		Known = function()
			return Ready:Knows(MARK)
		end,
		Evaluate = function()
			return Ready:BuffState(markNames)
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(MARK), unit1 = "player" }
		end,
		Icon = function()
			return Ready:Icon(MARK)
		end,
	})

	Ready:AddCheck({
		key = "thorns",
		label = "Thorns",
		order = 30,
		Known = function()
			return Ready:Knows(THORNS)
		end,
		Evaluate = function()
			return Ready:BuffState(thornsNames)
		end,
		Action = function()
			return { type1 = "spell", spell1 = Ready:Name(THORNS), unit1 = "player" }
		end,
		Icon = function()
			return Ready:Icon(THORNS)
		end,
	})
end

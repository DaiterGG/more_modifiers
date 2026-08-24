-- The "require" package type still runs at startup (after the game has already
-- required ModifierModel), so this is executed late enough that the built-in
-- tables exist, and early enough that ModifierSelectModel:updateAdded() (called
-- later in GameController:load) picks up our new entries.

local ModifierModel = require("sphere.models.ModifierModel")
local ModifierRegistry = require("sphere.models.ModifierModel.ModifierRegistry")

local byName, byId
do
	local i = 0
	while true do
		i = i + 1
		local name, value = debug.getupvalue(ModifierModel.getModifier, i)
		if name == nil then
			break
		end
		if type(value) == "table" then
			if value.WindUp ~= nil then
				byName = value
			end
			if value[6] ~= nil then -- WindUp's registry id
				byId = value
			end
		end
	end
end

assert(byName and byId, "MoreModifiers: could not find ModifierModel's lookup tables")

local customMods = {
	{ name = "AddLane", id = 99901, file = "mods.AddLane" },
	{ name = "MaxChordLN", id = 99902, file = "mods.MaxChordLN" },
	{ name = "FixMap", id = 99903, file = "mods.FixMap" },
	{ name = "Shuffle", id = 99904, file = "mods.Shuffle" },
	{ name = "MoreChord", id = 99905, file = "mods.MoreChord" },
	{ name = "MaxOverlap", id = 99906, file = "mods.MaxOverlap" },
	{ name = "Coop", id = 99907, file = "mods.Coop" },
	{ name = "FullBracket", id = 99908, file = "mods.FullBracket" },
	{ name = "FullJack", id = 99909, file = "mods.FullJack" },
	{ name = "Slide", id = 99910, file = "mods.Slide" },
	{ name = "NoLongLN", id = 99911, file = "mods.NoLongLN" },
	{ name = "Balanced", id = 99912, file = "mods.Balanced" },
	{ name = "BreakToIntro", id = 99913, file = "mods.BreakToIntro" },
	{ name = "NoBoringEnd", id = 99914, file = "mods.NoBoringEnd" },
	{ name = "PracticePerfect", id = 99915, file = "mods.PracticePerfect" },
}

local function isInList(name)
	for _, n in ipairs(ModifierRegistry.list) do
		if n == name then
			return true
		end
	end
	return false
end

for _, m in ipairs(customMods) do
	-- enum: name -> id (ModifierEncoder, ModifierModel:add, ModifierRegistry:getName)
	if not ModifierRegistry.enum[m.name] then
		ModifierRegistry.enum[m.name] = m.id
	end

	-- load the modifier class from this package (mods/*.lua)
	local mod = require(m.file)

	-- ModifierModel's internal lookups (getModifier, add, apply, getString...)
	byName[m.name] = mod
	byId[m.id] = mod

	-- list: shown in the modifier select screen (shared table, so the
	-- already-created ModifierSelectModel and the UI views both see it)
	if not isInList(m.name) then
		table.insert(ModifierRegistry.list, m.name)
	end
end

-- PracticePerfect is a runtime modifier, not a sequential chart transform, so it
-- belongs in the game's "One use" (non-sequential) modifier group rather than the
-- "Sequential modifiers" group. The modifier select UI decides the group through
-- ModifierSelectModel:isOneUse(), which checks membership in that model's local
-- OneUseModifiers list. Reach into that shared local (the same debug.getupvalue
-- technique used above) and register PracticePerfect there so the group label,
-- the single-add limit, and the list ordering all agree.
local ModifierSelectModel = require("sphere.models.ModifierSelectModel")

do
	local found = false
	local i = 0
	while true do
		i = i + 1
		local name, value = debug.getupvalue(ModifierSelectModel.isOneUse, i)
		if name == nil then
			break
		end
		if name == "OneUseModifiers" and type(value) == "table" then
			table.insert(value, "PracticePerfect")
			found = true
			break
		end
	end
	assert(found, "MoreModifiers: could not find ModifierSelectModel's OneUseModifiers list")
end

print("MoreModifiers: registered " .. #customMods .. " custom modifiers")

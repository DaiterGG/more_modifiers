-- More Modifiers loader for current rizu/sound-sphere builds.
--
-- The old ModulePatcher/ModuleOverrides mechanism no longer exists in the game,
-- and package files can no longer shadow game files (the game's own paths win in
-- package.path). So instead of patching at load time, we register our modifiers
-- at runtime against the already-loaded game modules:
--
--   1. ModifierRegistry.enum / .list  (shared tables, used by the whole game)
--   2. ModifierModel's internal name->class and id->class lookup tables
--      (module-local upvalues of ModifierModel.getModifier)
--
-- The "require" package type still runs at startup (after the game has already
-- required ModifierModel), so this is executed late enough that the built-in
-- tables exist, and early enough that ModifierSelectModel:updateAdded() (called
-- later in GameController:load) picks up our new entries.

local ModifierModel = require("sphere.models.ModifierModel")
local ModifierRegistry = require("sphere.models.ModifierModel.ModifierRegistry")

-- ---------------------------------------------------------------------------
-- 1. Locate ModifierModel's internal lookup tables.
--    getModifier reads `ModifiersByName[name] or ModifiersById[id]`, which are
--    locals of its defining chunk, i.e. upvalues of that closure.
-- ---------------------------------------------------------------------------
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

assert(byName and byId,
	"MoreModifiers: could not find ModifierModel's lookup tables")

-- ---------------------------------------------------------------------------
-- 2. Register the custom modifiers.
--    IDs are kept in the 999xx range so they never collide with built-ins.
-- ---------------------------------------------------------------------------
local customMods = {
	{ name = "AddLane",     id = 99901, file = "mods.AddLane" },
	{ name = "MaxChordLN",  id = 99902, file = "mods.MaxChordLN" },
	{ name = "FixMap",      id = 99903, file = "mods.FixMap" },
	{ name = "Shuffle",     id = 99904, file = "mods.Shuffle" },
	{ name = "MoreChord",   id = 99905, file = "mods.MoreChord" },
	{ name = "MaxOverlap",  id = 99906, file = "mods.MaxOverlap" },
	{ name = "Coop",        id = 99907, file = "mods.Coop" },
	{ name = "FullBracket", id = 99908, file = "mods.FullBracket" },
	{ name = "FullJack",    id = 99909, file = "mods.FullJack" },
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

print("MoreModifiers: registered " .. #customMods .. " custom modifiers")

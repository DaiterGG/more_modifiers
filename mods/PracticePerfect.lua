local Modifier = require("sphere.models.ModifierModel.Modifier")
local Notes = require("ncdk2.notes.Notes")
local InputMode = require("ncdk.InputMode")

-- NOTE: Load it lazily at runtime bc asynckey is not available at startup
local loop
local function getLoop()
	if not loop then
		loop = require("loop")
	end
	return loop
end

---@class sphere.PerfectPractice: sphere.Modifier
---@operator call: sphere.PerfectPractice
local PracticePerfect = Modifier + {}

PracticePerfect.name = "PracticePerfect"
PracticePerfect.shortName = "PP"
PracticePerfect.id = 99915

PracticePerfect.defaultValue = "on"
PracticePerfect.values = { "off", "on" }

PracticePerfect.description = [[
Missing a note rewind track by 2 seconds.
Backtrack off: missing already passed notes cannot rewind further than 2 seconds
]]

---@param config table
---@return string
---@return string
function PracticePerfect:getString(config)
	if config.value == "on" then
		return "PP", " BT"
	end
	return "PP", ""
end

-- Runtime state. This modifier is runtime-only: at apply() time we just
-- snapshot the full chart, then on each in-game miss we cut the chart down to
-- two seconds before the missed note and restart.

local state = {
	game = nil, -- sphere.GameController (found via the loop observable)
	chart = nil, -- ncdk2.Chart being edited
	keyNotes = {}, -- playable key LinkedNotes captured at apply() time (unchanged)
	otherNotes = {}, -- non-key LinkedNotes (audio stream, bga, ...) kept untouched
	mapEnd = 0, -- last note end time in the full chart
	lead = 2, -- seconds to restart before the missed note (fixed)
	backtrack = false, -- whether an earlier miss can restore already-cut notes
	cutStart = -math.huge, -- current chart start; only moves forward unless backtrack
	missTime = nil, -- start time of the most recent missed note
	lastMissTime = nil, -- dedupe guard (same long note reports multiple misses)
	restartTime = 0, -- love.timer time when the pending restart should fire
	pendingRestart = false,
}

local missStates = {
	missed = true,
	startMissed = true,
	startMissedPressed = true,
	endMissed = true,
}

---@param newState string
---@return boolean
local function isMiss(newState)
	return missStates[newState] == true
end

-- True only while this modifier is actually selected for the current live
-- gameplay session: the gameplay controller must be loaded (i.e. we are really
-- playing, not sitting on the menu/select screen). This keeps the runtime hooks
-- from acting (or hiding the cursor) anywhere but inside a real run.
---@return boolean
function PracticePerfect:isActive()
	local game = state.game
	if not game then
		return false
	end
	if not game.gameplayController or not game.gameplayController.loaded then
		return false
	end
	local replayModel = game.replayModel
	if replayModel and replayModel.mode and replayModel.mode ~= "record" then
		return false
	end
	local modifiers = game.replayBase and game.replayBase.modifiers
	if not modifiers then
		return false
	end
	for _, m in ipairs(modifiers) do
		if m.id == PracticePerfect.id then
			return true
		end
	end
	return false
end

-- Cut the chart down to everything at/after (missTime - lead) and restart.
local function doRestart()
	local game = state.game
	local rhythmModel = game and game.rhythmModel
	local chart = rhythmModel and rhythmModel.chart
	if not chart or #state.keyNotes == 0 or not state.missTime then
		state.pendingRestart = false
		return
	end

	state.lastMissTime = nil -- next miss on the same note is a fresh one
	local desiredStart = state.missTime - state.lead

	-- With backtrack disabled the cut point only ever moves forward, so deleted
	-- notes are never restored. With backtrack enabled an earlier miss moves the
	-- cut back and brings the previously-deleted section back.
	local newStart
	if state.backtrack then
		newStart = desiredStart
	else
		newStart = math.max(state.cutStart, desiredStart)
	end
	state.cutStart = newStart

	local new_notes = Notes()
	-- Keep every non-key note (the background audio stream, bga, ...) so the
	-- music and visuals keep playing; only the playable notes get cut.
	for _, lnote in ipairs(state.otherNotes) do
		new_notes:insertLinked(lnote)
	end
	-- Keep only the playable notes at/after the new cut point.
	for _, lnote in ipairs(state.keyNotes) do
		if lnote:getStartTime() >= newStart then
			new_notes:insertLinked(lnote)
		end
	end

	chart.notes = new_notes
	chart:compute()

	rhythmModel:setPlayTime(newStart, math.max(state.mapEnd - newStart, 0))

	game.gameplayController:retry()

	-- Reload the note-skin sequence view, exactly like GameplayView:retry() does,
	-- so held-note visuals are cleared instead of staying stuck on screen.
	local ui = game.ui
	local gameplayView = ui and ui.gameplayView
	if gameplayView and gameplayView.sequenceView then
		gameplayView.sequenceView:unload()
		gameplayView.sequenceView:load()
	end
end

-- Runs every frame. Watches for a pending miss and, after a short delay,
-- performs the cut+restart.
local observer = {
	receive = function(self, event)
		if event.name ~= "update" then
			return
		end
		if not PracticePerfect:isActive() then
			return
		end
		if state.pendingRestart and love.timer.getTime() >= state.restartTime then
			state.pendingRestart = false
			doRestart()
		end
	end,
}

-- Patch the score engine once so we can notice when a note is judged as missed
-- and remember exactly which note (its start time) triggered it.
local function patchScoreEngine()
	local game = state.game
	local scoreEngine = game and game.rhythmModel and game.rhythmModel.scoreEngine
	if not scoreEngine or scoreEngine.__ppPatched then
		return
	end
	scoreEngine.__ppPatched = true

	local original = scoreEngine.receive
	scoreEngine.receive = function(self, event)
		original(self, event)
		if
			PracticePerfect:isActive()
			and event.name == "NoteState"
			and isMiss(event.newState)
			and event.noteStartTime
			and event.noteStartTime ~= state.lastMissTime
		then
			state.missTime = event.noteStartTime
			state.lastMissTime = event.noteStartTime
			-- Only the first miss of a burst starts the restart timer; consecutive
			-- misses must not keep pushing the delay out.
			if not state.pendingRestart then
				state.restartTime = love.timer.getTime() + 0.2
			end
			state.pendingRestart = true
		end
	end
end

local hooksInstalled = false
local function installHooks()
	if hooksInstalled then
		return
	end
	hooksInstalled = true
	getLoop():add(observer)
	patchScoreEngine()
end

---@param config table
---@param chart ncdk2.Chart
function PracticePerfect:apply(config, chart)
	state.lead = 2
	state.backtrack = config.value == "on"

	-- Snapshot the full playable chart (as it exists after the other modifiers
	-- ran), so each restart can be recomputed from the untouched original.
	-- Non-key notes (audio/bga) are kept as-is; only key notes get cut on miss.
	state.chart = chart
	state.keyNotes = {}
	state.otherNotes = {}
	state.mapEnd = 0
	for _, lnote in ipairs(chart.notes:getLinkedNotes()) do
		local inputType = InputMode:splitInput(lnote:getColumn())
		state.mapEnd = math.max(state.mapEnd, lnote:getEndTime())
		if inputType == "key" then
			table.insert(state.keyNotes, lnote)
		else
			table.insert(state.otherNotes, lnote)
		end
	end

	state.cutStart = -math.huge
	state.missTime = nil
	state.lastMissTime = nil
	state.restartTime = 0
	state.pendingRestart = false

	-- Grab the live GameController from the global loop observable.
	if not state.game then
		local loop = getLoop()
		for i = 1, #loop do
			local obj = loop[i]
			if obj and obj.gameplayController then
				state.game = obj
				break
			end
		end
	end

	installHooks()

	-- No load-time chart change: the editing happens live on each miss.
end

return PracticePerfect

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
  game = nil,           -- sphere.GameController (found via the loop observable)
  chart = nil,          -- ncdk2.Chart being edited
  keyNotes = {},        -- playable key LinkedNotes captured at apply() time (unchanged)
  otherNotes = {},      -- non-key LinkedNotes (audio stream, bga, ...) kept untouched
  mapEnd = 0,           -- last note end time in the full chart
  lead = 2,             -- seconds to restart before the missed note (fixed)
  backtrack = false,    -- whether an earlier miss can restore already-cut notes
  cutStart = -math.huge, -- current chart start; only moves forward unless backtrack
  missTime = nil,       -- start time of the most recent missed note
  lastMissTime = nil,   -- dedupe guard (same long note reports multiple misses)
  restartTime = 0,      -- love.timer time when the pending restart should fire
  pendingRestart = false,

  -- First-pass scoring. We record every note's first complete judgment while
  -- playing (without touching the live score engine at all), then once at the
  -- end of the run we rebuild the score engine from this recorded data so the
  -- result reflects the whole original chart (misses permanent, later presses
  -- not counted):
  --   definitive = noteKey -> { events = {}, complete = bool }
  --   order      = noteKeys in the order their first pass completed (chart order)
  --   fullNotesCount = scorable note count of the original full chart
  --   fullMinTime/fullMaxTime = timeEngine range of the original full chart
  --     (the result graphs plot against timeEngine.minTime/maxTime, which end up
  --      covering only the last restart's segment; we restore the full range)
  --   overrideDone   = true once the end-of-run injection has happened
  definitive = {},
  order = {},
  fullNotesCount = nil,
  fullMinTime = nil,
  fullMaxTime = nil,
  overrideDone = false,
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

-- A note in the original chart is uniquely identified by its start time and its
-- column (a lane can only hold one note at a given time). noteIndex changes on
-- every retry because the chart is cut, so it cannot be used as a key.
---@param event table
---@return string
local function noteKey(event)
  return event.noteStartTime .. "|" .. tostring(event.noteColumn)
end

-- Terminal judged states: after these the note is fully resolved and its first
-- pass outcome is locked in. For short notes it is the single pass/miss event;
-- for long notes it is the final end state (earlier start states are not
-- terminal, and the whole sequence must be preserved in order).
---@param event table
---@return boolean
local function isTerminal(event)
  local s = event.newState
  if event.noteType == "LongNote" then
    return s == "endPassed" or s == "endMissed" or s == "endMissedPassed"
  end
  -- ShortNote
  return s == "passed" or s == "missed"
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

-- Holds the original scoreEngine.receive once patched; used to forward live
-- events unchanged (so gameplay scoring is identical to vanilla) and to feed the
-- preserved first-pass events into the rebuilt score engine at the end of a run.
-- Declared before injectDefinitive/patchScoreEngine so both bind to this local.
local originalReceive

-- The saved replay records input events, and every retry resets replayModel.events
-- to just the last attempt. When a saved score is viewed later, the game replays
-- those inputs against the FULL chart, so everything before the last retry looks
-- missed. To make the saved result match the first-pass score, replace the replay
-- with a synthesized, clean full-chart input stream: press every note that was hit
-- (at its recorded timing) and press nothing for notes that were missed, so the
-- replayed judgment reproduces the first pass (misses permanent, later presses
-- excluded). Replay event format is {time, inputIndex, pressed}, where time is
-- chart-time minus input offset (noteTime + deltaTime is offset-independent).
local function synthesizeReplay()
  local game = state.game
  local replayModel = game and game.replayModel
  if not replayModel or not replayModel.inputsMap then
    return
  end
  if #state.order == 0 then
    return
  end

  local inputsMap = replayModel.inputsMap -- virtualKey(column) -> input index
  local events = {}

  local function push(time, column, pressed)
    local idx = inputsMap[column]
    if idx then
      table.insert(events, { time, idx, not not pressed })
    end
  end

  -- Full-chart end times for long notes (end time without input offset).
  local endByKey = {}
  for _, lnote in ipairs(state.keyNotes) do
    if lnote:getEndTime() > lnote:getStartTime() then
      endByKey[lnote:getStartTime() .. "|" .. tostring(lnote:getColumn())] = lnote:getEndTime()
    end
  end

  for _, key in ipairs(state.order) do
    local def = state.definitive[key]
    if def and def.complete then
      local first = def.events[1]
      local column = first.noteColumn

      if first.noteType == "ShortNote" then
        for _, e in ipairs(def.events) do
          if e.newState == "passed" then
            local t = e.noteStartTime + e.deltaTime
            push(t, column, true)
            push(t + 0.02, column, false)
            break
          end
          -- missed -> no press; the note auto-misses when replayed
        end
      else
        -- LongNote: press at the start (if it was pressed), release at the end.
        local startPressed, endPassed
        for _, e in ipairs(def.events) do
          if e.newState == "startPassedPressed" or e.newState == "startMissedPressed" then
            startPressed = e
          elseif e.newState == "endPassed" or e.newState == "endMissedPassed" then
            endPassed = e
          end
        end
        if startPressed then
          local st = startPressed.noteStartTime + startPressed.deltaTime
          push(st, column, true)
          local endTime = endByKey[key]
          if endPassed and endTime then
            -- release inside the end window -> end hit
            push(endTime + endPassed.deltaTime, column, false)
          elseif endPassed then
            push(endPassed.currentTime, column, false)
          elseif endTime then
            -- release too late -> end missed
            push(endTime + 0.2, column, false)
          else
            push(st + 1, column, false)
          end
        end
      end
    end
  end

  table.sort(events, function(a, b)
    return a[1] < b[1]
  end)

  replayModel.events = events
end

-- Rebuild the score engine from the recorded first-pass data. Called exactly
-- once, right before the result screen / score save reads it. We reproduce the
-- game's own scoring configuration (load + createByTimings, the same calls
-- GameplayController:load/retry use) and then feed the preserved events through
-- the original receive, so every score system and the events/sequence used by the
-- result view reflect the whole original chart with misses kept permanent and
-- later presses excluded. Incomplete (interrupted) long-note sequences are not
-- scored, since they never produced a full judgment.
local function injectDefinitive()
  local game = state.game
  local scoreEngine = game and game.rhythmModel and game.rhythmModel.scoreEngine
  if not scoreEngine or not originalReceive then
    return
  end
  if #state.order == 0 then
    return
  end

  scoreEngine:load()

  local replayBase = game.replayBase
  local computeContext = game.computeContext
  local timings = replayBase and replayBase.timings
      or (computeContext and computeContext.chartmeta and computeContext.chartmeta.timings)
  if timings then
    scoreEngine:createByTimings(timings, replayBase and replayBase.subtimings, true)
  end

  for _, key in ipairs(state.order) do
    local def = state.definitive[key]
    if def and def.complete then
      for _, ev in ipairs(def.events) do
        if state.fullNotesCount then
          ev.notesCount = state.fullNotesCount
        end
        originalReceive(scoreEngine, ev)
      end
    end
  end

  -- The result graphs plot against timeEngine.minTime/maxTime, which after the
  -- last restart only cover its cut segment. Restore the original full-chart
  -- range so the graphs show the whole map instead of just the ending.
  local timeEngine = game.rhythmModel.timeEngine
  if state.fullMinTime and state.fullMaxTime then
    timeEngine.minTime = state.fullMinTime
    timeEngine.maxTime = state.fullMaxTime
  end

  -- Rebuild the replay so a saved score re-simulates to the same first-pass
  -- result instead of only the last retry's inputs.
  synthesizeReplay()
end

-- Patch the score engine once. During play this only OBSERVES: it records the
-- first complete judgment of every note and otherwise lets the original receive
-- process every event exactly as vanilla, so nothing about live scoring, combo,
-- health or gameplay changes. It also keeps the existing restart-on-miss logic.
local function patchScoreEngine()
  local game = state.game
  local scoreEngine = game and game.rhythmModel and game.rhythmModel.scoreEngine
  if not scoreEngine or scoreEngine.__ppPatched then
    return
  end
  scoreEngine.__ppPatched = true

  originalReceive = scoreEngine.receive
  scoreEngine.receive = function(self, event)
    originalReceive(self, event)

    if not PracticePerfect:isActive() then
      return
    end
    if event.name ~= "NoteState" or not event.currentTime then
      return
    end

    -- Restart on any miss (unchanged practice behavior). Only the first miss of
    -- a burst starts the restart timer; consecutive misses must not push it out.
    if isMiss(event.newState) and event.noteStartTime and event.noteStartTime ~= state.lastMissTime then
      state.missTime = event.noteStartTime
      state.lastMissTime = event.noteStartTime
      if not state.pendingRestart then
        state.restartTime = love.timer.getTime() + 0.2
      end
      state.pendingRestart = true
    end

    -- Record the first complete judgment of each note. Store the event reference
    -- without mutating it (gameplay stays identical); notes already resolved on
    -- an earlier pass are ignored so later presses are never counted.
    local key = noteKey(event)
    local def = state.definitive[key]
    if not def then
      def = { events = {}, complete = false }
      state.definitive[key] = def
      table.insert(state.order, key)
    end
    if not def.complete then
      if not state.fullNotesCount then
        state.fullNotesCount = event.notesCount
        -- First scored event is still on the original full chart, so capture
        -- its timeEngine range before any restart cuts it down.
        local timeEngine = state.game and state.game.rhythmModel and state.game.rhythmModel.timeEngine
        if timeEngine then
          state.fullMinTime = timeEngine.minTime
          state.fullMaxTime = timeEngine.maxTime
        end
      end
      table.insert(def.events, event)
      if isTerminal(event) then
        def.complete = true
      end
    end
  end
end

-- The result screen is shown and the score is saved only when
-- GameplayController:hasResult() (which calls RhythmModel:hasResult()) is true.
-- Patch that predicate so the first-pass injection runs once, just before the
-- result/save read the score engine.
local function patchHasResult()
  local game = state.game
  local rhythmModel = game and game.rhythmModel
  if not rhythmModel or rhythmModel.__ppHasResultPatched then
    return
  end
  rhythmModel.__ppHasResultPatched = true

  local original = rhythmModel.hasResult
  rhythmModel.hasResult = function(self)
    if PracticePerfect:isActive() and not state.overrideDone then
      state.overrideDone = true
      injectDefinitive()
    end
    return original(self)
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
  patchHasResult()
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

  -- Fresh first-pass scoring for this run.
  state.definitive = {}
  state.order = {}
  state.fullNotesCount = nil
  state.fullMinTime = nil
  state.fullMaxTime = nil
  state.overrideDone = false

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

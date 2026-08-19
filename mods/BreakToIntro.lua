local Modifier = require("sphere.models.ModifierModel.Modifier")
local Notes = require("ncdk2.notes.Notes")
local InputMode = require("ncdk.InputMode")

---@class sphere.BreakToIntro: sphere.Modifier
---@operator call: sphere.BreakToIntro
local BreakToIntro = Modifier + {}

BreakToIntro.name = "BreakToIntro"
BreakToIntro.shortName = "BTI"

BreakToIntro.defaultValue = "start"
BreakToIntro.values = { "start", "end", "both" }

BreakToIntro.description = [[
If a section lasts for 'some' seconds
then a break lasts for more than 'some' seconds,
remove that section and turn the break into a skippable intro/outro.

value:
  start - apply to the start of the map (intro)
  end   - apply to the end of the map (outro)
  both  - apply to both ends
]]

---@param config table
---@return string
---@return string
function BreakToIntro:getString(config)
  local subs = ""
  if config.value == "end" then
    subs = " E"
  elseif config.value == "both" then
    subs = " B"
  end
  return "BTI", subs
end

-- Remove the leading notes of a map up to the first break (in the first half)
-- that is longer than the portion already played. That break then becomes a
-- skippable intro.
local function applyStart(keyChart, mapStart, mapMid, minBreak)
  if #keyChart < 2 then
    return
  end

  local skipIdx
  for i = 1, #keyChart - 1 do
    local note = keyChart[i]
    if note.startTime >= mapMid then
      break
    end -- only the first half
    local gap = keyChart[i + 1].startTime - note.endTime
    if gap >= minBreak then
      local S = note.endTime - mapStart -- segment so far (notes + previous breaks)
      local B = gap                  -- this break
      if B > S then
        skipIdx = i
        break -- skip (delete) exactly once
      end
    end
  end

  if skipIdx then
    for i = 1, skipIdx do
      keyChart[i].removed = true
    end
  end
end

-- Mirror of applyStart for the end of the map: remove the trailing notes after
-- the last break (in the second half) that is longer than the portion still to
-- play. That break then becomes a skippable outro.
local function applyEnd(keyChart, mapEnd, mapMid, minBreak)
  if #keyChart < 2 then
    return
  end

  local skipIdx
  for i = #keyChart - 1, 1, -1 do
    local note = keyChart[i]
    if note.startTime <= mapMid then
      break
    end -- only the second half
    local gap = keyChart[i + 1].startTime - note.endTime
    if gap >= minBreak then
      local R = mapEnd - keyChart[i + 1].startTime -- segment left to play
      local B = gap                             -- this break
      if B > R then
        skipIdx = i
        break -- skip (delete) exactly once
      end
    end
  end

  if skipIdx then
    for i = skipIdx + 1, #keyChart do
      keyChart[i].removed = true
    end
  end
end

---@param config table
---@param chart ncdk2.Chart
function BreakToIntro:apply(config, chart)
  local keyChart = {}
  local new_notes = Notes()

  for _, lnote in ipairs(chart.notes:getLinkedNotes()) do
    local inputType, inputIndex = InputMode:splitInput(lnote:getColumn())
    if inputType == "key" then
      if lnote.startNote.type ~= "ignore" then --exclude all "ignore" notes
        if lnote.endNote and lnote.endNote.type == "ignore" then
          lnote.startNote.type = "note"
          lnote:unlink()
          lnote.endNote = nil
        end
        local n = {}

        n.lData = lnote
        n.startNote = lnote.startNote
        n.endNote = lnote.endNote
        n.startTime = lnote:getStartTime()
        n.endTime = lnote:getEndTime()
        n.column = inputIndex

        keyChart[#keyChart + 1] = n
      end
    else
      new_notes:insert(lnote.startNote)
      if lnote.endNote then
        new_notes:insert(lnote.endNote)
      end
    end
  end
  chart.notes = new_notes

  if #keyChart >= 2 then
    table.sort(keyChart, function(a, b)
      return a.startTime < b.startTime
    end)

    local mapStart = keyChart[1].startTime
    local mapEnd = keyChart[#keyChart].startTime
    local mapDur = mapEnd - mapStart
    local mapMid = mapStart + mapDur / 2
    local minBreak = 3 -- seconds

    if config.value == "start" or config.value == "both" then
      applyStart(keyChart, mapStart, mapMid, minBreak)
    end
    if config.value == "end" or config.value == "both" then
      applyEnd(keyChart, mapEnd, mapMid, minBreak)
    end
  end

  for _, n in ipairs(keyChart) do
    if not n.removed then
      chart.notes:insertLinked(n.lData)
    end
  end

  chart:compute()
end

return BreakToIntro

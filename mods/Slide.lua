local Modifier = require("sphere.models.ModifierModel.Modifier")
local FixMap = require("mods.FixMap")
local Notes = require("ncdk2.notes.Notes")
local InputMode = require("ncdk.InputMode")

---@class sphere.Slide: sphere.Modifier
---@operator call: sphere.Slide
local Slide = Modifier + {}

Slide.name = "Slide"

Slide.defaultValue = 5
Slide.values = {}

for i = 1, 30 do
  table.insert(Slide.values, i)
end

Slide.description = "Slide all notes 1 column to the right every 'value' seconds"

---@param config table
---@return string
---@return string
function Slide:getString(config)
  return "SLD", tostring(config.value)
end

---@param config table
function Slide:apply(config, chart)
  local interval = config.value
  local sj = FixMap:findShortestJack(chart)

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

  local keyCount = chart.inputMode.key

  for _, n in ipairs(keyChart) do
    -- 0..x -> +0, x..2x -> +1, 2x..3x -> +2, ... (wraps around)
    local shift = math.floor(n.startTime / interval)
    local newColumn = ((n.column - 1 + shift) % keyCount) + 1

    n.column = newColumn
    n.lData:setColumn("key" .. newColumn)
  end

  FixMap:applyFix(chart, keyChart, sj)
end

return Slide

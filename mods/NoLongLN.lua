local Modifier = require("sphere.models.ModifierModel.Modifier")
local FixMap = require("mods.FixMap")
local Notes = require("ncdk2.notes.Notes")
local InputMode = require("ncdk.InputMode")

---@class sphere.NoLongLN: sphere.Modifier
---@operator call: sphere.NoLongLN
local NoLongLN = Modifier + {}

NoLongLN.name = "NoLongLN"

NoLongLN.defaultValue = 10
NoLongLN.values = {}

for i = 1, 60 do
  table.insert(NoLongLN.values, i)
end

NoLongLN.description = "Make all long notes shorter than 'value' seconds"

---@param config table
---@return string
---@return string
function NoLongLN:getString(config)
  return "NLO", tostring(config.value)
end

---@param config table
function NoLongLN:apply(config, chart)
  local maxDuration = config.value
  local sj = FixMap:findShortestJack(chart)

  local layer = chart.layers.main
  local visual = layer.visuals.main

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

  for _, n in ipairs(keyChart) do
    if n.endNote then
      local duration = n.endTime - n.startTime
      if duration > maxDuration then
        local newEndTime = n.startTime + maxDuration
        local p = layer:getPoint(newEndTime)
        local vp = visual:newPoint(p)

        n.endNote.visualPoint = vp
        n.endTime = newEndTime
      end
    end
  end

  FixMap:applyFix(chart, keyChart, sj)
end

return NoLongLN

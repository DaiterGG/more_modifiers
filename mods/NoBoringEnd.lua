local Modifier = require("sphere.models.ModifierModel.Modifier")
local Notes = require("ncdk2.notes.Notes")
local InputMode = require("ncdk.InputMode")

---@class sphere.NoBoringEnd: sphere.Modifier
---@operator call: sphere.NoBoringEnd
local NoBoringEnd = Modifier + {}

NoBoringEnd.name = "NoBoringEnd"
NoBoringEnd.shortName = "NBE"

NoBoringEnd.defaultValue = 5
NoBoringEnd.values = {}

for i = 1, 10 do
  table.insert(NoBoringEnd.values, i)
end
for i = 20, 60, 10 do
  table.insert(NoBoringEnd.values, i)
end

NoBoringEnd.description = [[
Remove every note after the last chord in the last 'value'% of the map
]]

---@param config table
---@return string
---@return string
function NoBoringEnd:getString(config)
  return "NBE", tostring(config.value)
end

---@param config table
---@param chart ncdk2.Chart
function NoBoringEnd:apply(config, chart)
  local keyChart = {}
  local new_notes = Notes()

  for _, lnote in ipairs(chart.notes:getLinkedNotes()) do
    local inputType, inputIndex = InputMode:splitInput(lnote:getColumn())
    if inputType == "key" then
      if lnote.startNote.type ~= "ignore" then -- exclude all "ignore" notes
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

  if #keyChart == 0 then
    chart:compute()
    return
  end

  table.sort(keyChart, function(a, b)
    return a.startTime < b.startTime
  end)

  local mapStart = keyChart[1].startTime
  local mapEnd = keyChart[#keyChart].startTime
  local mapDuration = mapEnd - mapStart
  local regionStart = mapEnd - (mapDuration * config.value / 100)

  -- Find the last chord (>= 2 notes sharing the same start time)
  -- inside the last 'value'% of the map.
  local lastChordTime
  local i = 1
  while i <= #keyChart do
    local time = keyChart[i].startTime
    local j = i
    while j <= #keyChart and keyChart[j].startTime == time do
      j = j + 1
    end
    if j - i >= 2 and time >= regionStart then
      lastChordTime = time
    end
    i = j
  end

  local cutTime = lastChordTime or regionStart
  local removeAtCut = lastChordTime == nil

  for _, n in ipairs(keyChart) do
    local remove
    if removeAtCut then
      remove = n.startTime >= cutTime
    else
      remove = n.startTime > cutTime
    end
    if not remove then
      chart.notes:insertLinked(n.lData)
    end
  end

  chart:compute()
end

return NoBoringEnd

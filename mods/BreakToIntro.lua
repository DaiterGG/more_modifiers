local Modifier = require("sphere.models.ModifierModel.Modifier")
local Notes = require("ncdk2.notes.Notes")
local InputMode = require("ncdk.InputMode")

---@class sphere.BreakToIntro: sphere.Modifier
---@operator call: sphere.BreakToIntro
local BreakToIntro = Modifier + {}

BreakToIntro.name = "BreakToIntro"
BreakToIntro.shortName = "BTI"

BreakToIntro.description = [[
If the first section lasts for 'some' seconds
then a break lasts for more than 'some' seconds,
remove the start and turn the break into a skippable intro
]]

---@param config table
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
    local minBreak = 4 -- seconds

    -- scan the breaks in the first half of the map; the segment counts
    -- all previous notes AND breaks, since the player played through all of
    -- it without a skip. delete at most once.
    local skipIdx
    for i = 1, #keyChart - 1 do
      local note = keyChart[i]
      if note.startTime >= mapMid then
        break
      end -- only the first half
      local gap = keyChart[i + 1].startTime - note.endTime
      if gap >= minBreak then
        local S = note.endTime - mapStart -- segment so far (notes + previous breaks)
        local B = gap                 -- this break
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

  for _, n in ipairs(keyChart) do
    if not n.removed then
      chart.notes:insertLinked(n.lData)
    end
  end

  chart:compute()
end

return BreakToIntro

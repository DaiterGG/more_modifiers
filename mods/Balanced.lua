local Modifier = require("sphere.models.ModifierModel.Modifier")
local FixMap = require("mods.FixMap")
local Notes = require("ncdk2.notes.Notes")
local InputMode = require("ncdk.InputMode")

---@class sphere.Balanced: sphere.Modifier
---@operator call: sphere.Balanced
local Balanced = Modifier + {}

Balanced.name = "Balanced"

Balanced.defaultValue = 80
Balanced.values = {}

for i = 1, 10 do
	table.insert(Balanced.values, i * 10) -- [10, 20, ..., 100]
end

Balanced.description = "Every column has at least 'value'% of the notes of the highest density column"

---@param config table
---@return string
---@return string
function Balanced:getString(config)
	return "BLD", tostring(config.value)
end

---@param config table
function Balanced:apply(config, chart)
	local ratio = config.value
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

	if keyCount < 2 or #keyChart == 0 then
		for _, n in ipairs(keyChart) do
			chart.notes:insertLinked(n.lData)
		end
		chart:compute()
		return
	end

	-- ------------------------------------------------------------------
	-- 1. Count density per column
	-- ------------------------------------------------------------------
	local density = {}
	for i = 1, keyCount do
		density[i] = 0
	end
	for _, n in ipairs(keyChart) do
		density[n.column] = density[n.column] + 1
	end

	local maxDensity = 0
	for i = 1, keyCount do
		if density[i] > maxDensity then
			maxDensity = density[i]
		end
	end
	local target = math.ceil(maxDensity * ratio / 100)

	-- song bounds (note start times)
	local songStart = math.huge
	local songEnd = -math.huge
	for _, n in ipairs(keyChart) do
		if n.startTime < songStart then
			songStart = n.startTime
		end
		if n.startTime > songEnd then
			songEnd = n.startTime
		end
	end

	-- notes per column, sorted by startTime
	local columnNotes = {}
	for i = 1, keyCount do
		columnNotes[i] = {}
	end
	for _, n in ipairs(keyChart) do
		columnNotes[n.column][#columnNotes[n.column] + 1] = n
	end
	for i = 1, keyCount do
		table.sort(columnNotes[i], function(a, b)
			return a.startTime < b.startTime
		end)
	end

	local function findHighest()
		local best = 1
		for i = 2, keyCount do
			if density[i] > density[best] then
				best = i
			end
		end
		return best
	end

	local function findLowest()
		local best = 1
		for i = 2, keyCount do
			if density[i] < density[best] then
				best = i
			end
		end
		return best
	end

	-- first note in a sorted column list with startTime >= t
	local function firstAtOrAfter(list, t)
		local lo, hi = 1, #list
		while lo <= hi do
			local mid = math.floor((lo + hi) / 2)
			if list[mid].startTime < t then
				lo = mid + 1
			else
				hi = mid - 1
			end
		end
		if lo > #list then
			return nil
		end
		return lo
	end

	-- true if column L already occupies any of the exact times this note does
	local function conflicts(L, note)
		for _, m in ipairs(columnNotes[L]) do
			if m.startTime == note.startTime then
				return true
			end
			if m.endTime == note.startTime then
				return true
			end
			if note.endNote then
				if m.startTime == note.endTime then
					return true
				end
				if m.endTime == note.endTime then
					return true
				end
			end
		end
		return false
	end

	-- ------------------------------------------------------------------
	-- 2. Donate from highest density column to lowest density column,
	--    picking notes by binary search over the song:
	--    middle -> middle of each half -> middle of each quarter -> ...
	-- ------------------------------------------------------------------
	local maxDepth = 16
	local queue = { { 0, 1, 0 } } -- {intervalLo, intervalHi, depth}
	local queueHead = 1

	while true do
		local H = findHighest()
		local L = findLowest()

		if density[L] >= target then
			break
		end
		-- already optimally balanced for integer counts (range <= 1)
		if density[H] - density[L] <= 1 then
			break
		end
		if H == L then
			break
		end

		local interval = queue[queueHead]
		if not interval then
			break
		end
		queueHead = queueHead + 1

		local lo, hi, depth = interval[1], interval[2], interval[3]
		if depth < maxDepth then
			local mid = (lo + hi) / 2

			table.insert(queue, { lo, mid, depth + 1 })
			table.insert(queue, { mid, hi, depth + 1 })

			local probeTime = songStart + (songEnd - songStart) * mid

			local idx = firstAtOrAfter(columnNotes[H], probeTime)
			if idx then
				local note = columnNotes[H][idx]
				if note.startTime - probeTime >= 1 then
				-- the closest note is too far after the probe -> donating it would
				-- pile up notes, skip this target and use the next one in the search
				elseif not conflicts(L, note) then
					note.column = L
					note.lData:setColumn("key" .. L)

					table.remove(columnNotes[H], idx)
					columnNotes[L][#columnNotes[L] + 1] = note
					table.sort(columnNotes[L], function(a, b)
						return a.startTime < b.startTime
					end)

					density[H] = density[H] - 1
					density[L] = density[L] + 1
				else
				end
			else
			end
		else
		end
	end

	FixMap:applyFix(chart, keyChart, sj)
end

return Balanced

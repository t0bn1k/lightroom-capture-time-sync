--[[----------------------------------------------------------------------------
OffsetCalc.lua
Pure calculation, no Lightroom dependencies (Lua 5.1 compatible).

Idea: when one photographer alternates between two camera bodies, the two
cameras never fire at the same instant. We look for the clock offset at which
no shot of the second camera lands within a small time window of a shot of the
reference camera - while the two cameras still interleave closely (otherwise
"shift it far away" would always be conflict-free).

Part of Capture Time Sync - https://github.com/t0bn1k/lightroom-capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local OffsetCalc = {}

local function sortedCopy(t)
	local c = {}
	for i = 1, #t do c[i] = t[i] end
	table.sort(c)
	return c
end

-- first index i with ref[i] >= x (binary search)
local function lowerBound(ref, x)
	local lo, hi = 1, #ref + 1
	while lo < hi do
		local mid = math.floor((lo + hi) / 2)
		if ref[mid] < x then lo = mid + 1 else hi = mid end
	end
	return lo
end

--- Number of shots of `other` that, shifted by `offset`, lie within `window`
--- seconds of a shot of `ref`. Both lists must be sorted.
function OffsetCalc.countNear(ref, other, offset, window)
	local n = 0
	for i = 1, #other do
		local x = other[i] + offset
		local j = lowerBound(ref, x - window)
		if j <= #ref and ref[j] <= x + window then n = n + 1 end
	end
	return n
end

--[[
Estimate the offset of camera `otherTimes` relative to `refTimes`.
Times are seconds on any common base.

opts (all optional):
  range        search range in seconds (+/-), default 900
  step         step size in seconds, default 0.5
  windows      list of minimum gaps to try, default {3, 2, 1, 0.5}
  nearWindow   seconds that count as "interleaved", default 30
  minNear      minimum share of interleaved shots, default 0.15
  yield        optional function called regularly (e.g. LrTasks.yield)

Returns a table:
  found = true:
    offset       whole seconds to ADD to the other camera's times
    from, to     conflict-free range (seconds)
    window       minimum gap that was achieved
    nearShare    share of interleaved shots (0..1)
    ambiguous    true if other ranges fit almost as well
    alternatives list of {from, to, center, near}
  found = false:
    reason       'empty' | 'simultaneous'
    bestOffset   offset with the fewest conflicts (low confidence)
    minConflicts
]]
function OffsetCalc.estimate(refTimes, otherTimes, opts)
	opts = opts or {}
	local range = opts.range or 900
	local step = opts.step or 0.5
	local windows = opts.windows or { 3, 2, 1, 0.5 }
	local nearWindow = opts.nearWindow or 30
	local minNear = opts.minNear or 0.15
	local yield = opts.yield -- optional callback, e.g. LrTasks.yield, to keep the UI responsive

	local ref = sortedCopy(refTimes)
	local other = sortedCopy(otherTimes)
	if #ref == 0 or #other == 0 then
		return { found = false, reason = 'empty' }
	end

	local steps = math.floor(range / step)

	for _, window in ipairs(windows) do
		-- collect conflict-free ranges
		local ranges, current = {}, nil
		for s = -steps, steps do
			local v = s * step
			if yield and s % 100 == 0 then yield() end
			if OffsetCalc.countNear(ref, other, v, window) == 0 then
				if current then current.to = v else current = { from = v, to = v } end
			elseif current then
				ranges[#ranges + 1] = current
				current = nil
			end
		end
		if current then ranges[#ranges + 1] = current end

		-- rate ranges by how closely the cameras interleave
		local candidates = {}
		for _, r in ipairs(ranges) do
			r.center = (r.from + r.to) / 2
			r.near = OffsetCalc.countNear(ref, other, r.center, nearWindow) / #other
			if r.near >= minNear then candidates[#candidates + 1] = r end
		end

		if #candidates > 0 then
			table.sort(candidates, function(a, b) return a.near > b.near end)
			local best = candidates[1]
			-- refine the edges of the best range with a finer step
			local fine = step / 5
			local function free(v) return OffsetCalc.countNear(ref, other, v, window) == 0 end
			local f = best.from
			while free(f - fine) and f - fine > best.from - step do f = f - fine end
			local t = best.to
			while free(t + fine) and t + fine < best.to + step do t = t + fine end
			best.from, best.to, best.center = f, t, (f + t) / 2
			local alternatives = {}
			for i = 2, #candidates do
				if candidates[i].near >= best.near * 0.8 then
					alternatives[#alternatives + 1] = candidates[i]
				end
			end
			return {
				found = true,
				offset = math.floor(best.center + 0.5),
				from = best.from,
				to = best.to,
				window = window,
				nearShare = best.near,
				ambiguous = #alternatives > 0,
				alternatives = alternatives,
			}
		end
	end

	-- nothing conflict-free: probably two photographers shooting simultaneously
	local minConflicts, bestOffset = math.huge, 0
	for s = -steps, steps do
		local v = s * step
		if yield and s % 100 == 0 then yield() end
		local c = OffsetCalc.countNear(ref, other, v, 0.5)
		if c < minConflicts then minConflicts, bestOffset = c, v end
	end
	return {
		found = false,
		reason = 'simultaneous',
		bestOffset = bestOffset,
		minConflicts = minConflicts,
	}
end

--[[
Check pairs: the camera switches with the smallest gap after correction -
the quickest places to verify the result visually.
refItems / otherItems: lists of { time = <seconds>, ... }
Returns list of { before, after, beforeIsRef, beforeTime, afterTime, gap }, total switches
]]
function OffsetCalc.checkPairs(refItems, otherItems, offset, count, minSpacing)
	count = count or 3
	minSpacing = minSpacing or 300
	local all = {}
	for _, it in ipairs(refItems) do all[#all + 1] = { item = it, time = it.time, isRef = true } end
	for _, it in ipairs(otherItems) do all[#all + 1] = { item = it, time = it.time + offset, isRef = false } end
	table.sort(all, function(a, b) return a.time < b.time end)

	local switches = {}
	for i = 1, #all - 1 do
		local a, b = all[i], all[i + 1]
		if a.isRef ~= b.isRef then
			switches[#switches + 1] = {
				before = a.item, after = b.item,
				beforeIsRef = a.isRef,
				beforeTime = a.time, afterTime = b.time,
				gap = b.time - a.time,
			}
		end
	end
	table.sort(switches, function(a, b) return a.gap < b.gap end)

	local picked = {}
	for _, s in ipairs(switches) do
		local tooClose = false
		for _, p in ipairs(picked) do
			if math.abs(p.beforeTime - s.beforeTime) < minSpacing then tooClose = true break end
		end
		if not tooClose then picked[#picked + 1] = s end
		if #picked >= count then break end
	end
	table.sort(picked, function(a, b) return a.beforeTime < b.beforeTime end)
	return picked, #switches
end

--[[
Examples to check a result by eye: photos of the other camera that, shifted
by `offset`, land between two photos of the reference camera.
The tightest ones are picked (the reference photos closest together), at
least `minSpacing` seconds apart, so they come from different parts of the day.
refItems / otherItems: lists of { time = <seconds>, ... }, sorted by time
Returns list of { prev, item, next, time } sorted by time; time is the
shifted time of item.
]]
function OffsetCalc.examples(refItems, otherItems, offset, count, minSpacing)
	count = count or 2
	minSpacing = minSpacing or 300
	local refTimes = {}
	for i, it in ipairs(refItems) do refTimes[i] = it.time end

	local candidates = {}
	for _, it in ipairs(otherItems) do
		local t = it.time + offset
		local i = lowerBound(refTimes, t)
		local prev, nxt = refItems[i - 1], refItems[i]
		if prev and nxt and prev.time < t and t < nxt.time then
			candidates[#candidates + 1] = { prev = prev, item = it, next = nxt, time = t, span = nxt.time - prev.time }
		end
	end
	table.sort(candidates, function(a, b) return a.span < b.span end)

	local picked = {}
	for _, c in ipairs(candidates) do
		local tooClose = false
		for _, p in ipairs(picked) do
			if math.abs(p.time - c.time) < minSpacing then tooClose = true break end
		end
		if not tooClose then picked[#picked + 1] = c end
		if #picked >= count then break end
	end
	table.sort(picked, function(a, b) return a.time < b.time end)
	return picked
end

--[[
Confidence of a found offset, in words instead of numbers.
Returns level, reason:
  'high',   nil          one clear range, gap >= 2 s, cameras interleave often
  'medium', 'fewSwitches' clear range, but the cameras rarely interleave
  'medium', 'smallGap'   clear range, but photos of both cameras come close
  'low',    'ambiguous'  other offsets fit almost as well
  'low',    'tinyGap'    only conflict-free with a gap below 1 s
  nil                    no offset found
]]
function OffsetCalc.confidence(result)
	if not result or not result.found then return nil end
	if result.ambiguous then return 'low', 'ambiguous' end
	if result.window < 1 then return 'low', 'tinyGap' end
	if result.window < 2 then return 'medium', 'smallGap' end
	if result.nearShare < 0.3 then return 'medium', 'fewSwitches' end
	return 'high', nil
end

return OffsetCalc

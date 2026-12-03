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
How the search works: a shot `x` of the other camera, shifted by `v`, clashes
with a shot `r` of the reference camera when |x + v - r| <= window, that is
when the difference d = r - x lies within `window` of v. So the conflict-free
offsets are exactly the gaps between all differences d that are wider than
2 * window. Collecting the differences once is much cheaper than trying every
offset, which is what makes a search over many hours possible.
]]

local BIN = 0.5 -- seconds; below the narrowest gap that counts (2 * 0.5 s)
local GRID = 30 -- seconds between the points of the rough interleave estimate
local SAMPLE = 200 -- photos used for the rough interleave estimate
local MIN_WIDTH = 0.5 -- seconds; narrower conflict-free ranges are chance, not a fit

-- The differences ref - other within +/-limit, as a sorted list of
-- { lo, hi }: smallest and largest difference of each occupied BIN.
-- Gaps inside one bin are narrower than any gap that counts.
local function differenceBins(ref, other, limit, yield)
	local lo, hi = {}, {}
	local kmin, kmax = math.huge, -math.huge
	for i = 1, #other do
		if yield and i % 50 == 0 then yield() end
		local x = other[i]
		local j = lowerBound(ref, x - limit)
		while j <= #ref and ref[j] <= x + limit do
			local d = ref[j] - x
			local k = math.floor(d / BIN)
			local l = lo[k]
			if not l then
				lo[k], hi[k] = d, d
				if k < kmin then kmin = k end
				if k > kmax then kmax = k end
			elseif d < l then
				lo[k] = d
			elseif d > hi[k] then
				hi[k] = d
			end
			j = j + 1
		end
	end
	local bins = {}
	for k = kmin, kmax do
		if lo[k] then bins[#bins + 1] = { lo[k], hi[k] } end
	end
	return bins
end

-- Conflict-free offset ranges for `window`, within +/-range (open intervals),
-- at least MIN_WIDTH wide.
local function freeRanges(bins, window, range)
	local ranges = {}
	local function add(a, b)
		a, b = math.max(a, -range), math.min(b, range)
		if b - a >= MIN_WIDTH then ranges[#ranges + 1] = { from = a, to = b } end
	end
	local prev = -math.huge
	for _, b in ipairs(bins) do
		add(prev + window, b[1] - window)
		prev = b[2]
	end
	add(prev + window, math.huge)
	return ranges
end

-- Rough upper bound of the interleave share at any offset, from a sample of
-- the other camera on a GRID: a shot near a reference shot at offset v is
-- within nearWindow + GRID of both grid points around v. Exact for the
-- sample; for all photos it is an estimate, so the caller allows some slack.
-- Only used to skip ranges that cannot interleave enough, the share itself
-- is counted exactly.
local function nearBound(ref, other, range, nearWindow, yield)
	local sample = other
	if #other > SAMPLE then
		sample = {}
		for i = 1, SAMPLE do sample[i] = other[math.floor((i - 0.5) * #other / SAMPLE) + 1] end
	end
	local reach = nearWindow + GRID
	local counts, stamp = {}, {}
	for i, x in ipairs(sample) do
		if yield and i % 20 == 0 then yield() end
		local j = lowerBound(ref, x - range - reach - GRID)
		while j <= #ref and ref[j] <= x + range + reach + GRID do
			local d = ref[j] - x
			for k = math.ceil((d - reach) / GRID), math.floor((d + reach) / GRID) do
				if stamp[k] ~= i then
					stamp[k] = i
					counts[k] = (counts[k] or 0) + 1
				end
			end
			j = j + 1
		end
	end
	return function(v)
		local k = math.floor(v / GRID)
		return math.min(counts[k] or 0, counts[k + 1] or 0) / #sample
	end
end

-- how often the camera changes in the merged sequence of both (sorted) lists
-- when `other` is shifted by `offset`
local function switchCount(ref, other, offset)
	local i, j, last, n = 1, 1, nil, 0
	while i <= #ref or j <= #other do
		local cam
		if j > #other or (i <= #ref and ref[i] <= other[j] + offset) then
			cam, i = 1, i + 1
		else
			cam, j = 2, j + 1
		end
		if last and cam ~= last then n = n + 1 end
		last = cam
	end
	return n
end

--[[
Estimate the offset of camera `otherTimes` relative to `refTimes`.
Times are seconds on any common base.

opts (all optional):
  range        search range in seconds (+/-), default 900
  windows      list of minimum gaps to try, default {3, 2, 1, 0.5}
  nearWindow   seconds that count as "interleaved", default 30
  minNear      minimum share of interleaved shots, default 0.15
  guessRange   range (+/-) for the best guess if nothing is conflict-free,
               default min(range, 900)
  yield        optional function called regularly (e.g. LrTasks.yield)

Returns a table:
  found = true:
    offset       whole seconds to ADD to the other camera's times
    from, to     conflict-free range (seconds)
    window       minimum gap that was achieved
    nearShare    share of interleaved shots (0..1)
    ambiguous    true if other ranges fit almost as well
    alternatives list of {from, to, center, offset, near}
    runnerUp     the next best range (as in alternatives), or nil
    switches     how often the camera changes in the corrected sequence
  found = false:
    reason       'empty' | 'simultaneous'
    bestOffset   offset with the fewest conflicts (low confidence)
    minConflicts
]]
function OffsetCalc.estimate(refTimes, otherTimes, opts)
	opts = opts or {}
	local range = opts.range or 900
	local windows = opts.windows or { 3, 2, 1, 0.5 }
	local nearWindow = opts.nearWindow or 30
	local minNear = opts.minNear or 0.15
	local guessRange = opts.guessRange or math.min(range, 900)
	local yield = opts.yield -- optional callback, e.g. LrTasks.yield, to keep the UI responsive

	local ref = sortedCopy(refTimes)
	local other = sortedCopy(otherTimes)
	if #ref == 0 or #other == 0 then
		return { found = false, reason = 'empty' }
	end

	local maxWindow = 0
	for _, w in ipairs(windows) do maxWindow = math.max(maxWindow, w) end
	local bins = differenceBins(ref, other, range + maxWindow + BIN, yield)
	local bound = nearBound(ref, other, range, nearWindow, yield)

	for _, window in ipairs(windows) do
		-- conflict-free ranges where the cameras interleave closely enough
		local candidates, counted = {}, 0
		for i, r in ipairs(freeRanges(bins, window, range)) do
			if yield and i % 200 == 0 then yield() end
			r.center = (r.from + r.to) / 2
			-- the correction shifts by whole seconds, so the range must hold
			-- a whole second: the one closest to its center
			local first, last = math.floor(r.from) + 1, math.ceil(r.to) - 1
			r.offset = math.max(first, math.min(last, math.floor(r.center + 0.5)))
			-- the sample may miss a few photos, hence some slack
			if first <= last and bound(r.offset) >= minNear * 0.8 then
				r.near = OffsetCalc.countNear(ref, other, r.offset, nearWindow) / #other
				if r.near >= minNear then candidates[#candidates + 1] = r end
				counted = counted + 1
				if yield and counted % 10 == 0 then yield() end
			end
		end

		if #candidates > 0 then
			table.sort(candidates, function(a, b) return a.near > b.near end)
			local best = candidates[1]
			local alternatives = {}
			for i = 2, #candidates do
				if candidates[i].near >= best.near * 0.8 then
					alternatives[#alternatives + 1] = candidates[i]
				end
			end
			return {
				found = true,
				offset = best.offset,
				from = best.from,
				to = best.to,
				window = window,
				nearShare = best.near,
				ambiguous = #alternatives > 0,
				alternatives = alternatives,
				runnerUp = candidates[2],
				switches = switchCount(ref, other, best.offset),
			}
		end
	end

	-- nothing conflict-free: probably two photographers shooting simultaneously
	local step = 0.5
	local steps = math.floor(guessRange / step)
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

--- If an offset is close to whole or half hours (at least half an hour),
--- the camera's time zone or daylight saving time is probably set wrong.
--- Returns that part in seconds (e.g. 3600), or nil.
function OffsetCalc.timeZonePart(offset, tolerance)
	tolerance = tolerance or 300
	local half = 1800
	local tz = math.floor(offset / half + 0.5) * half
	if tz ~= 0 and math.abs(offset - tz) <= tolerance then return tz end
	return nil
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
  'high',   nil           one clear range, gap >= 2 s, the camera changes
                          at least 40 times, no other range comes close
  'medium', 'smallShoot'  the camera changes only 20 to 39 times
  'medium', 'smallGap'    photos of both cameras come within 2 s
  'medium', 'fewSwitches' the cameras rarely interleave
  'medium', 'rival'       another range fits not quite as well (>= 70 %)
  'low',    'ambiguous'   other ranges fit almost as well (>= 80 %)
  'low',    'tinyGap'     only conflict-free with a gap below 1 s
  'low',    'smallShoot'  the camera changes fewer than 20 times
  nil                     no offset found
Thresholds from synthetic shoots searched over +/-14 h: with fewer than 20
changes most results were wrong, with 40 and more and the runner-up below
70 % none was.
]]
OffsetCalc.SWITCHES_HIGH = 40
OffsetCalc.SWITCHES_LOW = 20
local RIVAL = 0.7

function OffsetCalc.confidence(result)
	if not result or not result.found then return nil end
	local switches = result.switches or math.huge
	if result.ambiguous then return 'low', 'ambiguous' end
	if result.window < 1 then return 'low', 'tinyGap' end
	if switches < OffsetCalc.SWITCHES_LOW then return 'low', 'smallShoot' end
	if result.window < 2 then return 'medium', 'smallGap' end
	if result.nearShare < 0.3 then return 'medium', 'fewSwitches' end
	if switches < OffsetCalc.SWITCHES_HIGH then return 'medium', 'smallShoot' end
	if result.runnerUp and result.runnerUp.near >= RIVAL * result.nearShare then return 'medium', 'rival' end
	return 'high', nil
end

return OffsetCalc

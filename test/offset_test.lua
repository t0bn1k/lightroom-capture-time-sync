--[[
Tests for OffsetCalc with synthetic data. Run from the repository root:
    lua test/offset_test.lua
Works with Lua 5.1 - 5.4 (and LuaJIT).
]]
package.path = './CaptureTimeSync.lrplugin/?.lua;' .. package.path
local OffsetCalc = require 'OffsetCalc'
local ExifArgs = require 'ExifArgs'

local failures = 0
local function check(name, cond, msg)
	if cond then
		print('ok    ' .. name)
	else
		failures = failures + 1
		print('FAIL  ' .. name .. (msg and (' - ' .. msg) or ''))
	end
end

-- simple deterministic pseudo random generator (no dependency on math.random)
local seed = 12345
local function rnd()
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed / 2147483648
end

--[[ One photographer, two bodies: alternating bursts.
Camera B's clock is off by `trueOffset` seconds (B shows time + trueOffset). ]]
local function singleShooter(trueOffset, bursts)
	local a, b = {}, {}
	local t = 0
	for i = 1, bursts do
		local useA = rnd() < 0.5
		local n = 1 + math.floor(rnd() * 12)
		for _ = 1, n do
			if useA then a[#a + 1] = t else b[#b + 1] = t + trueOffset end
			t = t + 0.2 + rnd() * 1.5
		end
		t = t + 4 + rnd() * 40 -- switching bodies / changing the pose
	end
	return a, b
end

-- 1) single shooter, B ahead by 60 s -> expected offset -60
do
	local a, b = singleShooter(60, 300)
	local r = OffsetCalc.estimate(a, b)
	check('single shooter +60 s found', r.found)
	check('single shooter +60 s offset', r.found and math.abs(r.offset + 60) <= 1,
		'got ' .. tostring(r.offset))
end

-- 2) single shooter, B behind by 7 min 13 s -> expected +433
do
	local a, b = singleShooter(-433, 300)
	local r = OffsetCalc.estimate(a, b)
	check('single shooter -433 s offset', r.found and math.abs(r.offset - 433) <= 1,
		'got ' .. tostring(r.offset))
end

-- 3) two photographers firing at the same moments -> no conflict-free offset
do
	local a, b = {}, {}
	local t = 0
	for _ = 1, 400 do
		a[#a + 1] = t
		b[#b + 1] = t + 0.3 + 25 -- simultaneous, B clock 25 s ahead
		t = t + 1 + rnd() * 3
	end
	local r = OffsetCalc.estimate(a, b)
	check('simultaneous shooters not found', not r.found and r.reason == 'simultaneous',
		'found=' .. tostring(r.found))
end

-- 3b) wide search: a camera set to the wrong time zone or daylight saving time
do
	local WIDE = 14 * 3600
	for _, trueOffset in ipairs { 3600 + 73, -3600 + 12, -7200 - 20, 9 * 3600 - 41, 60 } do
		local a, b = singleShooter(trueOffset, 300)
		local r = OffsetCalc.estimate(a, b, { range = WIDE })
		-- the true offset lies somewhere in the conflict-free range, a few s wide
		check('wide search ' .. trueOffset .. ' s',
			r.found and math.abs(r.offset + trueOffset) <= 3 and OffsetCalc.confidence(r) == 'high',
			'got ' .. tostring(r.offset) .. ' ' .. tostring(OffsetCalc.confidence(r)))
	end
	local a, b = {}, {}
	local t = 0
	for _ = 1, 400 do
		a[#a + 1] = t
		b[#b + 1] = t + 0.3 + 3600
		t = t + 1 + rnd() * 3
	end
	local r = OffsetCalc.estimate(a, b, { range = WIDE })
	check('wide search simultaneous not found', not r.found and r.reason == 'simultaneous')
end

-- 3c) a conflict-free range must have some width: a gap of a few ms is chance
do
	-- with a 4.999 s gap only offsets 9.999..10.001 s are conflict-free
	local r = OffsetCalc.estimate({ 0, 10, 20 }, { 5, 15.002 }, { range = 10, windows = { 4.999 }, minNear = 0 })
	check('sliver of a range ignored', not r.found, 'found ' .. tostring(r.offset))
end

-- 3c2) the offset is whole seconds and itself conflict-free, also when the
-- camera records whole seconds only (no sub-seconds)
do
	local bad = 0
	for n = 1, 30 do
		local a, b = singleShooter(math.floor((rnd() - 0.5) * 1600), 20 + n * 5)
		for i = 1, #a do a[i] = math.floor(a[i]) end
		for i = 1, #b do b[i] = math.floor(b[i]) end
		local r = OffsetCalc.estimate(a, b)
		if r.found then
			table.sort(a); table.sort(b)
			if r.offset ~= math.floor(r.offset) or OffsetCalc.countNear(a, b, r.offset, r.window) > 0 then
				bad = bad + 1
			end
		end
	end
	check('offset conflict-free in whole seconds', bad == 0, bad .. ' of 30 conflict')
end

-- 3d) time zone part of an offset
do
	check('time zone +1 h', OffsetCalc.timeZonePart(3600 + 73) == 3600)
	check('time zone -2 h', OffsetCalc.timeZonePart(-7200 + 250) == -7200)
	check('time zone +5:30 h', OffsetCalc.timeZonePart(5.5 * 3600 - 30) == 5.5 * 3600)
	check('time zone not for 70 s', OffsetCalc.timeZonePart(70) == nil)
	check('time zone not for 1 h 10 min', OffsetCalc.timeZonePart(4200) == nil)
end

-- 4) empty input
do
	local r = OffsetCalc.estimate({}, { 1, 2, 3 })
	check('empty input', not r.found and r.reason == 'empty')
end

-- 5) check pairs respect the offset and spacing
do
	local a, b = singleShooter(60, 200)
	local ai, bi = {}, {}
	for i, t in ipairs(a) do ai[i] = { time = t } end
	for i, t in ipairs(b) do bi[i] = { time = t } end
	local pairs_, total = OffsetCalc.checkPairs(ai, bi, -60, 3, 300)
	check('check pairs count', #pairs_ == 3 and total > 3)
	local okGap = true
	for _, p in ipairs(pairs_) do if p.gap < 0 then okGap = false end end
	check('check pairs ordered', okGap)
end

-- 6) confidence in words
do
	local function r(t)
		t.found = true; t.ambiguous = t.ambiguous or false; t.switches = t.switches or 100
		return t
	end
	local lvl = OffsetCalc.confidence(r { window = 3, nearShare = 0.49 })
	check('confidence high', lvl == 'high')
	local l2, why2 = OffsetCalc.confidence(r { window = 3, nearShare = 0.2 })
	check('confidence few switches', l2 == 'medium' and why2 == 'fewSwitches')
	local l3, why3 = OffsetCalc.confidence(r { window = 1, nearShare = 0.5 })
	check('confidence small gap', l3 == 'medium' and why3 == 'smallGap')
	local l4, why4 = OffsetCalc.confidence(r { window = 3, nearShare = 0.5, ambiguous = true })
	check('confidence ambiguous', l4 == 'low' and why4 == 'ambiguous')
	local l5, why5 = OffsetCalc.confidence(r { window = 0.5, nearShare = 0.5 })
	check('confidence tiny gap', l5 == 'low' and why5 == 'tinyGap')
	local l6, why6 = OffsetCalc.confidence(r { window = 3, nearShare = 0.5, switches = 30 })
	check('confidence small shoot medium', l6 == 'medium' and why6 == 'smallShoot')
	local l7, why7 = OffsetCalc.confidence(r { window = 3, nearShare = 0.5, switches = 12 })
	check('confidence small shoot low', l7 == 'low' and why7 == 'smallShoot')
	local l8, why8 = OffsetCalc.confidence(r { window = 3, nearShare = 0.5, runnerUp = { near = 0.36 } })
	check('confidence rival', l8 == 'medium' and why8 == 'rival')
	check('confidence runner-up far behind', OffsetCalc.confidence(r { window = 3, nearShare = 0.5, runnerUp = { near = 0.3 } }) == 'high')
	check('confidence not found', OffsetCalc.confidence({ found = false }) == nil)
	local a, b = singleShooter(60, 200)
	check('confidence synthetic shoot', OffsetCalc.confidence(OffsetCalc.estimate(a, b)) == 'high')
end

-- 6b) small shoots searched over +/-14 h: "high" must be right
do
	local wrongHigh, total = 0, 0
	for _, bursts in ipairs { 20, 30, 40, 60, 80 } do
		for _ = 1, 25 do
			local trueOffset = math.floor((rnd() - 0.5) * 2 * 13 * 3600)
			local a, b = singleShooter(trueOffset, bursts)
			if #a > 0 and #b > 0 then
				local r = OffsetCalc.estimate(a, b, { range = 14 * 3600 })
				if OffsetCalc.confidence(r) == 'high' then
					total = total + 1
					if math.abs(r.offset + trueOffset) > 3 then wrongHigh = wrongHigh + 1 end
				end
			end
		end
	end
	check('small shoots: high is right', wrongHigh == 0, wrongHigh .. ' of ' .. total .. ' wrong')
end

-- 6c) camera changes in the corrected sequence
do
	local r = OffsetCalc.estimate({ 0, 1, 20, 21, 40 }, { 10, 30, 31 }, { range = 3, minNear = 0, windows = { 3 } })
	check('switch count', r.found and r.switches == 4, tostring(r.switches))
end

-- 7) ExifTool arguments
do
	local op, v = ExifArgs.shift(60)
	check('shift +60 s', op == '+=' and v == '0:01:00', op .. v)
	op, v = ExifArgs.shift(-3725)
	check('shift -3725 s', op == '-=' and v == '1:02:05', op .. v)
	op, v = ExifArgs.shift(0.4)
	check('shift rounds', op == '+=' and v == '0:00:00', op .. v)
	check('sidecar path', ExifArgs.sidecarPath('/a/b.c/TN4_3579.NEF') == '/a/b.c/TN4_3579.xmp')
	check('sidecar path no ext', ExifArgs.sidecarPath('/a/b.c/file') == '/a/b.c/file.xmp')

	local lines = ExifArgs.build({ '/x/TN4_1.xmp' }, { '/x/IMG_2.JPG' }, 60)
	local text = table.concat(lines, '|')
	check('args sidecar', text:find('-overwrite_original|-XMP-exif:DateTimeOriginal+=0:01:00|', 1, true) ~= nil, text)
	check('args sidecar has no EXIF', not text:sub(1, text.find(text, '-execute', 1, true)):find('-EXIF:', 1, true))
	check('args embedded', text:find('-EXIF:DateTimeOriginal+=0:01:00', 1, true) ~= nil)
	check('args files', text:find('|/x/TN4_1.xmp|-execute|', 1, true) ~= nil and text:find('|/x/IMG_2.JPG|-execute', 1, true) ~= nil)
	check('args empty list skipped', #ExifArgs.build({}, { '/x/a.jpg' }, -5) == 8)

	local failed = ExifArgs.failedFiles('    1 image files updated\nError: File not found - /x/TN4_9.xmp\n')
	check('failed files', failed['/x/TN4_9.xmp'] ~= nil)
end

-- examples: a photo of the other camera between two reference photos
do
	local ref = { { time = 0 }, { time = 10 }, { time = 1000 }, { time = 1004 }, { time = 5000 } }
	local other = { { time = -59 }, { time = 942 }, { time = 4000 } }
	local ex = OffsetCalc.examples(ref, other, 60, 2, 300)
	check('examples count', #ex == 2, tostring(#ex))
	check('examples sorted, tightest picked', ex[1].prev.time == 0 and ex[2].prev.time == 1000 and ex[2].next.time == 1004)
	check('examples shifted time', ex[2].time == 1002)
end

print(failures == 0 and '\nAll tests passed.' or ('\n' .. failures .. ' test(s) failed.'))
os.exit(failures == 0 and 0 or 1)

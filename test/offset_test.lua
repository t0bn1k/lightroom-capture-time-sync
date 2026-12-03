--[[
Tests for OffsetCalc with synthetic data. Run from the repository root:
    lua test/offset_test.lua
Works with Lua 5.1 - 5.4 (and LuaJIT).
]]
package.path = './CaptureTimeSync.lrplugin/?.lua;' .. package.path
local OffsetCalc = require 'OffsetCalc'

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

print(failures == 0 and '\nAll tests passed.' or ('\n' .. failures .. ' test(s) failed.'))
os.exit(failures == 0 and 0 or 1)

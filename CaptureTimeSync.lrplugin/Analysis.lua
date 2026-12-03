--[[----------------------------------------------------------------------------
Analysis.lua
Reads capture times from the catalog, groups photos by camera and estimates
each camera's clock offset relative to the reference camera.
Must be called from within a Lightroom task.

Part of Capture Time Sync - https://github.com/t0bn1k/lightroom-capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local LrTasks = import 'LrTasks'

local OffsetCalc = require 'OffsetCalc'

local Analysis = {}

-- seconds (+/-): wide enough for a camera set to the wrong time zone or
-- daylight saving time, not just a drifting clock
Analysis.SEARCH_RANGE = 14 * 3600

-- file name prefix, e.g. "TN4" from "TN4_3579.NEF"
local function filePrefix(name)
	if not name then return '?' end
	return name:match('^(.-)[_%-]') or name:sub(1, 4)
end

local function mostCommon(list)
	local count, best, bestN = {}, nil, 0
	for _, v in ipairs(list) do
		count[v] = (count[v] or 0) + 1
		if count[v] > bestN then best, bestN = v, count[v] end
	end
	return best
end

local function countKeys(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

--- Read capture time, file name and camera of each photo.
function Analysis.collectItems(catalog, photos)
	local raw = catalog:batchGetRawMetadata(photos, { 'dateTimeOriginal', 'dateTime' })
	local fmt = catalog:batchGetFormattedMetadata(photos, { 'fileName', 'cameraModel', 'cameraSerialNumber' })

	local items, skipped = {}, 0
	for _, photo in ipairs(photos) do
		local r = raw[photo] or {}
		local f = fmt[photo] or {}
		local t = r.dateTimeOriginal or r.dateTime
		if t then
			items[#items + 1] = {
				photo = photo,
				time = t,
				name = f.fileName or '?',
				model = f.cameraModel or '',
				serial = f.cameraSerialNumber or '',
				prefix = filePrefix(f.fileName),
			}
		else
			skipped = skipped + 1
		end
	end
	return items, skipped
end

--- Group items by camera: serial number > camera model > file name prefix.
--- Returns a list of groups, largest first (= reference camera).
function Analysis.groupItems(items)
	local function groupBy(keyFn)
		local groups = {}
		for _, it in ipairs(items) do
			local k = keyFn(it)
			if k == nil or k == '' then return nil end
			groups[k] = groups[k] or {}
			table.insert(groups[k], it)
		end
		return groups
	end

	local groups = groupBy(function(it)
		if it.serial ~= '' then return it.model .. '#' .. it.serial end
		return nil
	end)
	if not groups or countKeys(groups) < 2 then
		groups = groupBy(function(it) return it.model end)
	end
	if not groups or countKeys(groups) < 2 then
		groups = groupBy(function(it) return it.prefix end)
	end
	if not groups then return {} end

	local list = {}
	for _, members in pairs(groups) do
		table.sort(members, function(a, b) return a.time < b.time end)
		local prefixes, times = {}, {}
		for i, it in ipairs(members) do
			prefixes[i] = it.prefix
			times[i] = it.time
		end
		local first = members[1]
		local detail = first.model
		if first.serial ~= '' then
			detail = detail .. ' · SN …' .. first.serial:sub(-4)
		end
		list[#list + 1] = {
			label = mostCommon(prefixes),
			detail = detail,
			model = first.model,
			serial = first.serial,
			items = members,
			times = times,
		}
	end
	table.sort(list, function(a, b) return #a.items > #b.items end)

	-- the file name prefix names a camera only if no other camera uses it
	-- (two bodies both writing DSC_... would both be called "DSC")
	local count = {}
	for _, g in ipairs(list) do count[g.label] = (count[g.label] or 0) + 1 end
	for _, g in ipairs(list) do
		if count[g.label] > 1 then
			local model = g.model ~= '' and g.model or g.label
			g.label = g.serial ~= '' and (model .. ' …' .. g.serial:sub(-4)) or model
		end
	end
	local seen = {}
	for _, g in ipairs(list) do
		if seen[g.label] then
			seen[g.label] = seen[g.label] + 1
			g.label = g.label .. ' (' .. seen[g.label] .. ')'
		else
			seen[g.label] = 1
		end
	end
	return list
end

--- Full analysis of a list of photos.
--- Returns { photoCount, skipped, groups } - groups[1] is the reference,
--- groups[2..n] carry .result (see OffsetCalc.estimate) and .examples.
function Analysis.run(catalog, photos)
	local items, skipped = Analysis.collectItems(catalog, photos)
	local groups = Analysis.groupItems(items)
	local ref = groups[1]
	for i = 2, #groups do
		local g = groups[i]
		g.result = OffsetCalc.estimate(ref.times, g.times, {
			range = Analysis.SEARCH_RANGE,
			yield = LrTasks.yield,
		})
		if g.result.found then
			g.examples = OffsetCalc.examples(ref.items, g.items, g.result.offset, 2, 300)
		else
			g.examples = {}
		end
	end
	return { photoCount = #photos, skipped = skipped, groups = groups }
end

return Analysis

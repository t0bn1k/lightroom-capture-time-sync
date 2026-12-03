--[[----------------------------------------------------------------------------
SyncDialog.lua
Menu entry "Sync Camera Clocks...": groups the selected photos by camera,
estimates each camera's clock offset relative to the reference camera and
shows how to apply it with Lightroom's own "Edit Capture Time".

The plug-in never changes capture times itself (the Lightroom SDK cannot
write them) - it only calculates and selects photos.

Part of Capture Time Sync - https://github.com/t0bn1k/capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local LrApplication = import 'LrApplication'
local LrBinding = import 'LrBinding'
local LrDate = import 'LrDate'
local LrDialogs = import 'LrDialogs'
local LrFunctionContext = import 'LrFunctionContext'
local LrProgressScope = import 'LrProgressScope'
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'

local OffsetCalc = require 'OffsetCalc'

local SEARCH_RANGE = 15 * 60 -- seconds (+/-)

--------------------------------------------------------------------------------
-- helpers

local function formatTime(t)
	return LrDate.timeToUserFormat(t, '%Y-%m-%d %H:%M:%S')
end

local function formatClock(t)
	return LrDate.timeToUserFormat(t, '%H:%M:%S')
end

-- "+60 s (0:01:00)"
local function formatOffset(sec)
	local sign = sec < 0 and '-' or '+'
	local a = math.abs(sec)
	local h = math.floor(a / 3600)
	local m = math.floor((a % 3600) / 60)
	local s = a % 60
	return string.format('%s%d s (%s%d:%02d:%02d)', sign, a, sign, h, m, s)
end

-- filename prefix, e.g. "TN4" from "TN4_3579.NEF"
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

--------------------------------------------------------------------------------
-- read photos and group them by camera

local function collectItems(catalog, photos)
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

-- Grouping: serial number > camera model > file name prefix
local function groupItems(items)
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
		local label = mostCommon(prefixes)
		local detail = first.model
		if first.serial ~= '' then
			detail = detail .. ' · SN …' .. first.serial:sub(-4)
		end
		list[#list + 1] = {
			label = label,
			detail = detail,
			items = members,
			times = times,
		}
	end
	-- largest group first = reference camera
	table.sort(list, function(a, b) return #a.items > #b.items end)
	return list
end

--------------------------------------------------------------------------------
-- dialog

local function photoThumb(f, item, caption)
	local ok, view = pcall(function()
		return f:catalog_photo { photo = item.photo, width = 150, height = 150 }
	end)
	return f:column {
		spacing = f:control_spacing(),
		ok and view or f:static_text { title = item.name },
		f:static_text { title = caption, font = '<system/small>', height_in_lines = 2 },
	}
end

local function resultSection(f, ref, group)
	local r = group.result
	local rows = {
		f:static_text {
			title = LOC('$$$/CaptureTimeSync/CameraHeader=^1  (^2, ^3 photos)', group.label, group.detail, #group.items),
			font = '<system/bold>',
		},
	}

	if r.found then
		local direction
		if r.offset > 0 then
			direction = LOC('$$$/CaptureTimeSync/Behind=The clock of ^1 is behind ^2.', group.label, ref.label)
		elseif r.offset < 0 then
			direction = LOC('$$$/CaptureTimeSync/Ahead=The clock of ^1 is ahead of ^2.', group.label, ref.label)
		else
			direction = LOC('$$$/CaptureTimeSync/InSync=^1 and ^2 are already in sync.', group.label, ref.label)
		end
		rows[#rows + 1] = f:static_text {
			title = LOC('$$$/CaptureTimeSync/Offset=Offset: ^1', formatOffset(r.offset)) .. '   ' .. direction,
		}
		rows[#rows + 1] = f:static_text {
			title = LOC('$$$/CaptureTimeSync/Confidence=Conflict-free between ^1 s and ^2 s (minimum gap ^3 s, ^4 % of the photos interleave).',
				string.format('%.1f', r.from), string.format('%.1f', r.to),
				tostring(r.window), string.format('%d', math.floor(r.nearShare * 100 + 0.5))),
			font = '<system/small>',
		}
		if r.ambiguous then
			local alts = {}
			for _, a in ipairs(r.alternatives) do alts[#alts + 1] = formatOffset(math.floor(a.center + 0.5)) end
			rows[#rows + 1] = f:static_text {
				title = LOC('$$$/CaptureTimeSync/Ambiguous=Warning: other offsets fit almost as well: ^1. Check the pairs below carefully.',
					table.concat(alts, ', ')),
				width_in_chars = 70,
				height_in_lines = 2,
			}
		end

		if r.offset ~= 0 then
			local example = group.items[1]
			rows[#rows + 1] = f:static_text {
				title = LOC('$$$/CaptureTimeSync/HowTo=How to apply: select all photos of ^1, make ^2 the active photo (currently ^3) and set it to ^4 in Metadata > Edit Capture Time > "Adjust to a specified date and time" > Change All.',
					group.label, example.name, formatTime(example.time), formatTime(example.time + r.offset)),
				width_in_chars = 70,
				height_in_lines = 3,
			}
			rows[#rows + 1] = f:static_text {
				title = LOC('$$$/CaptureTimeSync/RevertHint=Tip: if the time shown in Lightroom differs from the one above, run Metadata > Revert Capture Time to Original first and start the plug-in again.'),
				font = '<system/small>',
				width_in_chars = 70,
				height_in_lines = 2,
			}
		end

		-- check pairs
		local pairsList = OffsetCalc.checkPairs(ref.items, group.items, r.offset, 3, 300)
		if #pairsList > 0 then
			rows[#rows + 1] = f:static_text {
				title = LOC('$$$/CaptureTimeSync/CheckPairs=Check: after the correction these photos follow each other directly:'),
			}
			local pairRow = { spacing = f:label_spacing() * 4 }
			for _, p in ipairs(pairsList) do
				pairRow[#pairRow + 1] = f:row {
					photoThumb(f, p.before, p.before.name .. '\n' .. formatClock(p.beforeTime)),
					photoThumb(f, p.after, p.after.name .. '\n' .. formatClock(p.afterTime)),
				}
			end
			rows[#rows + 1] = f:row(pairRow)
		end
	else
		if r.reason == 'simultaneous' then
			rows[#rows + 1] = f:static_text {
				title = LOC('$$$/CaptureTimeSync/NotFound=No conflict-free offset found within +/- ^1 minutes. Probably two photographers were shooting at the same time - the automatic method only works when one person alternates between cameras.',
					tostring(SEARCH_RANGE / 60)),
				width_in_chars = 70,
				height_in_lines = 3,
			}
			rows[#rows + 1] = f:static_text {
				title = LOC('$$$/CaptureTimeSync/BestGuess=Best guess (low confidence): ^1', formatOffset(math.floor(r.bestOffset + 0.5))),
				font = '<system/small>',
			}
		else
			rows[#rows + 1] = f:static_text { title = LOC('$$$/CaptureTimeSync/NoData=Not enough photos with a capture time.') }
		end
	end

	rows.spacing = f:control_spacing()
	return f:column(rows)
end

--------------------------------------------------------------------------------
-- main

LrFunctionContext.postAsyncTaskWithContext('CaptureTimeSync', function(context)
	LrDialogs.attachErrorDialogToFunctionContext(context)

	local catalog = LrApplication.activeCatalog()
	local photos = catalog:getTargetPhotos()
	local title = LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync'

	if #photos < 2 then
		LrDialogs.message(title, LOC '$$$/CaptureTimeSync/SelectMore=Please select the photos of all cameras of the shoot.', 'info')
		return
	end

	local items, skipped = collectItems(catalog, photos)
	local groups = groupItems(items)

	if #groups < 2 then
		LrDialogs.message(title,
			LOC '$$$/CaptureTimeSync/OneCamera=Only one camera found in the selection. Select the photos of all cameras of the shoot (e.g. the whole folder).',
			'info')
		return
	end

	local ref = groups[1]
	local progress = LrProgressScope {
		title = LOC '$$$/CaptureTimeSync/Progress=Comparing camera clocks...',
		functionContext = context,
	}
	for i = 2, #groups do
		if progress:isCanceled() then return end
		progress:setCaption(groups[i].label)
		groups[i].result = OffsetCalc.estimate(ref.times, groups[i].times, {
			range = SEARCH_RANGE,
			yield = LrTasks.yield,
		})
		progress:setPortionComplete(i - 1, #groups - 1)
	end
	progress:done()

	-- build dialog
	local f = LrView.osFactory()
	local props = LrBinding.makePropertyTable(context)

	local sections = {
		spacing = f:dialog_spacing(),
		f:static_text {
			title = LOC('$$$/CaptureTimeSync/Reference=Reference camera: ^1 (^2, ^3 photos). Offsets of the other cameras relative to it:',
				ref.label, ref.detail, #ref.items),
		},
	}
	local selectItems = {}
	for i = 2, #groups do
		sections[#sections + 1] = f:separator { fill_horizontal = 1 }
		sections[#sections + 1] = resultSection(f, ref, groups[i])
		selectItems[#selectItems + 1] = { title = groups[i].label, value = i }
	end
	if skipped > 0 then
		sections[#sections + 1] = f:static_text {
			title = LOC('$$$/CaptureTimeSync/Skipped=^1 photos without capture time were skipped.', skipped),
			font = '<system/small>',
		}
	end

	props.selectGroup = selectItems[1].value
	sections[#sections + 1] = f:separator { fill_horizontal = 1 }
	sections[#sections + 1] = f:row {
		f:static_text { title = LOC '$$$/CaptureTimeSync/SelectAfter=After closing, select all photos of:' },
		f:popup_menu { items = selectItems, value = LrView.bind 'selectGroup' },
	}
	sections.bind_to_object = props

	local answer = LrDialogs.presentModalDialog {
		title = title,
		contents = f:column(sections),
		actionVerb = LOC '$$$/CaptureTimeSync/SelectButton=Select Photos',
		cancelVerb = LOC '$$$/CaptureTimeSync/CloseButton=Close',
	}

	if answer == 'ok' then
		local g = groups[props.selectGroup]
		local others = {}
		for i = 2, #g.items do others[#others + 1] = g.items[i].photo end
		catalog:setSelectedPhotos(g.items[1].photo, others)
	end
end)

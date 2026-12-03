--[[----------------------------------------------------------------------------
SyncDialog.lua
The "Sync Camera Clocks..." window (manual mode).

- choose which photos to analyse: selected photos, the current source
  (folder/collection) or any folder of the catalog
- the result updates inside the window, no need to restart the plug-in
- shows the offset per camera, how to apply it and check pairs
- "Select Photos" selects all photos of the camera to correct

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
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'

local Analysis = require 'Analysis'

local MAX_CAMERAS = 3 -- cameras shown besides the reference
local MAX_PAIRS = 3
local THUMB = 140

local bind = LrView.bind

--------------------------------------------------------------------------------
-- formatting

local DECIMAL = LOC '$$$/CaptureTimeSync/DecimalSeparator=.'

local function num1(x)
	return (string.format('%.1f', x):gsub('%.', DECIMAL))
end

local function formatTime(t)
	return LrDate.timeToUserFormat(t, '%Y-%m-%d %H:%M:%S')
end

local function formatClock(t)
	return LrDate.timeToUserFormat(t, '%H:%M:%S')
end

-- "+60 s (+0:01:00)"
local function formatOffset(sec)
	local sign = sec < 0 and '-' or '+'
	local a = math.abs(sec)
	return string.format('%s%d s (%s%d:%02d:%02d)', sign, a, sign,
		math.floor(a / 3600), math.floor((a % 3600) / 60), a % 60)
end

local function lastPathPart(path)
	return (path or ''):match('([^/\\]+)[/\\]?$') or path or ''
end

--------------------------------------------------------------------------------
-- photo sources

local function photosOfActiveSources(catalog)
	local seen, photos = {}, {}
	for _, source in ipairs(catalog:getActiveSources() or {}) do
		local ok, list = pcall(function() return source:getPhotos(true) end)
		if not ok then ok, list = pcall(function() return source:getPhotos() end) end
		if ok and list then
			for _, p in ipairs(list) do
				if not seen[p] then seen[p] = true; photos[#photos + 1] = p end
			end
		end
	end
	return photos
end

local function activeSourceName(catalog)
	local names = {}
	for _, source in ipairs(catalog:getActiveSources() or {}) do
		local ok, name = pcall(function() return source:getName() end)
		names[#names + 1] = (ok and name) or tostring(source)
	end
	return table.concat(names, ', ')
end

--------------------------------------------------------------------------------
-- bind the analysis result to the property table

local function clearResult(props)
	props.refText = ''
	props.skippedText = ''
	for c = 1, MAX_CAMERAS do
		local p = 'c' .. c .. '_'
		props[p .. 'vis'] = false
		props[p .. 'header'] = ''
		props[p .. 'offset'] = ''
		props[p .. 'conf'] = ''
		props[p .. 'warn'] = ''
		props[p .. 'warnVis'] = false
		props[p .. 'howto'] = ''
		props[p .. 'howtoVis'] = false
		props[p .. 'pairsVis'] = false
		for k = 1, MAX_PAIRS do
			local q = p .. 'p' .. k
			props[q .. 'vis'] = false
			props[q .. 'a'] = nil
			props[q .. 'b'] = nil
			props[q .. 'aCap'] = ''
			props[q .. 'bCap'] = ''
		end
	end
	props.selectItems = { { title = '-', value = 0 } }
	props.selectGroup = 0
	props.canSelect = false
end

local function showResult(props, state, res)
	local groups = res.groups
	local ref = groups[1]
	state.groups = groups

	props.status = LOC('$$$/CaptureTimeSync/StatusDone=^1 photos, ^2 cameras.', res.photoCount, #groups)
	props.refText = LOC('$$$/CaptureTimeSync/Reference=Reference camera: ^1 (^2, ^3 photos). Offsets of the other cameras relative to it:',
		ref.label, ref.detail, #ref.items)
	if res.skipped > 0 then
		props.skippedText = LOC('$$$/CaptureTimeSync/Skipped=^1 photos without capture time were skipped.', res.skipped)
	end

	local selectItems = {}
	for c = 1, math.min(#groups - 1, MAX_CAMERAS) do
		local g = groups[c + 1]
		local r = g.result
		local p = 'c' .. c .. '_'
		props[p .. 'vis'] = true
		props[p .. 'header'] = LOC('$$$/CaptureTimeSync/CameraHeader=^1  (^2, ^3 photos)', g.label, g.detail, #g.items)

		if r.found then
			local direction
			if r.offset > 0 then
				direction = LOC('$$$/CaptureTimeSync/Behind=The clock of ^1 is behind ^2.', g.label, ref.label)
			elseif r.offset < 0 then
				direction = LOC('$$$/CaptureTimeSync/Ahead=The clock of ^1 is ahead of ^2.', g.label, ref.label)
			else
				direction = LOC('$$$/CaptureTimeSync/InSync=^1 and ^2 are already in sync.', g.label, ref.label)
			end
			props[p .. 'offset'] = LOC('$$$/CaptureTimeSync/Offset=Offset: ^1', formatOffset(r.offset)) .. '   ' .. direction
			props[p .. 'conf'] = LOC('$$$/CaptureTimeSync/Confidence=Conflict-free between ^1 s and ^2 s (minimum gap ^3 s, ^4 % of the photos interleave).',
				num1(r.from), num1(r.to), num1(r.window), string.format('%d', math.floor(r.nearShare * 100 + 0.5)))

			if r.ambiguous then
				local alts = {}
				for _, a in ipairs(r.alternatives) do alts[#alts + 1] = formatOffset(math.floor(a.center + 0.5)) end
				props[p .. 'warn'] = LOC('$$$/CaptureTimeSync/Ambiguous=Warning: other offsets fit almost as well: ^1. Check the pairs below carefully.',
					table.concat(alts, ', '))
				props[p .. 'warnVis'] = true
			end

			if r.offset ~= 0 then
				local example = g.items[1]
				props[p .. 'howto'] = LOC('$$$/CaptureTimeSync/HowTo=How to apply: select all photos of ^1, make ^2 the active photo (currently ^3) and set it to ^4 in Metadata > Edit Capture Time > "Adjust to a specified date and time" > Change All.',
					g.label, example.name, formatTime(example.time), formatTime(example.time + r.offset))
				props[p .. 'howtoVis'] = true
				selectItems[#selectItems + 1] = { title = g.label, value = c + 1 }
			end
		else
			if r.reason == 'simultaneous' then
				props[p .. 'offset'] = LOC('$$$/CaptureTimeSync/NotFound=No conflict-free offset found within +/- ^1 minutes. Probably two photographers were shooting at the same time - the automatic method only works when one person alternates between cameras.',
					tostring(Analysis.SEARCH_RANGE / 60))
				props[p .. 'conf'] = LOC('$$$/CaptureTimeSync/BestGuess=Best guess (low confidence): ^1', formatOffset(math.floor(r.bestOffset + 0.5)))
			else
				props[p .. 'offset'] = LOC '$$$/CaptureTimeSync/NoData=Not enough photos with a capture time.'
			end
		end

		local pairsList = g.pairs or {}
		props[p .. 'pairsVis'] = #pairsList > 0
		for k = 1, MAX_PAIRS do
			local q = p .. 'p' .. k
			local pr = pairsList[k]
			if pr then
				props[q .. 'a'] = pr.before.photo
				props[q .. 'b'] = pr.after.photo
				props[q .. 'aCap'] = pr.before.name .. '\n' .. formatClock(pr.beforeTime)
				props[q .. 'bCap'] = pr.after.name .. '\n' .. formatClock(pr.afterTime)
				props[q .. 'vis'] = true
			end
		end
	end

	if #groups - 1 > MAX_CAMERAS then
		props.skippedText = (props.skippedText ~= '' and (props.skippedText .. '  ') or '') ..
			LOC('$$$/CaptureTimeSync/TooMany=Only the first ^1 cameras are shown.', MAX_CAMERAS + 1)
	end

	if #selectItems > 0 then
		props.selectItems = selectItems
		props.selectGroup = selectItems[1].value
		props.canSelect = true
	end
end

--------------------------------------------------------------------------------
-- view

local function pairView(f, props, q)
	local function thumb(side)
		return f:column {
			spacing = f:label_spacing(),
			f:catalog_photo { photo = bind(q .. side), width = THUMB, height = THUMB },
			f:static_text { title = bind(q .. side .. 'Cap'), font = '<system/small>', height_in_lines = 2, width = THUMB },
		}
	end
	return f:row {
		visible = bind(q .. 'vis'),
		spacing = f:label_spacing(),
		thumb('a'),
		thumb('b'),
	}
end

local function cameraView(f, props, c)
	local p = 'c' .. c .. '_'
	local pairRow = { spacing = f:control_spacing() * 3 }
	for k = 1, MAX_PAIRS do pairRow[#pairRow + 1] = pairView(f, props, p .. 'p' .. k) end

	return f:column {
		visible = bind(p .. 'vis'),
		spacing = f:control_spacing(),
		fill_horizontal = 1,
		f:separator { fill_horizontal = 1 },
		f:static_text { title = bind(p .. 'header'), font = '<system/bold>' },
		f:static_text { title = bind(p .. 'offset'), width_in_chars = 80, height_in_lines = 2 },
		f:static_text { title = bind(p .. 'conf'), font = '<system/small>', width_in_chars = 90 },
		f:static_text { title = bind(p .. 'warn'), visible = bind(p .. 'warnVis'), width_in_chars = 80, height_in_lines = 2 },
		f:static_text { title = bind(p .. 'howto'), visible = bind(p .. 'howtoVis'), width_in_chars = 80, height_in_lines = 3 },
		f:static_text {
			title = LOC '$$$/CaptureTimeSync/RevertHint=Tip: if the time shown in Lightroom differs from the one above, run Metadata > Revert Capture Time to Original first and click Recalculate.',
			visible = bind(p .. 'howtoVis'),
			font = '<system/small>',
			width_in_chars = 90,
			height_in_lines = 2,
		},
		f:static_text {
			title = LOC '$$$/CaptureTimeSync/CheckPairs=Check: after the correction these photos follow each other directly:',
			visible = bind(p .. 'pairsVis'),
		},
		f:row(pairRow),
	}
end

--------------------------------------------------------------------------------
-- main

LrFunctionContext.postAsyncTaskWithContext('CaptureTimeSync', function(context)
	LrDialogs.attachErrorDialogToFunctionContext(context)

	local catalog = LrApplication.activeCatalog()
	local f = LrView.osFactory()
	local props = LrBinding.makePropertyTable(context)
	local state = { groups = {}, runId = 0, folder = nil }

	local selectedCount = #catalog:getTargetPhotos()
	props.source = selectedCount >= 2 and 'selection' or 'active'
	props.folderPath = ''
	props.busy = false
	props.status = ''
	clearResult(props)

	local function sourceItems()
		local items = {
			{ title = LOC('$$$/CaptureTimeSync/SourceSelection=Selected photos (^1)', selectedCount), value = 'selection' },
			{ title = LOC('$$$/CaptureTimeSync/SourceActive=Current source: ^1', activeSourceName(catalog)), value = 'active' },
		}
		if props.folderPath ~= '' then
			items[#items + 1] = { title = LOC('$$$/CaptureTimeSync/SourceFolder=Folder: ^1', lastPathPart(props.folderPath)), value = 'folder' }
		end
		return items
	end
	props.sourceItems = sourceItems()

	local function analyze()
		state.runId = state.runId + 1
		local myRun = state.runId
		props.busy = true
		clearResult(props)
		props.status = LOC '$$$/CaptureTimeSync/Progress=Comparing camera clocks...'

		LrFunctionContext.postAsyncTaskWithContext('CaptureTimeSync.analyze', function(ctx)
			LrDialogs.attachErrorDialogToFunctionContext(ctx)

			local photos
			if props.source == 'selection' then
				photos = catalog:getTargetPhotos()
			elseif props.source == 'folder' then
				photos = state.folder and state.folder:getPhotos(true) or {}
			else
				photos = photosOfActiveSources(catalog)
			end

			if #photos < 2 then
				props.status = LOC '$$$/CaptureTimeSync/TooFew=Fewer than two photos in this source. Choose another source or a folder.'
				props.busy = false
				return
			end

			local res = Analysis.run(catalog, photos)
			if myRun ~= state.runId then return end -- a newer analysis was started

			if #res.groups < 2 then
				props.status = LOC '$$$/CaptureTimeSync/OneCamera=Only one camera found. Choose a source that contains the photos of all cameras of the shoot.'
			else
				showResult(props, state, res)
			end
			props.busy = false
		end)
	end

	props:addObserver('source', function() analyze() end)

	local function chooseFolder()
		LrTasks.startAsyncTask(function()
			local result = LrDialogs.runOpenPanel {
				title = LOC '$$$/CaptureTimeSync/ChooseFolderTitle=Choose the folder of the shoot',
				canChooseFiles = false,
				canChooseDirectories = true,
				allowsMultipleSelection = false,
			}
			if not result or not result[1] then return end
			local folder = catalog:getFolderByPath(result[1])
			if not folder then
				LrDialogs.message(LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync',
					LOC('$$$/CaptureTimeSync/FolderNotInCatalog=The folder "^1" is not in this catalog. Import it first.', result[1]),
					'warning')
				return
			end
			state.folder = folder
			props.folderPath = result[1]
			props.sourceItems = sourceItems()
			if props.source == 'folder' then analyze() else props.source = 'folder' end
		end)
	end

	-- layout
	local cameraViews = {
		spacing = f:dialog_spacing(),
		fill_horizontal = 1,
		f:row {
			spacing = f:control_spacing(),
			f:static_text { title = LOC '$$$/CaptureTimeSync/SourceLabel=Photos:', alignment = 'right' },
			f:popup_menu { items = bind 'sourceItems', value = bind 'source', width_in_chars = 40 },
			f:push_button {
				title = LOC '$$$/CaptureTimeSync/ChooseFolder=Choose Folder...',
				action = chooseFolder,
				enabled = LrBinding.negativeOfKey 'busy',
			},
			f:push_button {
				title = LOC '$$$/CaptureTimeSync/Refresh=Recalculate',
				action = function() analyze() end,
				enabled = LrBinding.negativeOfKey 'busy',
			},
		},
		f:static_text { title = bind 'status', width_in_chars = 80, font = '<system/small>' },
		f:static_text { title = bind 'refText', width_in_chars = 80 },
	}
	for c = 1, MAX_CAMERAS do cameraViews[#cameraViews + 1] = cameraView(f, props, c) end
	cameraViews[#cameraViews + 1] = f:static_text { title = bind 'skippedText', font = '<system/small>', width_in_chars = 80 }
	cameraViews[#cameraViews + 1] = f:separator { fill_horizontal = 1 }
	cameraViews[#cameraViews + 1] = f:row {
		f:static_text { title = LOC '$$$/CaptureTimeSync/SelectAfter=After closing, select all photos of:', enabled = bind 'canSelect' },
		f:popup_menu { items = bind 'selectItems', value = bind 'selectGroup', enabled = bind 'canSelect' },
	}
	cameraViews.bind_to_object = props

	analyze()

	local answer = LrDialogs.presentModalDialog {
		title = LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync',
		contents = f:column(cameraViews),
		actionVerb = LOC '$$$/CaptureTimeSync/SelectButton=Select Photos',
		cancelVerb = LOC '$$$/CaptureTimeSync/CloseButton=Close',
		actionBinding = {
			enabled = { bind_to_object = props, key = 'canSelect' },
		},
	}

	if answer == 'ok' and props.canSelect then
		local g = state.groups[props.selectGroup]
		if g then
			if props.source == 'folder' and state.folder then
				pcall(function() catalog:setActiveSources(state.folder) end)
			end
			local others = {}
			for i = 2, #g.items do others[#others + 1] = g.items[i].photo end
			catalog:setSelectedPhotos(g.items[1].photo, others)
		end
	end
end)

--[[----------------------------------------------------------------------------
SyncDialog.lua
The "Sync Camera Clocks..." window (manual mode).

Flow:
  1. Photos  - current folder (default), selected photos or any folder
  2. Result  - offset per camera, plus check pairs to verify by eye
  3. Correct - numbered steps; the action button selects the photos to fix

Lightroom keeps the space of hidden views (visible = false), so the window is
built for each result. Changing the source or clicking Recalculate closes the
window and opens a new one with the new result.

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
local LrPathUtils = import 'LrPathUtils'
local LrPrefs = import 'LrPrefs'
local LrView = import 'LrView'

local Analysis = require 'Analysis'
local OffsetCalc = require 'OffsetCalc'
local AutoApply = require 'AutoApply'

local MAX_CAMERAS = 3 -- cameras shown besides the reference
local THUMB = 140
local TEXT_CHARS = 90 -- width of paragraphs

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
		-- LrTasks.pcall: catalog calls yield, plain pcall would fail
		local ok, list = LrTasks.pcall(function() return source:getPhotos(true) end)
		if not ok then ok, list = LrTasks.pcall(function() return source:getPhotos() end) end
		if ok and list then
			for _, p in ipairs(list) do
				if not seen[p] then seen[p] = true; photos[#photos + 1] = p end
			end
		end
	end
	return photos
end

-- label of the "current source" entry, e.g. "Current folder: 2026-11-28 Wedding"
local function activeSourceLabel(catalog)
	local names, allFolders = {}, true
	for _, source in ipairs(catalog:getActiveSources() or {}) do
		local ok, name = LrTasks.pcall(function() return source:getName() end)
		names[#names + 1] = (ok and name) or tostring(source)
		local okType, kind = LrTasks.pcall(function() return source:type() end)
		if not (okType and kind == 'LrFolder') then allFolders = false end
	end
	local list = table.concat(names, ', ')
	if allFolders and #names > 0 then
		return LOC('$$$/CaptureTimeSync/SourceCurrentFolder=Current folder: ^1', list)
	end
	return LOC('$$$/CaptureTimeSync/SourceActive=Current source: ^1', list)
end

local function photosOf(catalog, state)
	if state.source == 'selection' then
		return catalog:getTargetPhotos()
	elseif state.source == 'folder' and state.folder then
		return state.folder:getPhotos(true)
	end
	return photosOfActiveSources(catalog)
end

--------------------------------------------------------------------------------
-- analysis with a progress dialog

local function analyze(catalog, state)
	local res
	LrFunctionContext.callWithContext('CaptureTimeSync.analyze', function(context)
		local progress = LrDialogs.showModalProgressDialog {
			title = LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync',
			caption = LOC '$$$/CaptureTimeSync/Progress=Comparing camera clocks...',
			cannotCancel = true,
			functionContext = context,
		}
		local photos = photosOf(catalog, state)
		if #photos < 2 then
			res = { error = LOC '$$$/CaptureTimeSync/TooFew=Fewer than two photos in this source. Choose another source or a folder.' }
		else
			res = Analysis.run(catalog, photos)
			if #res.groups < 2 then
				res.error = LOC '$$$/CaptureTimeSync/OneCamera=Only one camera found. Choose a source that contains the photos of all cameras of the shoot.'
			end
		end
		progress:done()
	end)
	-- give Lightroom a moment to close the progress window; otherwise it
	-- stays visible ("Task completed") behind the result window
	LrTasks.sleep(0.3)
	return res
end

--------------------------------------------------------------------------------
-- view helpers

-- wrapping paragraph; static_text needs its size up front
local function para(f, text, opts)
	opts = opts or {}
	local chars = opts.chars or TEXT_CHARS
	if opts.font == '<system/small>' then chars = math.floor(chars * 1.15) end
	local lines = 0
	for line in (text .. '\n'):gmatch('(.-)\n') do
		lines = lines + math.max(1, math.ceil(#line / chars))
	end
	return f:static_text {
		title = text,
		font = opts.font,
		width_in_chars = chars,
		height_in_lines = lines,
	}
end

local function pairView(f, pr)
	local function thumb(item, time)
		return f:column {
			spacing = f:label_spacing(),
			f:catalog_photo { photo = item.photo, width = THUMB, height = THUMB },
			f:static_text { title = item.name .. '\n' .. formatClock(time), font = '<system/small>', height_in_lines = 2, width = THUMB },
		}
	end
	return f:row {
		spacing = f:label_spacing(),
		thumb(pr.before, pr.beforeTime),
		thumb(pr.after, pr.afterTime),
	}
end

-- status of one camera: 'sync', 'fix' or 'unknown'
local function cameraStatus(g)
	local r = g.result
	if not r.found then return 'unknown' end
	if r.offset == 0 then return 'sync' end
	return 'fix'
end

-- "Confidence: high - ..." in words; the numbers follow as details
local function confidenceText(r)
	local level, reason = OffsetCalc.confidence(r)
	local gap = string.format('%g', r.window)
	if level == 'high' then
		return LOC('$$$/CaptureTimeSync/ConfHigh=Confidence: high - only this offset fits: no photo of one camera is closer than ^1 s to a photo of the other, and the cameras alternate often.', gap)
	elseif reason == 'fewSwitches' then
		return LOC '$$$/CaptureTimeSync/ConfFewSwitches=Confidence: medium - the offset fits, but the cameras rarely alternate. Check the pairs below.'
	elseif reason == 'smallGap' then
		return LOC('$$$/CaptureTimeSync/ConfSmallGap=Confidence: medium - the offset fits, but some photos of both cameras are only ^1 s apart. Check the pairs below.', gap)
	elseif reason == 'ambiguous' then
		local alts = {}
		for _, a in ipairs(r.alternatives) do alts[#alts + 1] = formatOffset(math.floor(a.center + 0.5)) end
		return LOC('$$$/CaptureTimeSync/ConfAmbiguous=Confidence: low - other offsets fit almost as well: ^1. Check the pairs below carefully.',
			table.concat(alts, ', '))
	end
	return LOC '$$$/CaptureTimeSync/ConfTinyGap=Confidence: low - even at this offset, photos of both cameras come within 1 s of each other. Check the pairs below carefully.'
end

local function cameraView(f, ref, g)
	local r = g.result
	local status = cameraStatus(g)
	local rows = { spacing = f:control_spacing(), fill_horizontal = 1 }
	local function add(v) rows[#rows + 1] = v end

	local headline
	if status == 'sync' then
		headline = LOC('$$$/CaptureTimeSync/HeadSync=✓  ^1 is in sync with ^2.', g.label, ref.label)
	elseif status == 'fix' then
		if r.offset > 0 then
			headline = LOC('$$$/CaptureTimeSync/HeadBehind=⚠  The clock of ^1 is behind by ^2.', g.label, formatOffset(r.offset))
		else
			headline = LOC('$$$/CaptureTimeSync/HeadAhead=⚠  The clock of ^1 is ahead by ^2.', g.label, formatOffset(-r.offset))
		end
	else
		headline = LOC('$$$/CaptureTimeSync/HeadUnknown=✗  No clear offset found for ^1.', g.label)
	end
	add(f:static_text { title = headline, font = '<system/bold>' })
	add(para(f, LOC('$$$/CaptureTimeSync/CameraDetail=^1, ^2 photos', g.detail, #g.items), { font = '<system/small>' }))

	if r.found then
		add(para(f, confidenceText(r)))
		add(para(f, LOC('$$$/CaptureTimeSync/Details=Details: conflict-free between ^1 s and ^2 s, minimum gap ^3 s, ^4 % of the photos interleave.',
			num1(r.from), num1(r.to), num1(r.window), string.format('%d', math.floor(r.nearShare * 100 + 0.5))),
			{ font = '<system/small>' }))
	elseif r.reason == 'simultaneous' then
		add(para(f, LOC('$$$/CaptureTimeSync/NotFound=No conflict-free offset found within +/- ^1 minutes. Probably two photographers were shooting at the same time - the automatic method only works when one person alternates between cameras.',
			tostring(Analysis.SEARCH_RANGE / 60))))
		add(para(f, LOC('$$$/CaptureTimeSync/BestGuess=Best guess (low confidence): ^1', formatOffset(math.floor(r.bestOffset + 0.5))),
			{ font = '<system/small>' }))
	else
		add(para(f, LOC '$$$/CaptureTimeSync/NoData=Not enough photos with a capture time.'))
	end

	local pairsList = g.pairs or {}
	if #pairsList > 0 then
		if status == 'sync' then
			add(para(f, LOC '$$$/CaptureTimeSync/CheckPairsSync=Check: these photos follow each other directly - does the order look right?'))
		else
			add(para(f, LOC '$$$/CaptureTimeSync/CheckPairs=Check: after the correction these photos follow each other directly:'))
		end
		local row = { spacing = f:control_spacing() * 3 }
		for _, pr in ipairs(pairsList) do row[#row + 1] = pairView(f, pr) end
		add(f:row(row))
	end
	return f:column(rows)
end

-- numbered steps to correct one camera
local function correctionView(f, g, onSelect)
	local r = g.result
	local example = g.items[1]
	return f:column {
		spacing = f:control_spacing(),
		fill_horizontal = 1,
		f:static_text { title = LOC('$$$/CaptureTimeSync/FixHead=Correct ^1 (^2 photos)', g.label, #g.items), font = '<system/bold>' },
		para(f, LOC('$$$/CaptureTimeSync/Step1=1. Select the photos: the window closes, all photos of ^1 are selected and ^2 is the active photo.',
			g.label, example.name)),
		f:push_button {
			title = LOC('$$$/CaptureTimeSync/SelectCamera=Select Photos of ^1', g.label),
			action = function() onSelect(g) end,
		},
		para(f, LOC '$$$/CaptureTimeSync/Step2=2. In the Library grid choose Metadata > Edit Capture Time... > "Adjust to a specified date and time".'),
		f:row {
			spacing = f:label_spacing(),
			f:static_text { title = LOC('$$$/CaptureTimeSync/Step3=3. Change ^1 to', formatTime(example.time)) },
			f:edit_field { value = formatTime(example.time + r.offset), width_in_chars = 18 },
			f:static_text { title = LOC '$$$/CaptureTimeSync/Step3b=and click Change All.' },
		},
		para(f, LOC '$$$/CaptureTimeSync/Step4=4. Open Capture Time Sync again: the camera should now be in sync.'),
		para(f, LOC '$$$/CaptureTimeSync/RevertHint=Tip: if Lightroom shows a different time than above, run Metadata > Revert Capture Time to Original first and open the plug-in again.',
			{ font = '<system/small>' }),
	}
end

-- what the automatic mode will do
local function autoView(f, catalog, toFix, onApply)
	local rows = { spacing = f:control_spacing(), fill_horizontal = 1 }

	-- the files must be reachable; smart previews are not enough
	local missing, total = 0, 0
	for _, g in ipairs(toFix) do
		missing = missing + AutoApply.countMissing(catalog, g.items)
		total = total + #g.items
	end
	if missing > 0 then
		rows[#rows + 1] = f:static_text {
			title = LOC('$$$/CaptureTimeSync/AutoMissing=⚠  ^1 of ^2 original files are not reachable.', missing, total),
			font = '<system/bold>',
		}
		rows[#rows + 1] = para(f, LOC '$$$/CaptureTimeSync/AutoMissingHint=The automatic mode writes to the files - smart previews are not enough. Connect the drive with the originals and click Recalculate. Photos without a file are skipped.')
	end

	rows[#rows + 1] = para(f, LOC '$$$/CaptureTimeSync/AutoIntro=The plug-in corrects the capture time itself:')
	for _, g in ipairs(toFix) do
		rows[#rows + 1] = f:static_text {
			title = LOC('$$$/CaptureTimeSync/AutoJob=^1: shift ^2 photos by ^3', g.label, #g.items, formatOffset(g.result.offset)),
			font = '<system/bold>',
		}
	end
	rows[#rows + 1] = para(f, LOC '$$$/CaptureTimeSync/AutoHow=Lightroom first saves the metadata of these photos to the files (raw photos: to the XMP sidecar file), the plug-in shifts the time there with ExifTool, and Lightroom reads it back. Raw files themselves are not changed.')
	rows[#rows + 1] = para(f, LOC '$$$/CaptureTimeSync/AutoBackup=Recommended: back up the catalog first (File > Back Up Catalog... or at the next restart).',
		{ font = '<system/small>' })
	local title
	if #toFix == 1 then
		title = LOC('$$$/CaptureTimeSync/CorrectCamera=Correct ^1 Now', toFix[1].label)
	else
		title = LOC '$$$/CaptureTimeSync/CorrectAll=Correct Now'
	end
	rows[#rows + 1] = f:push_button { title = title, action = onApply, enabled = missing < total }
	return f:column(rows)
end

--------------------------------------------------------------------------------
-- undo: the last automatic correction is kept in the plug-in preferences
-- (catalog, per camera the offset and the paths of the corrected photos)

local prefs = LrPrefs.prefsForPlugin()

local function lastCorrection(catalog)
	local last = prefs.lastCorrection
	if type(last) ~= 'table' or last.catalog ~= catalog:getPath() or type(last.jobs) ~= 'table' then return nil end
	return last
end

-- "TN4 +60 s (+0:01:00), 71 photos"
local function describeCorrection(last)
	local parts, count = {}, 0
	for _, job in ipairs(last.jobs) do
		parts[#parts + 1] = string.format('%s %s', job.label, formatOffset(job.offset))
		count = count + #job.paths
	end
	return LOC('$$$/CaptureTimeSync/UndoWhat=^1, ^2 photos', table.concat(parts, ', '), count)
end

local function rememberCorrection(catalog, done)
	local byKey, jobs = {}, {}
	for _, d in ipairs(done) do
		local key = d.label .. '|' .. d.offset
		if not byKey[key] then
			byKey[key] = { label = d.label, offset = d.offset, paths = {} }
			jobs[#jobs + 1] = byKey[key]
		end
		table.insert(byKey[key].paths, d.path)
	end
	prefs.lastCorrection = { catalog = catalog:getPath(), when = LrDate.currentTime(), jobs = jobs }
end

-- jobs that shift the photos of the last correction back
local function undoJobs(catalog, last)
	local jobs = {}
	for _, job in ipairs(last.jobs) do
		local items = {}
		for _, path in ipairs(job.paths) do
			local photo = catalog:findPhotoByPath(path)
			if photo then items[#items + 1] = { photo = photo, name = LrPathUtils.leafName(path) } end
		end
		if #items > 0 then jobs[#jobs + 1] = { label = job.label, items = items, offset = -job.offset } end
	end
	return jobs
end

--------------------------------------------------------------------------------
-- one dialog for one result; returns 'ok', 'cancel', 'reload', 'chooseFolder',
-- 'apply' (automatic mode), 'select' (manual mode, state.selectGroup) or 'other' (undo)

local function showDialog(context, catalog, state, res)
	local f = LrView.osFactory()
	local props = LrBinding.makePropertyTable(context)

	-- 1. photos
	local selectedCount = #catalog:getTargetPhotos()
	local sourceItems = {
		{ title = activeSourceLabel(catalog), value = 'active' },
		{ title = LOC('$$$/CaptureTimeSync/SourceSelection=Selected photos (^1)', selectedCount), value = 'selection' },
	}
	if state.folderPath ~= '' then
		sourceItems[#sourceItems + 1] = { title = LOC('$$$/CaptureTimeSync/SourceFolder=Folder: ^1', lastPathPart(state.folderPath)), value = 'folder' }
	end
	props.source = state.source

	local anchor -- any view of the dialog, to close it from an observer
	local function closeWith(result)
		LrDialogs.stopModalWithResult(anchor, result)
	end
	props:addObserver('source', function(_, _, value)
		state.source = value
		closeWith('reload')
	end)

	local popup = f:popup_menu { items = sourceItems, value = bind 'source', width_in_chars = 40 }
	anchor = popup

	local summary
	if res.error then
		summary = res.error
	else
		local cams = {}
		for _, g in ipairs(res.groups) do cams[#cams + 1] = string.format('%s (%d)', g.label, #g.items) end
		summary = LOC('$$$/CaptureTimeSync/StatusDone=^1 photos from ^2 cameras: ^3', res.photoCount, #res.groups, table.concat(cams, ', '))
		if res.skipped > 0 then
			summary = summary .. '\n' .. LOC('$$$/CaptureTimeSync/Skipped=^1 photos without capture time were skipped.', res.skipped)
		end
	end

	local content = {
		spacing = f:dialog_spacing(),
		f:group_box {
			title = LOC '$$$/CaptureTimeSync/Section1=1. Photos of the shoot',
			fill_horizontal = 1,
			spacing = f:control_spacing(),
			f:row {
				spacing = f:control_spacing(),
				popup,
				f:push_button {
					title = LOC '$$$/CaptureTimeSync/ChooseFolder=Choose Folder...',
					action = function() closeWith('chooseFolder') end,
				},
				f:push_button {
					title = LOC '$$$/CaptureTimeSync/Refresh=Recalculate',
					action = function() closeWith('reload') end,
				},
			},
			para(f, summary, { font = res.error and nil or '<system/small>' }),
		},
	}

	local toFix = {}
	if not res.error then
		local ref = res.groups[1]

		-- 2. result
		local result = {
			title = LOC '$$$/CaptureTimeSync/Section2=2. Result',
			fill_horizontal = 1,
			spacing = f:dialog_spacing(),
			para(f, LOC('$$$/CaptureTimeSync/Reference=Reference: ^1 (^2, ^3 photos) - the camera with the most photos. The other cameras are compared with it.',
				ref.label, ref.detail, #ref.items), { font = '<system/small>' }),
		}
		for c = 2, math.min(#res.groups, MAX_CAMERAS + 1) do
			local g = res.groups[c]
			if c > 2 then result[#result + 1] = f:separator { fill_horizontal = 1 } end
			result[#result + 1] = cameraView(f, ref, g)
			if cameraStatus(g) == 'fix' then toFix[#toFix + 1] = g end
		end
		if #res.groups - 1 > MAX_CAMERAS then
			result[#result + 1] = para(f, LOC('$$$/CaptureTimeSync/TooMany=Only the first ^1 cameras are shown.', MAX_CAMERAS + 1),
				{ font = '<system/small>' })
		end
		content[#content + 1] = f:group_box(result)

		-- 3. correct
		if #toFix > 0 then
			local correct = {
				title = LOC '$$$/CaptureTimeSync/Section3=3. Correct',
				fill_horizontal = 1,
				spacing = f:dialog_spacing(),
			}

			-- automatic or manual; manual by default when the result is uncertain
			local autoOk = AutoApply.available()
			if not state.modeChosen then
				state.mode = autoOk and 'auto' or 'manual'
				for _, g in ipairs(toFix) do
					if OffsetCalc.confidence(g.result) == 'low' then state.mode = 'manual' end
				end
			end
			props.mode = state.mode
			props:addObserver('mode', function(_, _, value)
				state.mode = value
				state.modeChosen = true
			end)

			state.autoJobs = {}
			for _, g in ipairs(toFix) do
				state.autoJobs[#state.autoJobs + 1] = { label = g.label, items = g.items, offset = g.result.offset }
			end

			local autoTab
			if autoOk then
				autoTab = autoView(f, catalog, toFix, function() closeWith('apply') end)
			else
				autoTab = para(f, LOC '$$$/CaptureTimeSync/AutoUnavailable=The automatic mode needs macOS (Perl) and the bundled ExifTool.')
			end

			local manual = { spacing = f:dialog_spacing(), fill_horizontal = 1 }
			local function onSelect(g)
				state.selectGroup = g
				closeWith('select')
			end
			for i, g in ipairs(toFix) do
				if i > 1 then manual[#manual + 1] = f:separator { fill_horizontal = 1 } end
				manual[#manual + 1] = correctionView(f, g, onSelect)
			end

			-- tabs switch the content natively; hidden views would keep their space
			-- and overlapping views were not hidden reliably
			correct[#correct + 1] = f:tab_view {
				value = bind 'mode',
				fill_horizontal = 1,
				f:tab_view_item {
					identifier = 'auto',
					title = LOC '$$$/CaptureTimeSync/ModeAuto=Automatic',
					autoTab,
				},
				f:tab_view_item {
					identifier = 'manual',
					title = LOC '$$$/CaptureTimeSync/ModeManual=Manual',
					f:column(manual),
				},
			}
			content[#content + 1] = f:group_box(correct)
		end
	end
	content.bind_to_object = props

	local actionVerb = #toFix > 0 and LOC '$$$/CaptureTimeSync/CloseButton=Close'
		or LOC '$$$/CaptureTimeSync/DoneButton=Done'

	local last = lastCorrection(catalog)
	local answer = LrDialogs.presentModalDialog {
		title = LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync',
		contents = f:column(content),
		actionVerb = actionVerb,
		cancelVerb = '< exclude >',
		otherVerb = last and LOC('$$$/CaptureTimeSync/UndoLast=Undo Last Correction (^1)', describeCorrection(last)) or nil,
	}
	return answer
end

--------------------------------------------------------------------------------
-- main

-- run the automatic correction (or its undo) with a progress window and report the result
local function runAutomatic(catalog, jobs, undo)
	local count, names = 0, {}
	for _, job in ipairs(jobs) do
		count = count + #job.items
		names[#names + 1] = string.format('%s %s', job.label, formatOffset(job.offset))
	end
	local title = undo
		and LOC('$$$/CaptureTimeSync/UndoTitle=Undo the last correction of ^1 photos?', count)
		or LOC('$$$/CaptureTimeSync/ConfirmTitle=Correct the capture time of ^1 photos?', count)
	local confirm = LrDialogs.confirm(
		title,
		LOC('$$$/CaptureTimeSync/ConfirmText=^1. Lightroom saves the metadata of these photos to the files, the plug-in shifts the time there and Lightroom reads it back. Raw files themselves are not changed. Lightroom may ask "Read metadata from selected file?" - tick "Don\'t show again" and click Read, otherwise it asks for every photo.',
			table.concat(names, ', ')),
		undo and LOC '$$$/CaptureTimeSync/UndoButton=Undo' or LOC '$$$/CaptureTimeSync/ConfirmButton=Correct',
		LOC '$$$/CaptureTimeSync/CancelButton=Cancel')
	if confirm ~= 'ok' then return end

	local summary
	LrFunctionContext.callWithContext('CaptureTimeSync.apply', function(context)
		local progress = LrDialogs.showModalProgressDialog {
			title = LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync',
			caption = LOC '$$$/CaptureTimeSync/AutoSaving=Saving metadata to the files...',
			functionContext = context,
		}
		summary = AutoApply.run(catalog, jobs, progress)
		progress:done()
	end)
	LrTasks.sleep(0.3) -- let the progress window close (see analyze)

	-- remember what was corrected; after an undo forget what was shifted back
	if undo then
		local last = lastCorrection(catalog)
		if last then
			local undone = {}
			for _, d in ipairs(summary.done) do undone[d.path] = true end
			local remaining = {}
			for _, job in ipairs(last.jobs) do
				local paths = {}
				for _, path in ipairs(job.paths) do
					if not undone[path] then paths[#paths + 1] = path end
				end
				if #paths > 0 then remaining[#remaining + 1] = { label = job.label, offset = job.offset, paths = paths } end
			end
			prefs.lastCorrection = #remaining > 0 and { catalog = last.catalog, when = last.when, jobs = remaining } or nil
		end
	elseif #summary.done > 0 then
		rememberCorrection(catalog, summary.done)
	end

	local reasons = {
		virtualCopy = LOC '$$$/CaptureTimeSync/SkipVirtual=virtual copy',
		video = LOC '$$$/CaptureTimeSync/SkipVideo=video',
		missing = LOC '$$$/CaptureTimeSync/SkipMissing=file not found',
		noTime = LOC '$$$/CaptureTimeSync/SkipNoTime=no capture time',
		notSaved = LOC '$$$/CaptureTimeSync/SkipNotSaved=Lightroom did not save the metadata in time - nothing changed',
		exiftool = LOC '$$$/CaptureTimeSync/SkipExifTool=ExifTool error',
		notApplied = LOC '$$$/CaptureTimeSync/SkipNotApplied=the catalog did not take over the new time',
	}
	local lines = {}
	for i, s in ipairs(summary.skipped) do
		if i > 10 then
			lines[#lines + 1] = LOC('$$$/CaptureTimeSync/SkipMore=... and ^1 more', #summary.skipped - 10)
			break
		end
		lines[#lines + 1] = string.format('%s: %s%s', s.name, reasons[s.reason] or s.reason, s.detail and ('\n   ' .. s.detail) or '')
	end

	local message
	if summary.canceled then
		message = LOC '$$$/CaptureTimeSync/AutoCanceled=Canceled. The capture times were not changed.'
	else
		message = undo
			and LOC('$$$/CaptureTimeSync/UndoDone=^1 of ^2 photos shifted back.', summary.corrected, count)
			or LOC('$$$/CaptureTimeSync/AutoDone=^1 of ^2 photos corrected.', summary.corrected, count)
	end
	local info = ''
	if #summary.skipped > 0 and not summary.canceled then
		info = LOC('$$$/CaptureTimeSync/AutoSkipped=Not corrected (^1):', #summary.skipped) .. '\n' .. table.concat(lines, '\n')
	end
	LrDialogs.message(message, info, (#summary.skipped > 0 or summary.canceled) and 'warning' or 'info')
end

LrFunctionContext.postAsyncTaskWithContext('CaptureTimeSync', function(context)
	LrDialogs.attachErrorDialogToFunctionContext(context)

	local catalog = LrApplication.activeCatalog()
	local state = { source = 'active', folder = nil, folderPath = '' }

	local answer
	while true do
		local res = analyze(catalog, state)
		LrFunctionContext.callWithContext('CaptureTimeSync.dialog', function(dialogContext)
			answer = showDialog(dialogContext, catalog, state, res)
		end)

		if answer == 'chooseFolder' then
			local result = LrDialogs.runOpenPanel {
				title = LOC '$$$/CaptureTimeSync/ChooseFolderTitle=Choose the folder of the shoot',
				canChooseFiles = false,
				canChooseDirectories = true,
				allowsMultipleSelection = false,
			}
			if result and result[1] then
				local folder = catalog:getFolderByPath(result[1])
				if folder then
					state.folder = folder
					state.folderPath = result[1]
					state.source = 'folder'
				else
					LrDialogs.message(LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync',
						LOC('$$$/CaptureTimeSync/FolderNotInCatalog=The folder "^1" is not in this catalog. Import it first.', result[1]),
						'warning')
				end
			end
		elseif answer == 'apply' then
			-- correct, then show the new result
			runAutomatic(catalog, state.autoJobs)
		elseif answer == 'other' then
			local last = lastCorrection(catalog)
			if last then
				local jobs = undoJobs(catalog, last)
				if #jobs > 0 then
					runAutomatic(catalog, jobs, true)
				else
					prefs.lastCorrection = nil
				end
			end
		elseif answer == 'select' then
			local g = state.selectGroup
			if g then
				if state.source == 'folder' and state.folder then
					LrTasks.pcall(function() catalog:setActiveSources(state.folder) end)
				end
				local others = {}
				for i = 2, #g.items do others[#others + 1] = g.items[i].photo end
				catalog:setSelectedPhotos(g.items[1].photo, others)
			end
			break
		elseif answer ~= 'reload' then
			break
		end
	end
end)

--[[----------------------------------------------------------------------------
SyncDialog.lua
The "Sync Camera Clocks..." window.

Flow:
  1. Photos  - current folder (default), selected photos or any folder
  2. Result  - offset per camera, plus example photos to verify by eye
  3. Correct - one button shifts the capture times (see AutoApply.lua)

Lightroom keeps the space of hidden views (visible = false), so the window is
built for each result. Changing the source or clicking Recalculate closes the
window and opens a new one with the new result.

The Lightroom SDK cannot write capture times, so the correction goes through
the files with ExifTool; the last correction can be undone.

Part of Capture Time Sync - https://github.com/t0bn1k/lightroom-capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local LrApplication = import 'LrApplication'
local LrBinding = import 'LrBinding'
local LrColor = import 'LrColor'
local LrDate = import 'LrDate'
local LrDialogs = import 'LrDialogs'
local LrFileUtils = import 'LrFileUtils'
local LrFunctionContext = import 'LrFunctionContext'
local LrTasks = import 'LrTasks'
local LrPathUtils = import 'LrPathUtils'
local LrPrefs = import 'LrPrefs'
local LrView = import 'LrView'

local Analysis = require 'Analysis'
local OffsetCalc = require 'OffsetCalc'
local AutoApply = require 'AutoApply'
local UpdateCheck = require 'UpdateCheck'

local MAX_CAMERAS = 3 -- cameras shown besides the reference
local THUMB = 110
local TEXT_CHARS = 90 -- width of paragraphs

local bind = LrView.bind

--------------------------------------------------------------------------------
-- formatting

local DECIMAL = LOC '$$$/CaptureTimeSync/DecimalSeparator=.'

local function num1(x)
	return (string.format('%.1f', x):gsub('%.', DECIMAL))
end

local function formatClock(t)
	return LrDate.timeToUserFormat(t, '%H:%M:%S')
end

-- "45 s", "1 min", "1 min 15 s", "2 h 5 min"
local function formatDuration(a)
	a = math.floor(math.abs(a) + 0.5)
	local h, m, s = math.floor(a / 3600), math.floor((a % 3600) / 60), a % 60
	local parts = {}
	if h > 0 then parts[#parts + 1] = h .. ' h' end
	if m > 0 then parts[#parts + 1] = m .. ' min' end
	if s > 0 or #parts == 0 then parts[#parts + 1] = s .. ' s' end
	return table.concat(parts, ' ')
end

-- "+1 min", "-45 s"
local function formatOffset(sec)
	return (sec < 0 and '-' or '+') .. formatDuration(sec)
end

local function lastPathPart(path)
	return (path or ''):match('([^/\\]+)[/\\]?$') or path or ''
end

--------------------------------------------------------------------------------
-- photo sources

-- the plug-in's version as text, e.g. "0.6.0", from Info.lua
local function pluginVersion()
	local text = LrFileUtils.readFile(LrPathUtils.child(_PLUGIN.path, 'Info.lua'))
	local v = UpdateCheck.versionOfInfo(text)
	return v and UpdateCheck.format(v) or '?'
end

local function photosOfActiveSources(catalog, subfolders)
	local seen, photos = {}, {}
	for _, source in ipairs(catalog:getActiveSources() or {}) do
		-- LrTasks.pcall: catalog calls yield, plain pcall would fail
		local ok, list = LrTasks.pcall(function() return source:getPhotos(subfolders) end)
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
		return state.folder:getPhotos(state.subfolders)
	end
	return photosOfActiveSources(catalog, state.subfolders)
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
	-- width_in_chars counts wide average characters: a line holds more letters
	-- than that, in the small font about 1.5 times as many
	local perLine = opts.font == '<system/small>' and math.floor(chars * 1.5) or chars
	local lines = 0
	for line in (text .. '\n'):gmatch('(.-)\n') do
		-- count letters, not bytes: umlauts and dashes take two or three bytes
		local letters = #line:gsub('[\128-\191]', '')
		lines = lines + math.max(1, math.ceil(letters / perLine))
	end
	return f:static_text {
		title = text,
		font = opts.font,
		width_in_chars = chars,
		height_in_lines = lines,
	}
end

-- colours of the findings
local STATUS_COLOR = {
	ok = LrColor(0.13, 0.55, 0.25),
	warn = LrColor(0.80, 0.47, 0.0),
	error = LrColor(0.80, 0.20, 0.15),
}

-- one example: reference photo, the photo of the other camera at its
-- corrected time, reference photo
local function exampleView(f, ex, refLabel, otherLabel)
	local function thumb(item, label, time, middle)
		local col = {
			spacing = 2,
			fill_horizontal = 0,
			f:static_text {
				title = label,
				font = '<system/small/bold>',
				text_color = middle and STATUS_COLOR.warn or nil,
				width = THUMB, alignment = 'center',
			},
			f:catalog_photo { photo = item.photo, width = THUMB, height = THUMB },
			f:static_text { title = item.name, font = '<system/small>', width = THUMB, alignment = 'center' },
			f:static_text {
				title = formatClock(time),
				font = middle and '<system/small/bold>' or '<system/small>',
				width = THUMB, alignment = 'center',
			},
		}
		if middle and math.abs(time - item.time) >= 0.5 then
			col[#col + 1] = f:static_text {
				title = LOC('$$$/CaptureTimeSync/WasTime=was ^1', formatClock(item.time)),
				font = '<system/small>', text_color = LrColor(0.5, 0.5, 0.5),
				width = THUMB, alignment = 'center',
			}
		end
		return f:column(col)
	end
	return f:row {
		spacing = f:label_spacing(),
		fill_horizontal = 0,
		thumb(ex.prev, refLabel, ex.prev.time),
		thumb(ex.item, otherLabel, ex.time, true),
		thumb(ex.next, refLabel, ex.next.time),
	}
end

-- status of one camera: 'sync', 'fix' or 'unknown'
local function cameraStatus(g)
	local r = g.result
	if not r.found then return 'unknown' end
	if r.offset == 0 then return 'sync' end
	return 'fix'
end

-- confidence in one word; for anything but 'high' a short reason as well
local function confidenceWords(r)
	local level, reason = OffsetCalc.confidence(r)
	local word
	if level == 'high' then
		word = LOC '$$$/CaptureTimeSync/LevelHigh=high'
	elseif level == 'medium' then
		word = LOC '$$$/CaptureTimeSync/LevelMedium=medium'
	else
		word = LOC '$$$/CaptureTimeSync/LevelLow=low'
	end
	local why
	if reason == 'fewSwitches' then
		why = LOC '$$$/CaptureTimeSync/ConfFewSwitches=The cameras rarely alternate. Please check the photos below.'
	elseif reason == 'smallGap' then
		why = LOC('$$$/CaptureTimeSync/ConfSmallGap=Some photos of both cameras are only ^1 s apart. Please check the photos below.',
			string.format('%g', r.window))
	elseif reason == 'ambiguous' then
		local alts = {}
		for _, a in ipairs(r.alternatives) do alts[#alts + 1] = formatOffset(a.offset) end
		why = LOC('$$$/CaptureTimeSync/ConfAmbiguous=^1 would fit almost as well. Please check the photos below carefully.',
			table.concat(alts, ', '))
	elseif reason == 'tinyGap' then
		why = LOC '$$$/CaptureTimeSync/ConfTinyGap=Photos of both cameras come within 1 s of each other. Please check the photos below carefully.'
	elseif reason == 'smallShoot' and level == 'low' then
		why = LOC('$$$/CaptureTimeSync/ConfFewChangesLow=The camera changes only ^1 times - too few to tell the offset apart from others by chance. Please check the photos below carefully.',
			tostring(r.switches))
	elseif reason == 'smallShoot' then
		why = LOC('$$$/CaptureTimeSync/ConfFewChanges=The camera changes only ^1 times. Please check the photos below.',
			tostring(r.switches))
	elseif reason == 'rival' then
		why = LOC('$$$/CaptureTimeSync/ConfRival=^1 would also fit, though less well. Please check the photos below.',
			formatOffset(r.runnerUp.offset))
	end
	return word, why, level
end

-- small icon with a short text; the tooltip explains it
local function chip(f, icon, text, tooltip)
	return f:row {
		spacing = f:label_spacing(),
		fill_horizontal = 0, -- the result column fills; do not inherit that
		f:picture { value = _PLUGIN:resourceId('chip-' .. icon .. '.png'), tooltip = tooltip },
		f:static_text { title = text, font = '<system/small>', tooltip = tooltip },
	}
end

-- two groups of icon chips: which camera (model, serial number) and what
-- it means (photos, affected or not, and the confidence if there is one)
local function cameraChips(f, g, affected, confidence)
	local camera = { spacing = f:control_spacing(), fill_horizontal = 0 }
	camera[#camera + 1] = chip(f, 'camera', g.model, LOC '$$$/CaptureTimeSync/TipCamera=Camera model')
	if g.serial ~= '' then
		camera[#camera + 1] = chip(f, 'serial', '…' .. g.serial:sub(-4),
			LOC('$$$/CaptureTimeSync/TipSerial=Serial number ^1', g.serial))
	end
	local facts = { spacing = f:control_spacing(), fill_horizontal = 0 }
	facts[#facts + 1] = chip(f, 'photos', affected
		and LOC('$$$/CaptureTimeSync/ChipAffected=^1 photos affected', #g.items)
		or LOC('$$$/CaptureTimeSync/ChipPhotos=^1 photos', #g.items))
	if confidence then
		facts[#facts + 1] = chip(f, 'conf-' .. confidence.level, confidence.text, confidence.tooltip)
	end
	return f:row {
		fill_horizontal = 0,
		spacing = f:control_spacing(),
		f:row(camera),
		f:static_text { title = '|', font = '<system/small>' },
		f:row(facts),
	}
end

-- status icon and a coloured headline
local function headlineRow(f, icon, text, colored)
	return f:row {
		spacing = f:label_spacing(),
		fill_horizontal = 0,
		f:picture { value = _PLUGIN:resourceId('status-' .. icon .. '.png') },
		f:static_text { title = text, font = { name = '<system/bold>', size = 14 }, text_color = colored and STATUS_COLOR[icon] or nil },
	}
end

-- the reference camera: its clock counts as right
local function referenceView(f, ref)
	return f:column {
		spacing = f:label_spacing(),
		fill_horizontal = 1,
		headlineRow(f, 'ok', LOC('$$$/CaptureTimeSync/HeadReference=^1 is the reference - its clock counts as right', ref.label), false),
		cameraChips(f, ref, false, nil),
	}
end

local function cameraView(f, ref, g)
	local r = g.result
	local status = cameraStatus(g)
	local rows = { spacing = f:label_spacing(), fill_horizontal = 1 }
	local function add(v) rows[#rows + 1] = v end

	-- the finding: status icon and coloured text
	local headline, icon
	if status == 'sync' then
		headline = LOC('$$$/CaptureTimeSync/HeadSync=^1 is in sync', g.label)
		icon = 'ok'
	elseif status == 'fix' then
		if r.offset > 0 then
			headline = LOC('$$$/CaptureTimeSync/HeadBehind=The clock of ^1 is ^2 behind', g.label, formatDuration(r.offset))
		else
			headline = LOC('$$$/CaptureTimeSync/HeadAhead=The clock of ^1 is ^2 ahead', g.label, formatDuration(r.offset))
		end
		icon = 'warn'
	else
		headline = LOC('$$$/CaptureTimeSync/HeadUnknown=No clear offset for ^1', g.label)
		icon = 'error'
	end
	add(headlineRow(f, icon, headline, true))

	local word, why, level
	if r.found then word, why, level = confidenceWords(r) end
	local meaning
	if level == 'high' then
		meaning = LOC('$$$/CaptureTimeSync/MeanHigh2=High: only this one offset fits. No photo of one camera comes closer than ^1 s to a photo of the other, and the camera changes ^2 times.', num1(r.window), tostring(r.switches))
	elseif level == 'medium' then
		meaning = LOC '$$$/CaptureTimeSync/MeanMedium=Medium: the offset fits, but less clearly. Look at the check photos before correcting.'
	else
		meaning = LOC '$$$/CaptureTimeSync/MeanLow=Low: the offset is uncertain. Check the photos carefully before correcting.'
	end
	add(cameraChips(f, g, status == 'fix', r.found and {
		level = level,
		text = LOC('$$$/CaptureTimeSync/ChipConfidence=Confidence ^1', word),
		-- what the level means, then the numbers behind it
		tooltip = meaning .. '\n\n' .. LOC('$$$/CaptureTimeSync/Details=Conflict-free between ^1 s and ^2 s, minimum gap ^3 s, ^4 % of the photos interleave.',
			num1(r.from), num1(r.to), num1(r.window), string.format('%d', math.floor(r.nearShare * 100 + 0.5))),
	}))

	if r.found then
		-- below 'high' the reason, right below the chips; the explanation of
		-- the level and its numbers are in the chip's tooltip
		if why then add(para(f, why)) end
		local tz = status == 'fix' and OffsetCalc.timeZonePart(r.offset)
		if tz then
			add(para(f, LOC('$$$/CaptureTimeSync/TimeZoneHint=That is almost exactly ^1 - probably the time zone or daylight saving time is set wrong in the camera.',
				formatDuration(tz))))
		end
	else
		if r.reason == 'simultaneous' then
			add(para(f, LOC('$$$/CaptureTimeSync/NotFoundHours=No conflict-free offset within ± ^1 h. Probably two people were shooting at the same time - the method needs one person alternating between cameras.',
				tostring(Analysis.SEARCH_RANGE / 3600))))
			add(para(f, LOC('$$$/CaptureTimeSync/BestGuess=Best guess (uncertain): ^1', formatOffset(r.bestOffset)),
				{ font = '<system/small>' }))
		else
			add(para(f, LOC '$$$/CaptureTimeSync/NoData=Not enough photos with a capture time.'))
		end
	end

	-- check by eye: where the photos of this camera land between the reference photos
	local examples = g.examples or {}
	if #examples > 0 then
		local row = { spacing = f:control_spacing() * 10, fill_horizontal = 0 }
		for _, ex in ipairs(examples) do row[#row + 1] = exampleView(f, ex, ref.label, g.label) end
		add(f:spacer { height = 6 })
		add(f:separator { fill_horizontal = 1 })
		add(f:static_text {
			title = LOC('$$$/CaptureTimeSync/CheckHead=Check: does the ^1 photo in the middle fit in between?', g.label),
			font = '<system/bold>',
		})
		add(para(f, status == 'sync'
			and LOC('$$$/CaptureTimeSync/CheckTextSync=By capture time, the ^1 photo lies between these two ^2 photos. If it shows a moment in between, the clocks match.', g.label, ref.label)
			or LOC('$$$/CaptureTimeSync/CheckText=After the correction, the ^1 photo lies between these two ^2 photos. If it shows a moment in between, the offset is right.', g.label, ref.label),
			{ font = '<system/small>' }))
		add(f:row(row))
	end
	return f:column(rows)
end

-- what the automatic mode will do
local function autoView(f, catalog, toFix, ref)
	local rows = { spacing = f:control_spacing(), fill_horizontal = 1 }

	-- the files must be reachable; smart previews are not enough
	local missing, total = 0, 0
	for _, g in ipairs(toFix) do
		missing = missing + AutoApply.countMissing(catalog, g.items)
		total = total + #g.items
	end
	if missing > 0 then
		-- the most common reason why nothing can be corrected: make it stand out
		if missing == total then
			rows[#rows + 1] = headlineRow(f, 'error', LOC '$$$/CaptureTimeSync/AutoMissingAll=Original files not reachable - cannot correct', true)
		else
			rows[#rows + 1] = headlineRow(f, 'warn', LOC('$$$/CaptureTimeSync/AutoMissing=^1 of ^2 original files not reachable', missing, total), true)
		end
		rows[#rows + 1] = para(f, missing == total
			and LOC '$$$/CaptureTimeSync/AutoMissingAllHint=Lightroom only has smart previews of these photos. To change the capture time the plug-in needs the original files: connect the drive with the originals, then click Recalculate.'
			or LOC '$$$/CaptureTimeSync/AutoMissingHint=Lightroom only has smart previews of these photos. Connect the drive with the originals and click Recalculate - otherwise these photos are skipped.')
		rows[#rows + 1] = f:separator { fill_horizontal = 1 }
	end

	-- per camera: what moves, shown on its first and last photo
	local gray = LrColor(0.5, 0.5, 0.5)
	local function beforeAfter(caption, item, offset)
		return f:row {
			spacing = f:control_spacing(),
			fill_horizontal = 0,
			f:static_text { title = caption, font = '<system/small>', text_color = gray, width_in_chars = 12 },
			f:static_text { title = item.name, font = '<system/small>', width_in_chars = 16 },
			f:static_text { title = formatClock(item.time), font = '<system/small>', text_color = gray },
			f:static_text { title = '→', font = '<system/small>' },
			f:static_text { title = formatClock(item.time + offset), font = '<system/small/bold>' },
		}
	end
	for _, g in ipairs(toFix) do
		local offset = g.result.offset
		rows[#rows + 1] = f:static_text {
			title = offset > 0
				and LOC('$$$/CaptureTimeSync/AutoJobLater=Set ^1 photos of ^2 ^3 later', #g.items, g.label, formatDuration(offset))
				or LOC('$$$/CaptureTimeSync/AutoJobEarlier=Set ^1 photos of ^2 ^3 earlier', #g.items, g.label, formatDuration(offset)),
			font = '<system/bold>',
		}
		rows[#rows + 1] = beforeAfter(LOC '$$$/CaptureTimeSync/FirstPhoto=first photo', g.items[1], offset)
		rows[#rows + 1] = beforeAfter(LOC '$$$/CaptureTimeSync/LastPhoto=last photo', g.items[#g.items], offset)
	end

	-- what happens, in three short lines
	rows[#rows + 1] = f:spacer { height = 2 }
	local effects = {
		LOC('$$$/CaptureTimeSync/Effect1=• In Lightroom the photos then sort correctly between the photos of ^1.', ref.label),
		LOC '$$$/CaptureTimeSync/Effect2=• Only the capture time changes - in the XMP sidecar files (raw) or in the file itself (JPEG, DNG, HEIC, TIFF). Raw files stay untouched.',
		LOC '$$$/CaptureTimeSync/Effect3=• Afterwards the window offers to undo the correction.',
	}
	for _, text in ipairs(effects) do
		rows[#rows + 1] = para(f, text, { font = '<system/small>', chars = 110 })
	end
	return f:column(rows), missing < total
end

-- big verdict at the top of the window
local function verdict(res, toFix, unknown)
	if res.error then
		return LOC '$$$/CaptureTimeSync/VerdictError=Nothing to compare yet'
	elseif #toFix == 1 then
		return LOC('$$$/CaptureTimeSync/VerdictFixOne=^1 needs a correction', toFix[1].label)
	elseif #toFix > 1 then
		return LOC('$$$/CaptureTimeSync/VerdictFixMany=^1 cameras need a correction', #toFix)
	elseif unknown > 0 then
		return LOC '$$$/CaptureTimeSync/VerdictUnknown=No clear result'
	end
	return LOC '$$$/CaptureTimeSync/VerdictSync=All cameras are in sync'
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

-- "TN4 +1 min"
local function describeCorrection(last)
	local parts = {}
	for _, job in ipairs(last.jobs) do
		parts[#parts + 1] = string.format('%s %s', job.label, formatOffset(job.offset))
	end
	return table.concat(parts, ', ')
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

-- big step heading above a box
local function section(f, title, box)
	box.fill_horizontal = 1
	box.spacing = box.spacing or f:control_spacing()
	return f:column {
		spacing = f:label_spacing(),
		fill_horizontal = 1,
		f:static_text { title = title, font = { name = '<system/bold>', size = 14 } },
		f:group_box(box),
	}
end

--------------------------------------------------------------------------------
-- one dialog for one result; returns 'ok', 'cancel', 'reload', 'chooseFolder',
-- 'apply' (correct) or 'other' (undo)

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

	props.subfolders = state.subfolders
	props:addObserver('subfolders', function(_, _, value)
		state.subfolders = value
		prefs.subfolders = value
		closeWith('reload')
	end)

	local photosBox = {
			f:row {
				spacing = f:control_spacing(),
				fill_horizontal = 1,
				popup,
				f:checkbox {
					title = LOC '$$$/CaptureTimeSync/Subfolders=Include subfolders',
					value = bind 'subfolders',
					enabled = state.source ~= 'selection',
				},
				f:push_button {
					title = LOC '$$$/CaptureTimeSync/ChooseFolder=Choose Folder...',
					action = function() closeWith('chooseFolder') end,
				},
				f:spacer { fill_horizontal = 1 },
				f:push_button {
					title = LOC '$$$/CaptureTimeSync/Refresh=Recalculate',
					action = function() closeWith('reload') end,
				},
			},
	}
	if res.error then
		photosBox[#photosBox + 1] = para(f, res.error)
	elseif res.skipped > 0 then
		photosBox[#photosBox + 1] = para(f, LOC('$$$/CaptureTimeSync/Skipped=^1 photos without capture time were skipped.', res.skipped),
			{ font = '<system/small>' })
	end
	local content = {
		spacing = f:dialog_spacing(),
		section(f, LOC '$$$/CaptureTimeSync/Section1=1  Photos', photosBox),
	}

	local toFix, unknown = {}, 0
	local correctVerb -- set when the main button corrects
	if not res.error then
		local ref = res.groups[1]

		-- 2. result
		local result = { spacing = f:dialog_spacing(), referenceView(f, ref) }
		for c = 2, math.min(#res.groups, MAX_CAMERAS + 1) do
			local g = res.groups[c]
			result[#result + 1] = f:separator { fill_horizontal = 1 }
			result[#result + 1] = cameraView(f, ref, g)
			local status = cameraStatus(g)
			if status == 'fix' then toFix[#toFix + 1] = g end
			if status == 'unknown' then unknown = unknown + 1 end
		end
		if #res.groups - 1 > MAX_CAMERAS then
			result[#result + 1] = para(f, LOC('$$$/CaptureTimeSync/TooMany=Only the first ^1 cameras are shown.', MAX_CAMERAS + 1),
				{ font = '<system/small>' })
		end
		content[#content + 1] = section(f, LOC '$$$/CaptureTimeSync/Section2=2  Result', result)

		-- 3. correct
		if #toFix > 0 then
			local autoOk = AutoApply.available()
			local correct = { spacing = f:dialog_spacing() }

			state.autoJobs = {}
			local lowConfidence = false
			for _, g in ipairs(toFix) do
				state.autoJobs[#state.autoJobs + 1] = { label = g.label, items = g.items, offset = g.result.offset }
				if OffsetCalc.confidence(g.result) == 'low' then lowConfidence = true end
			end

			if not autoOk then
				correct[#correct + 1] = para(f, LOC '$$$/CaptureTimeSync/AutoUnavailable=Correcting needs macOS (Perl) and the bundled ExifTool.')
			else
				if lowConfidence then
					correct[#correct + 1] = f:static_text {
						title = LOC '$$$/CaptureTimeSync/LowHint=⚠  Uncertain result - check the photos above before correcting.',
						font = '<system/bold>',
					}
				end
				local view, canApply = autoView(f, catalog, toFix, ref)
				correct[#correct + 1] = view
				-- the dialog's main (blue) button corrects; no action button in
				-- the window itself, so there is nothing to click by mistake
				if canApply then
					correctVerb = #toFix == 1
						and LOC('$$$/CaptureTimeSync/CorrectCamera=Correct ^1 Now', toFix[1].label)
						or LOC '$$$/CaptureTimeSync/CorrectAll=Correct Now'
				end
			end
			content[#content + 1] = section(f, LOC '$$$/CaptureTimeSync/Section3=3  Correct', correct)
		end
	end

	-- header: stopwatch, verdict in large type, what was compared
	local sub
	if res.error then
		sub = LOC '$$$/CaptureTimeSync/SubError=Choose the photos of the shoot below.'
	else
		sub = LOC('$$$/CaptureTimeSync/Sub=^1 photos · ^2 cameras', res.photoCount, #res.groups)
	end
	table.insert(content, 1, f:row {
		spacing = f:control_spacing() * 2,
		f:picture { value = _PLUGIN:resourceId('icon.png') },
		f:column {
			spacing = f:label_spacing(),
			f:static_text { title = verdict(res, toFix, unknown), font = { name = '<system/bold>', size = 17 } },
			f:static_text {
				title = sub,
				font = '<system/small>',
			},
		},
	})
	-- footer: which version is running
	content[#content + 1] = f:static_text {
		title = LOC('$$$/CaptureTimeSync/Footer=Capture Time Sync ^1', pluginVersion()),
		font = '<system/small>',
		text_color = LrColor(0.55, 0.55, 0.55),
		fill_horizontal = 1,
		alignment = 'right',
	}
	content.bind_to_object = props

	-- main button: correct when that is possible; Close is always there
	local closeVerb = LOC '$$$/CaptureTimeSync/CloseButton=Close'
	local actionVerb = correctVerb or closeVerb
	local cancelVerb = correctVerb and closeVerb or '< exclude >'

	local last = lastCorrection(catalog)
	local answer = LrDialogs.presentModalDialog {
		title = LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync',
		contents = f:column(content),
		actionVerb = actionVerb,
		cancelVerb = cancelVerb,
		otherVerb = last and LOC('$$$/CaptureTimeSync/UndoLast=Undo ^1', describeCorrection(last)) or nil,
	}
	if answer == 'ok' and correctVerb then return 'apply' end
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
		LOC('$$$/CaptureTimeSync/ConfirmText=^1.\n\nIf Lightroom asks "Read metadata from selected file?", tick "Don\'t show again" and click Read - otherwise it asks for every photo.',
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
	local state = { source = 'active', folder = nil, folderPath = '', subfolders = prefs.subfolders ~= false }

	local answer, res
	while true do
		res = analyze(catalog, state)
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
		elseif answer ~= 'reload' then
			break
		end
	end
end)

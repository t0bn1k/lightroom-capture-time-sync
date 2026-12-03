--[[----------------------------------------------------------------------------
AutoApply.lua
Automatic mode: shifts the capture time of photos.

The Lightroom SDK cannot write the capture time, so this goes through the
files, in three checked phases:
  1. Save   - photo:saveMetadata() writes the catalog's metadata to the file
              (raw: XMP sidecar). We wait until each file has really changed,
              so step 3 can never read stale metadata back into the catalog.
  2. Shift  - the bundled ExifTool shifts the date tags in the files.
              Raw files themselves are never touched, only their sidecars.
  3. Read   - photo:readMetadata() reads the files back into the catalog.
              We wait until the catalog shows the new capture time.
A photo counts as corrected only when step 3 confirms the new time.

saveMetadata/readMetadata are not documented and return before Lightroom
has finished, hence the polling.

Must be called from within a Lightroom task.

Part of Capture Time Sync - https://github.com/t0bn1k/lightroom-capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'

local ExifArgs = require 'ExifArgs'

local AutoApply = {}

local PERL = '/usr/bin/perl'
local POLL = 0.5 -- seconds between checks

local function exiftoolPath()
	return LrPathUtils.child(LrPathUtils.child(_PLUGIN.path, 'exiftool'), 'exiftool')
end

--- true if the automatic mode can run on this computer
function AutoApply.available()
	return MAC_ENV and LrFileUtils.exists(PERL) == 'file' and LrFileUtils.exists(exiftoolPath()) == 'file'
end

--- Number of photos whose original file is not reachable (e.g. external
--- drive not connected - smart previews are not enough).
function AutoApply.countMissing(catalog, items)
	local photos = {}
	for i, it in ipairs(items) do photos[i] = it.photo end
	local raw = catalog:batchGetRawMetadata(photos, { 'path' })
	local missing = 0
	for _, p in ipairs(photos) do
		local path = (raw[p] or {}).path
		if not path or not LrFileUtils.exists(path) then missing = missing + 1 end
	end
	return missing
end

local function shellQuote(s)
	return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function mtime(path)
	if not LrFileUtils.exists(path) then return nil end
	local attr = LrFileUtils.fileAttributes(path)
	return attr and attr.fileModificationDate
end

-- run ExifTool with an argument file; returns ok, output
local function runExifTool(lines)
	local temp = LrPathUtils.getStandardFilePath('temp')
	local argFile = LrPathUtils.child(temp, 'CaptureTimeSync-exiftool.args')
	local outFile = LrPathUtils.child(temp, 'CaptureTimeSync-exiftool.out')
	local fh = assert(io.open(argFile, 'w'))
	fh:write(table.concat(lines, '\n'), '\n')
	fh:close()
	local cmd = shellQuote(PERL) .. ' ' .. shellQuote(exiftoolPath()) ..
		' -@ ' .. shellQuote(argFile) .. ' > ' .. shellQuote(outFile) .. ' 2>&1'
	local status = LrTasks.execute(cmd)
	local output = ''
	local oh = io.open(outFile, 'r')
	if oh then output = oh:read('*a') or ''; oh:close() end
	LrFileUtils.delete(argFile)
	LrFileUtils.delete(outFile)
	return status == 0, output
end

-- call photo:saveMetadata()/readMetadata() for all entries; uses write
-- access only if Lightroom asks for it
local function callForAll(catalog, entries, method, progress, from, to)
	local function loop()
		for i, e in ipairs(entries) do
			e.photo[method](e.photo)
			if progress then progress:setPortionComplete(from + (to - from) * i / #entries, 1) end
			if i % 20 == 0 then LrTasks.yield() end
		end
	end
	local ok, err = LrTasks.pcall(loop)
	if not ok and tostring(err):find('withWriteAccessDo') then
		catalog:withWriteAccessDo('Capture Time Sync', loop, { timeout = 60 })
	elseif not ok then
		error(err)
	end
end

local function canceled(progress)
	return progress and progress:isCanceled()
end

--[[
Correct the capture time of several cameras.
jobs: list of { label = 'TN4', items = <analysis items>, offset = <seconds> }
progress: optional LrProgressScope
Returns { corrected = n, skipped = { { name, reason, detail } }, canceled = bool,
          done = { { label, path, offset } } (the corrected photos, for undo) }
]]
function AutoApply.run(catalog, jobs, progress)
	local summary = { corrected = 0, skipped = {}, canceled = false, done = {} }
	local function skip(e, reason, detail)
		summary.skipped[#summary.skipped + 1] = { name = e.name, reason = reason, detail = detail }
	end

	-- collect the files to change
	local entries = {}
	for _, job in ipairs(jobs) do
		local photos = {}
		for i, it in ipairs(job.items) do photos[i] = it.photo end
		local raw = catalog:batchGetRawMetadata(photos, { 'path', 'fileFormat', 'isVirtualCopy', 'dateTimeOriginal' })
		for _, it in ipairs(job.items) do
			local m = raw[it.photo] or {}
			local e = { photo = it.photo, name = it.name, label = job.label, path = m.path, offset = job.offset, oldTime = m.dateTimeOriginal }
			if m.isVirtualCopy then
				skip(e, 'virtualCopy')
			elseif m.fileFormat == 'VIDEO' then
				skip(e, 'video')
			elseif not m.path or not LrFileUtils.exists(m.path) then
				skip(e, 'missing')
			elseif not e.oldTime then
				skip(e, 'noTime')
			else
				e.isRaw = (m.fileFormat == 'RAW')
				e.target = e.isRaw and ExifArgs.sidecarPath(m.path) or m.path
				entries[#entries + 1] = e
			end
		end
	end
	if #entries == 0 then return summary end

	-- 1. save metadata and wait until every file has changed
	if progress then progress:setCaption(LOC '$$$/CaptureTimeSync/AutoSaving=Saving metadata to the files...') end
	for _, e in ipairs(entries) do e.before = mtime(e.target) end
	callForAll(catalog, entries, 'saveMetadata', progress, 0, 0.3)

	local pending = entries
	local deadline = os.time() + math.max(30, math.ceil(#entries * 0.05))
	while #pending > 0 and os.time() <= deadline and not canceled(progress) do
		local still = {}
		for _, e in ipairs(pending) do
			local now = mtime(e.target)
			if now and now ~= e.before then e.saved = true else still[#still + 1] = e end
		end
		pending = still
		if #pending > 0 then LrTasks.sleep(POLL) end
	end
	if canceled(progress) then summary.canceled = true return summary end

	local ready = {}
	for _, e in ipairs(entries) do
		if e.saved then ready[#ready + 1] = e else skip(e, 'notSaved') end
	end
	if #ready == 0 then return summary end

	-- 2. shift the date tags with ExifTool, one command set per offset
	if progress then
		progress:setPortionComplete(0.35, 1)
		progress:setCaption(LOC '$$$/CaptureTimeSync/AutoShifting=Shifting capture times...')
	end
	local byOffset, offsets = {}, {}
	for _, e in ipairs(ready) do
		if not byOffset[e.offset] then byOffset[e.offset] = { sidecars = {}, embedded = {} }; offsets[#offsets + 1] = e.offset end
		local list = e.isRaw and byOffset[e.offset].sidecars or byOffset[e.offset].embedded
		list[#list + 1] = e.target
	end
	local lines = {}
	for _, offset in ipairs(offsets) do
		for _, l in ipairs(ExifArgs.build(byOffset[offset].sidecars, byOffset[offset].embedded, offset)) do
			lines[#lines + 1] = l
		end
	end
	local ok, output = runExifTool(lines)
	local failed = ExifArgs.failedFiles(output)
	if not ok and next(failed) == nil then
		-- ExifTool failed as a whole: nothing was changed reliably
		for _, e in ipairs(ready) do skip(e, 'exiftool', output:sub(1, 300)) end
		return summary
	end

	local shifted = {}
	for _, e in ipairs(ready) do
		if failed[e.target] then skip(e, 'exiftool', failed[e.target]) else shifted[#shifted + 1] = e end
	end
	if #shifted == 0 then return summary end

	-- 3. read the files back and wait until the catalog shows the new time
	if progress then
		progress:setPortionComplete(0.5, 1)
		progress:setCaption(LOC '$$$/CaptureTimeSync/AutoReading=Reading the corrected time into the catalog...')
	end
	callForAll(catalog, shifted, 'readMetadata', progress, 0.5, 0.9)

	pending = shifted
	deadline = os.time() + math.max(30, math.ceil(#shifted * 0.1))
	while #pending > 0 and os.time() <= deadline do
		local photos = {}
		for i, e in ipairs(pending) do photos[i] = e.photo end
		local raw = catalog:batchGetRawMetadata(photos, { 'dateTimeOriginal' })
		local still = {}
		for _, e in ipairs(pending) do
			local t = (raw[e.photo] or {}).dateTimeOriginal
			if t and math.abs(t - (e.oldTime + e.offset)) < 0.5 then
				summary.corrected = summary.corrected + 1
				summary.done[#summary.done + 1] = { label = e.label, path = e.path, offset = e.offset }
			else
				still[#still + 1] = e
			end
		end
		pending = still
		if #pending > 0 then LrTasks.sleep(POLL) end
	end
	for _, e in ipairs(pending) do skip(e, 'notApplied') end
	if progress then progress:setPortionComplete(1, 1) end
	return summary
end

return AutoApply

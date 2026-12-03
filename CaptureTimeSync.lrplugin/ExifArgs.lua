--[[----------------------------------------------------------------------------
ExifArgs.lua
Builds the ExifTool arguments that shift capture times. Pure Lua, no
Lightroom dependencies (Lua 5.1 compatible), so it can be tested outside
Lightroom.

Raw files: only the XMP sidecar is changed, never the raw file itself.
Other files (JPEG, DNG, HEIC, TIFF ...): the date tags inside the file.

Part of Capture Time Sync - https://github.com/t0bn1k/lightroom-capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local ExifArgs = {}

-- date tags Lightroom writes into an XMP sidecar (with sub-seconds and time zone)
ExifArgs.SIDECAR_TAGS = {
	'XMP-exif:DateTimeOriginal',
	'XMP-photoshop:DateCreated',
	'XMP-xmp:CreateDate',
}

-- date tags inside a JPEG/DNG/HEIC/TIFF file
ExifArgs.EMBEDDED_TAGS = {
	'EXIF:DateTimeOriginal',
	'EXIF:CreateDate',
	'XMP-exif:DateTimeOriginal',
	'XMP-photoshop:DateCreated',
	'XMP-xmp:CreateDate',
}

--- ExifTool shift operator and value for an offset in whole seconds.
--- 60 -> '+=', '0:01:00';  -3725 -> '-=', '1:02:05'
function ExifArgs.shift(seconds)
	local op = seconds < 0 and '-=' or '+='
	local a = math.floor(math.abs(seconds) + 0.5)
	local value = string.format('%d:%02d:%02d', math.floor(a / 3600), math.floor((a % 3600) / 60), a % 60)
	return op, value
end

--- Sidecar path of a raw file: same name with the extension .xmp
function ExifArgs.sidecarPath(path)
	local base = path:match('^(.*)%.[^./\\]+$') or path
	return base .. '.xmp'
end

local function addCommand(lines, tags, files, op, value)
	if #files == 0 then return end
	lines[#lines + 1] = '-overwrite_original'
	for _, tag in ipairs(tags) do
		lines[#lines + 1] = '-' .. tag .. op .. value
	end
	for _, f in ipairs(files) do lines[#lines + 1] = f end
	lines[#lines + 1] = '-execute'
end

--- Lines of an ExifTool argument file (-@) that shift all given files by
--- `seconds`. sidecars: XMP files of raws; embedded: other image files.
function ExifArgs.build(sidecars, embedded, seconds)
	local op, value = ExifArgs.shift(seconds)
	local lines = {}
	addCommand(lines, ExifArgs.SIDECAR_TAGS, sidecars, op, value)
	addCommand(lines, ExifArgs.EMBEDDED_TAGS, embedded, op, value)
	return lines
end

--- Files ExifTool reported an error for (lines like "Error: ... - /path/file").
function ExifArgs.failedFiles(output)
	local failed = {}
	for line in (output or ''):gmatch('[^\r\n]+') do
		if line:match('^Error') then
			local file = line:match(' %- (.+)$')
			if file then failed[file] = line end
		end
	end
	return failed
end

return ExifArgs

--[[----------------------------------------------------------------------------
PluginInfo.lua
The plug-in's own section in File > Plug-in Manager: what it does, where to
start it, whether the automatic mode can run, links, and updates.

Updates: the latest GitHub release is checked when the section opens.
"Install Update" downloads its zip, unpacks it and replaces the plug-in
folder's contents (macOS; curl, ditto, rsync). A plug-in that runs from a
git checkout is never overwritten - update that with git.

Part of Capture Time Sync - https://github.com/t0bn1k/lightroom-capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local LrDialogs = import 'LrDialogs'
local LrFileUtils = import 'LrFileUtils'
local LrFunctionContext = import 'LrFunctionContext'
local LrHttp = import 'LrHttp'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'

local AutoApply = require 'AutoApply'
local UpdateCheck = require 'UpdateCheck'

local bind = LrView.bind

local HOME = 'https://github.com/t0bn1k/lightroom-capture-time-sync'

local function exiftoolVersion()
	local path = LrPathUtils.child(LrPathUtils.child(_PLUGIN.path, 'exiftool'), 'VERSION')
	local text = LrFileUtils.exists(path) and LrFileUtils.readFile(path) or nil
	return text and text:match('[%d%.]+') or '?'
end

--------------------------------------------------------------------------------
-- updates

local function installedVersion()
	local text = LrFileUtils.readFile(LrPathUtils.child(_PLUGIN.path, 'Info.lua'))
	return UpdateCheck.versionOfInfo(text)
end

-- a plug-in folder inside a git checkout belongs to a developer
local function isGitCheckout()
	return LrFileUtils.exists(LrPathUtils.child(LrPathUtils.parent(_PLUGIN.path), '.git')) ~= false
end

local function shellQuote(s)
	return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- asks GitHub for the latest release; results go into the property table
local function checkForUpdate(props)
	props.CTS_release = nil
	props.CTS_canInstall = false
	props.CTS_page = UpdateCheck.RELEASES
	props.CTS_status = LOC '$$$/CaptureTimeSync/UpdChecking=Checking for updates...'
	LrTasks.startAsyncTask(function()
		local installed = installedVersion()
		local ok, body, headers = LrTasks.pcall(LrHttp.get, UpdateCheck.API, {
			{ field = 'User-Agent', value = 'CaptureTimeSync-Lightroom-Plugin' },
			{ field = 'Accept', value = 'application/vnd.github+json' },
		}, 15)
		local status = ok and headers and headers.status
		local release = ok and status == 200 and UpdateCheck.parseRelease(body) or nil
		-- "What's New" shows the latest release's notes, also when up to date
		if release and release.page then props.CTS_page = release.page end
		if not ok or not body then
			props.CTS_status = LOC '$$$/CaptureTimeSync/UpdOffline=No connection to GitHub. Try again later.'
		elseif status == 404 then
			props.CTS_status = LOC '$$$/CaptureTimeSync/UpdNone=No published version found.'
		elseif not (release and release.version and installed) then
			props.CTS_status = LOC('$$$/CaptureTimeSync/UpdError=Could not read the answer from GitHub (status ^1).', tostring(status))
		elseif UpdateCheck.isNewer(release.version, installed) then
			props.CTS_release = release
			props.CTS_canInstall = release.zip ~= nil and MAC_ENV and not isGitCheckout()
			props.CTS_status = LOC('$$$/CaptureTimeSync/UpdAvailable=Version ^1 is available (installed: ^2).',
				UpdateCheck.format(release.version), UpdateCheck.format(installed))
		else
			props.CTS_status = LOC('$$$/CaptureTimeSync/UpdCurrent=✓  Up to date (version ^1).', UpdateCheck.format(installed))
		end
	end)
end

-- download, unpack, check and copy over the plug-in folder
local function installUpdate(props)
	local release = props.CTS_release
	if not release or not release.zip then return end
	LrFunctionContext.postAsyncTaskWithContext('CaptureTimeSync.update', function(context)
		LrDialogs.attachErrorDialogToFunctionContext(context)
		local answer = LrDialogs.confirm(
			LOC('$$$/CaptureTimeSync/UpdConfirm=Install version ^1?', UpdateCheck.format(release.version)),
			LOC '$$$/CaptureTimeSync/UpdConfirmText=The plug-in folder is replaced with the new version. Restart Lightroom afterwards.',
			LOC '$$$/CaptureTimeSync/UpdInstall=Install Update')
		if answer ~= 'ok' then return end

		props.CTS_status = LOC '$$$/CaptureTimeSync/UpdDownloading=Downloading...'
		local tmp = LrPathUtils.child(LrPathUtils.getStandardFilePath('temp'), 'CaptureTimeSync-update')
		LrFileUtils.delete(tmp)
		LrFileUtils.createAllDirectories(tmp)
		local zip = LrPathUtils.child(tmp, 'update.zip')
		local unpacked = LrPathUtils.child(tmp, 'unpacked')

		local function fail(text)
			props.CTS_status = text
			LrDialogs.message(LOC '$$$/CaptureTimeSync/UpdFailed=The update could not be installed.', text, 'warning')
		end

		if LrTasks.execute('/usr/bin/curl -fsSL -o ' .. shellQuote(zip) .. ' ' .. shellQuote(release.zip)) ~= 0 then
			return fail(LOC '$$$/CaptureTimeSync/UpdDownloadFailed=Download failed.')
		end
		if LrTasks.execute('/usr/bin/ditto -x -k ' .. shellQuote(zip) .. ' ' .. shellQuote(unpacked)) ~= 0 then
			return fail(LOC '$$$/CaptureTimeSync/UpdUnzipFailed=The download could not be unpacked.')
		end
		-- the zip contains the folder CaptureTimeSync.lrplugin; it must carry the announced version
		local newFolder = LrPathUtils.child(unpacked, 'CaptureTimeSync.lrplugin')
		local newVersion = UpdateCheck.versionOfInfo(LrFileUtils.readFile(LrPathUtils.child(newFolder, 'Info.lua')) or '')
		if not newVersion or UpdateCheck.format(newVersion) ~= UpdateCheck.format(release.version) then
			return fail(LOC '$$$/CaptureTimeSync/UpdWrongContent=The download does not contain the expected version.')
		end
		if LrTasks.execute('/usr/bin/rsync -a --delete ' .. shellQuote(newFolder .. '/') .. ' ' .. shellQuote(_PLUGIN.path .. '/')) ~= 0 then
			return fail(LOC '$$$/CaptureTimeSync/UpdCopyFailed=The plug-in folder could not be replaced.')
		end
		LrFileUtils.delete(tmp)

		props.CTS_canInstall = false
		props.CTS_status = LOC('$$$/CaptureTimeSync/UpdDone=Version ^1 installed - please restart Lightroom.', UpdateCheck.format(release.version))
		LrDialogs.message(props.CTS_status, nil, 'info')
	end)
end

local function updateSection(f, props)
	local hint
	if isGitCheckout() then
		hint = LOC '$$$/CaptureTimeSync/UpdGitHint=Runs from a git checkout - update it with git.'
	elseif not MAC_ENV then
		hint = LOC '$$$/CaptureTimeSync/UpdWinHint=On Windows: download the zip and replace the plug-in folder.'
	end
	local rows = {
		title = LOC '$$$/CaptureTimeSync/UpdTitle=Updates',
		-- bind explicitly: without it the status text stayed empty
		bind_to_object = props,
		spacing = f:control_spacing(),
		-- status on its own line, buttons below: one row was too wide
		f:static_text { title = bind 'CTS_status', width_in_chars = 60 },
		f:row {
			spacing = f:control_spacing(),
			f:push_button {
				title = LOC '$$$/CaptureTimeSync/UpdCheck=Check Again',
				action = function() checkForUpdate(props) end,
			},
			f:push_button {
				title = LOC '$$$/CaptureTimeSync/UpdPage=What\'s New',
				action = function()
					LrHttp.openUrlInBrowser(props.CTS_page or UpdateCheck.RELEASES)
				end,
			},
			f:push_button {
				title = LOC '$$$/CaptureTimeSync/UpdInstall=Install Update',
				enabled = bind 'CTS_canInstall',
				action = function() installUpdate(props) end,
			},
		},
	}
	if hint then rows[#rows + 1] = f:static_text { title = hint, font = '<system/small>' } end
	return rows
end

--------------------------------------------------------------------------------

local function sectionsForTopOfDialog(f, props)
	checkForUpdate(props)

	local auto
	if AutoApply.available() then
		auto = LOC('$$$/CaptureTimeSync/InfoAutoOk=✓  Automatic mode ready (ExifTool ^1)', exiftoolVersion())
	else
		auto = LOC '$$$/CaptureTimeSync/InfoAutoNo=✗  Automatic mode unavailable - needs macOS (Perl) and the bundled ExifTool'
	end

	return {
		{
			title = LOC '$$$/CaptureTimeSync/PluginName=Capture Time Sync',
			f:row {
				spacing = f:control_spacing() * 2,
				f:picture { value = _PLUGIN:resourceId('icon.png') },
				f:column {
					spacing = f:label_spacing(),
					fill_horizontal = 1,
					f:static_text {
						title = LOC '$$$/CaptureTimeSync/InfoTagline=Finds the clock offset between cameras of one shoot and corrects it.',
						font = '<system/bold>',
					},
					f:static_text {
						title = LOC '$$$/CaptureTimeSync/InfoWhere=Start: Library > Plug-in Extras > Sync Camera Clocks...',
						font = '<system/small>',
					},
					f:static_text { title = auto, font = '<system/small>' },
					f:row {
						spacing = f:control_spacing(),
						f:push_button {
							title = LOC '$$$/CaptureTimeSync/InfoGuide=Guide',
							action = function() LrHttp.openUrlInBrowser(HOME .. '#readme') end,
						},
						f:push_button {
							title = LOC '$$$/CaptureTimeSync/InfoIssue=Report a Problem',
							action = function() LrHttp.openUrlInBrowser(HOME .. '/issues') end,
						},
					},
				},
			},
		},
		updateSection(f, props),
	}
end

return {
	sectionsForTopOfDialog = sectionsForTopOfDialog,
}

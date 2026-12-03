--[[----------------------------------------------------------------------------
PluginInfo.lua
The plug-in's own section in File > Plug-in Manager: what it does, where to
start it, whether the automatic mode can run, and links.

Part of Capture Time Sync - https://github.com/t0bn1k/capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local LrFileUtils = import 'LrFileUtils'
local LrHttp = import 'LrHttp'
local LrPathUtils = import 'LrPathUtils'

local AutoApply = require 'AutoApply'

local HOME = 'https://github.com/t0bn1k/capture-time-sync'

local function exiftoolVersion()
	local path = LrPathUtils.child(LrPathUtils.child(_PLUGIN.path, 'exiftool'), 'VERSION')
	local text = LrFileUtils.exists(path) and LrFileUtils.readFile(path) or nil
	return text and text:match('[%d%.]+') or '?'
end

local function sectionsForTopOfDialog(f, _)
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
	}
end

return {
	sectionsForTopOfDialog = sectionsForTopOfDialog,
}

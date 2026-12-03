--[[----------------------------------------------------------------------------
Capture Time Sync - Lightroom Classic plug-in
Finds the clock offset between two or more cameras used in the same shoot.
https://github.com/t0bn1k/capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

return {
	LrSdkVersion = 10.0,
	LrSdkMinimumVersion = 6.0,

	LrToolkitIdentifier = 'com.github.t0bn1k.capturetimesync',
	LrPluginName = LOC "$$$/CaptureTimeSync/PluginName=Capture Time Sync",
	LrPluginInfoUrl = 'https://github.com/t0bn1k/capture-time-sync',

	-- Library > Plug-in Extras
	LrLibraryMenuItems = {
		{
			title = LOC "$$$/CaptureTimeSync/MenuTitle=Sync Camera Clocks...",
			file = 'SyncDialog.lua',
			enabledWhen = 'photosSelected',
		},
	},
	-- File > Plug-in Extras
	LrExportMenuItems = {
		{
			title = LOC "$$$/CaptureTimeSync/MenuTitle=Sync Camera Clocks...",
			file = 'SyncDialog.lua',
			enabledWhen = 'photosSelected',
		},
	},

	VERSION = { major = 0, minor = 1, revision = 0, build = 0 },
}

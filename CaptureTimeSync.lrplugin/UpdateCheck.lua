--[[----------------------------------------------------------------------------
UpdateCheck.lua
Pure helpers for the update check in the Plug-in Manager: version numbers,
the GitHub "latest release" answer, the plug-in's own version.
No Lightroom dependencies, so it can be tested outside Lightroom.

Part of Capture Time Sync - https://github.com/t0bn1k/lightroom-capture-time-sync
License: MIT
------------------------------------------------------------------------------]]

local UpdateCheck = {}

UpdateCheck.REPO = 't0bn1k/lightroom-capture-time-sync'
UpdateCheck.API = 'https://api.github.com/repos/' .. UpdateCheck.REPO .. '/releases/latest'
UpdateCheck.RELEASES = 'https://github.com/' .. UpdateCheck.REPO .. '/releases'

--- "v0.5.0", "0.5", "0.5.0-beta" -> { 0, 5, 0 }; nil if there is no number
function UpdateCheck.parseVersion(text)
	if type(text) ~= 'string' then return nil end
	local major, rest = text:match('(%d+)(.*)')
	if not major then return nil end
	local v, pos = { tonumber(major) }, 1
	while true do
		local n, after = rest:match('^%.(%d+)()', pos)
		if not n then break end
		v[#v + 1] = tonumber(n)
		pos = after
	end
	while #v < 3 do v[#v + 1] = 0 end
	return v
end

--- true if version a is newer than version b (tables from parseVersion)
function UpdateCheck.isNewer(a, b)
	for i = 1, math.max(#a, #b) do
		local x, y = a[i] or 0, b[i] or 0
		if x ~= y then return x > y end
	end
	return false
end

function UpdateCheck.format(v)
	return string.format('%d.%d.%d', v[1], v[2], v[3])
end

--- the plug-in's version from the text of Info.lua
function UpdateCheck.versionOfInfo(text)
	if type(text) ~= 'string' then return nil end
	local major = text:match('major%s*=%s*(%d+)')
	local minor = text:match('minor%s*=%s*(%d+)')
	local revision = text:match('revision%s*=%s*(%d+)')
	if not (major and minor and revision) then return nil end
	return { tonumber(major), tonumber(minor), tonumber(revision) }
end

--- tag, release page and zip download from GitHub's JSON answer.
--- Lightroom has no JSON parser; the fields we need are plain strings.
--- The release's own html_url comes before the author's in the answer.
function UpdateCheck.parseRelease(json)
	if type(json) ~= 'string' then return nil end
	local tag = json:match('"tag_name"%s*:%s*"([^"]+)"')
	if not tag then return nil end
	return {
		tag = tag,
		version = UpdateCheck.parseVersion(tag),
		page = json:match('"html_url"%s*:%s*"([^"]+)"'),
		zip = json:match('"browser_download_url"%s*:%s*"([^"]+%.zip)"'),
	}
end

return UpdateCheck

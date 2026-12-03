--[[
Tests for UpdateCheck (version numbers, GitHub answer). Run from the
repository root:
    lua test/update_test.lua
]]
package.path = './CaptureTimeSync.lrplugin/?.lua;' .. package.path
local UpdateCheck = require 'UpdateCheck'

local failures = 0
local function check(name, cond, msg)
	if cond then
		print('ok    ' .. name)
	else
		failures = failures + 1
		print('FAIL  ' .. name .. (msg and (' - ' .. msg) or ''))
	end
end

local v = UpdateCheck.parseVersion
local fmt = UpdateCheck.format

check('parse v-tag', fmt(v('v0.5.0')) == '0.5.0')
check('parse short', fmt(v('1.2')) == '1.2.0')
check('parse suffix', fmt(v('v2.10.3-beta')) == '2.10.3')
check('parse nonsense', v('latest') == nil)
check('parse nil', v(nil) == nil)

check('newer minor', UpdateCheck.isNewer(v('0.5.0'), v('0.4.9')))
check('newer numeric not text', UpdateCheck.isNewer(v('0.10.0'), v('0.9.0')))
check('same is not newer', not UpdateCheck.isNewer(v('0.5.0'), v('v0.5.0')))
check('older is not newer', not UpdateCheck.isNewer(v('0.4.0'), v('0.5.0')))

local info = io.open('CaptureTimeSync.lrplugin/Info.lua'):read('*a')
local own = UpdateCheck.versionOfInfo(info)
check('version of Info.lua', own ~= nil and #own == 3)
check('version of text', fmt(UpdateCheck.versionOfInfo('VERSION = { major = 1, minor = 2, revision = 3, build = 0 }')) == '1.2.3')

local json = [[{
  "url": "https://api.github.com/repos/x/y/releases/1",
  "html_url": "https://github.com/x/y/releases/tag/v0.6.0",
  "tag_name": "v0.6.0",
  "author": { "login": "x", "html_url": "https://github.com/x" },
  "assets": [ { "name": "CaptureTimeSync-0.6.0.zip",
    "browser_download_url": "https://github.com/x/y/releases/download/v0.6.0/CaptureTimeSync-0.6.0.zip" } ]
}]]
local r = UpdateCheck.parseRelease(json)
check('release tag', r and r.tag == 'v0.6.0')
check('release version', r and fmt(r.version) == '0.6.0')
check('release page, not author', r and r.page == 'https://github.com/x/y/releases/tag/v0.6.0')
check('release zip', r and r.zip == 'https://github.com/x/y/releases/download/v0.6.0/CaptureTimeSync-0.6.0.zip')
check('release without assets', UpdateCheck.parseRelease('{"tag_name":"v1.0.0"}').zip == nil)
check('not a release', UpdateCheck.parseRelease('{"message":"Not Found"}') == nil)

print(failures == 0 and '\nAll tests passed.' or ('\n' .. failures .. ' test(s) failed.'))
os.exit(failures == 0 and 0 or 1)

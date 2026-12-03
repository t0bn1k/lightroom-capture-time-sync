--[[
Checks that code and translations fit together. Run from the repository root:
    lua test/strings_test.lua
- every LOC key in the code has a German translation, and no translation is unused
- a key has the same default text wherever the code uses it
- translation and default text use the same ^1, ^2, ... placeholders
]]
local DIR = 'CaptureTimeSync.lrplugin/'
local FILES = { 'Info.lua', 'SyncDialog.lua', 'AutoApply.lua', 'Analysis.lua', 'OffsetCalc.lua',
	'ExifArgs.lua', 'PluginInfo.lua', 'UpdateCheck.lua' }

local failures = 0
local function check(name, cond, msg)
	if not cond then
		failures = failures + 1
		print('FAIL  ' .. name .. (msg and (' - ' .. msg) or ''))
	end
end

local function read(path)
	local f = assert(io.open(path, 'rb'), 'cannot open ' .. path)
	local text = f:read('*a')
	f:close()
	return text
end

local function placeholders(text)
	local set, list = {}, {}
	for n in text:gmatch('%^(%d)') do
		if not set[n] then set[n] = true; list[#list + 1] = n end
	end
	table.sort(list)
	return table.concat(list, ',')
end

-- defaults from the code: '$$$/CaptureTimeSync/Key=Text' with ' or " quotes
local defaults = {}
for _, file in ipairs(FILES) do
	local code = read(DIR .. file)
	for quote, key, text in code:gmatch('([\'"])%$%$%$/CaptureTimeSync/(%w+)=(.-[^\\])%1') do
		text = text:gsub("\\'", "'")
		if defaults[key] and defaults[key] ~= text then
			check('same default for ' .. key, false, file)
		end
		defaults[key] = text
	end
end

local translations = {}
for key, text in read(DIR .. 'TranslatedStrings_de.txt'):gmatch('"%$%$%$/CaptureTimeSync/(%w+)=(.-)"\n') do
	check('translated once: ' .. key, translations[key] == nil)
	translations[key] = text
end

local count = 0
for key, text in pairs(defaults) do
	count = count + 1
	local de = translations[key]
	check('German text for ' .. key, de ~= nil)
	if de then
		check('placeholders of ' .. key, placeholders(de) == placeholders(text),
			placeholders(text) .. ' vs ' .. placeholders(de))
	end
end
for key in pairs(translations) do
	check('translation used: ' .. key, defaults[key] ~= nil)
end
check('keys found', count > 50, tostring(count))

print(failures == 0 and ('ok    ' .. count .. ' texts match\n\nAll tests passed.') or ('\n' .. failures .. ' problem(s).'))
os.exit(failures == 0 and 0 or 1)

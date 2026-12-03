--[[
Checks MarginBridge.lua outside Lightroom with small stand-ins for the
Lightroom SDK modules it imports.

  lua5.1 lightroom/tests/bridge_test.lua
  MARGIN_EXECUTABLE=src-tauri/target/debug/liubai lua5.1 lightroom/tests/bridge_test.lua

With MARGIN_EXECUTABLE set, the request/response round trip runs against a
real Margin build (POSIX shell quoting, as on macOS).
]]

local here = debug.getinfo(1, 'S').source:sub(2):match('^(.*)/[^/]*$') or '.'
package.path = here .. '/../Margin.lrplugin/?.lua;' .. package.path

local prefs = {}
local temp = os.getenv('TMPDIR') or '/tmp'

local stubs = {
	LrDate = {
		currentTime = function() return os.time() end,
		timeToUserFormat = function(t, format) return os.date(format, t) end,
	},
	LrExportSession = {},
	LrFileUtils = {
		exists = function(path)
			local f = io.open(path, 'rb')
			if f then f:close(); return 'file' end
			return false
		end,
		delete = function(path) os.remove(path) end,
		createAllDirectories = function(path) os.execute("mkdir -p '" .. path .. "'") end,
	},
	LrPathUtils = {
		child = function(a, b) return a .. '/' .. b end,
		getStandardFilePath = function(name)
			if name == 'temp' then return temp end
			return os.getenv('HOME') or '/root'
		end,
		parent = function(p) return (p:match('^(.*)/[^/]*$')) end,
		leafName = function(p) return (p:match('([^/]*)$')) end,
	},
	LrPrefs = { prefsForPlugin = function() return prefs end },
	LrTasks = {
		execute = function(command)
			local ok, _, code = os.execute(command)
			if type(ok) == 'number' then return ok end
			return code or 0
		end,
	},
}
function import(name) return assert(stubs[name], 'unexpected import ' .. name) end
MAC_ENV, WIN_ENV = true, false

local Bridge = require 'MarginBridge'
local failures = 0
local function check(condition, message)
	if not condition then
		failures = failures + 1
		print('FAIL ' .. message)
	else
		print('ok   ' .. message)
	end
end

check(Bridge.quote("/a/it's here") == "'/a/it'\\''s here'", 'single quotes are escaped for the shell')
check(Bridge.commandLine('/A b/liubai', '/t/r q.txt', '/t/s.txt') == "'/A b/liubai' --lightroom '/t/r q.txt' '/t/s.txt'", 'command line quotes every path')
WIN_ENV = true
check(Bridge.commandLine('C:\\M\\liubai.exe', 'C:\\t\\r.txt', 'C:\\t\\s.txt') == '""C:\\M\\liubai.exe" --lightroom "C:\\t\\r.txt" "C:\\t\\s.txt""', 'Windows line is wrapped for cmd.exe')
WIN_ENV = false

local text = Bridge.requestText({ command = 'render', template = 'builtin:gallery', watermark = 'keep', output = '/out', organize = 'batch', batch = '2026-12-03 15.00.00' }, {
	{ path = '/tmp/a b.jpg', date = '2026-11-20' },
	{ path = '/tmp/c.jpg' },
})
check(text == 'command=render\ntemplate=builtin:gallery\nwatermark=keep\noutput=/out\norganize=batch\nbatch=2026-12-03 15.00.00\ninput=/tmp/a b.jpg\t2026-11-20\ninput=/tmp/c.jpg\n', 'request text matches the Rust parser format')
check(not pcall(Bridge.requestText, { command = 'render', output = '/o\nx' }, {}), 'values with line breaks are refused')

local parsed = Bridge.parseResponse('status=ok\ntemplate=saved:t1\t我的黑框\t我的黑框\tsaved\noutput=/in.jpg\t/out/2026-11-20/in-framed.jpg\nfailed=/x.jpg\t找不到照片\npreview=/p.jpg\t800\t600\n')
check(parsed.status == 'ok' and parsed.templates[1].id == 'saved:t1' and parsed.templates[1].category == 'saved', 'templates are parsed')
check(parsed.outputs[1].path == '/out/2026-11-20/in-framed.jpg' and parsed.failed[1].reason == '找不到照片', 'outputs and failures are parsed')
check(parsed.preview.width == 800 and parsed.preview.height == 600, 'preview size is parsed')
check(Bridge.parseResponse('').message ~= nil, 'an empty response becomes an error message')

prefs.executable = '/definitely/missing/Margin.app'
check(Bridge.run({ command = 'templates' }, {}).message:find('找不到 Margin') ~= nil, 'a missing app gives an actionable message')

local executable = os.getenv('MARGIN_EXECUTABLE')
if executable then
	prefs.executable = executable
	local items = Bridge.templateItems()
	check(#items > 10 and items[1].value == 'current' and items[2].title:find('内置') ~= nil, 'template menu comes from the real app')

	local work = temp .. '/margin-bridge-test-' .. tostring(os.time())
	os.execute("mkdir -p '" .. work .. "/lr render'")
	local source = work .. "/lr render/DSC'01.jpg"
	assert(os.execute("cp '" .. here .. "/fixture.jpg' \"" .. source .. '"'))
	local photo = {
		getRawMetadata = function(_, key)
			if key == 'dateTimeOriginal' then return os.time({ year = 2026, month = 11, day = 20, hour = 12 }) end
			if key == 'path' then return '/Volumes/Photos/2026-11-20 悉尼/DSC01.ARW' end
		end,
	}
	local settings = { template = 'builtin:gallery', keepWatermark = true, organize = 'date', output = work .. '/framed' }
	local result = Bridge.frameRendered(source, photo, settings, '2026-12-03 15.00.00')
	check(result.status == 'ok' and result.outputs[1] and result.outputs[1].path == work .. "/framed/2026-11-20/DSC'01-framed.jpg", 'date folder comes from the capture date')

	settings.organize = 'folder'
	result = Bridge.frameRendered(source, photo, settings, '2026-12-03 15.00.00')
	check(result.outputs[1] and result.outputs[1].path == work .. "/framed/2026-11-20 悉尼/DSC'01-framed.jpg", 'source folder name is used as the import batch')

	settings.organize = 'batch'
	result = Bridge.frameRendered(source, photo, settings, '2026-12-03 15.00.00')
	check(result.outputs[1] and result.outputs[1].path == work .. "/framed/2026-12-03 15.00.00/DSC'01-framed.jpg", 'export batch folder is used')

	local preview = Bridge.run({ command = 'preview', template = 'current', watermark = 'none', previewOutput = work .. '/preview.jpg' }, { { path = source } })
	check(preview.status == 'ok' and preview.preview and preview.preview.width > 0, 'preview renders through the real app')
	os.execute("rm -rf '" .. work .. "'")
else
	print('skip real-app round trip (set MARGIN_EXECUTABLE)')
end

if failures > 0 then
	print(failures .. ' check(s) failed')
	os.exit(1)
end
print('all checks passed')

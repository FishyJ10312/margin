--[[
Shared helpers: find the installed Margin app, talk to its headless
`--lightroom` entry through small text files, and render photos from
Lightroom before framing them.

The request and response are UTF-8 text with one key=value per line (see
src-tauri/src/lightroom.rs), so no JSON library is needed here.
]]

local LrDate = import 'LrDate'
local LrExportSession = import 'LrExportSession'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrPrefs = import 'LrPrefs'
local LrTasks = import 'LrTasks'

local Bridge = {}

Bridge.ORGANIZE_ITEMS = {
	{ title = '按拍摄日期', value = 'date' },
	{ title = '按原片所在文件夹（导入批次）', value = 'folder' },
	{ title = '按每次导出', value = 'batch' },
	{ title = '不分文件夹', value = 'flat' },
}

Bridge.CURRENT_ITEM = { title = 'Margin 当前设置', value = 'current' }

Bridge.MODE_ITEMS = {
	{ title = '在 Margin 中编辑后导出', value = 'edit' },
	{ title = '直接加框导出（不打开 Margin）', value = 'direct' },
}

local NOT_FOUND = '找不到 Margin。请先安装 Margin，或在“文件 > 增效工具管理器 > Margin 加框”中选择 Margin 的位置。'

local MAC_EXECUTABLE = 'Contents/MacOS/liubai'

function Bridge.prefs()
	return LrPrefs.prefsForPlugin()
end

function Bridge.defaultOutput()
	return LrPathUtils.child(LrPathUtils.getStandardFilePath('pictures'), 'Margin 加框')
end

--- Settings shared by the export destination and the menu item.
function Bridge.savedSettings()
	local prefs = Bridge.prefs()
	return {
		template = prefs.template or 'current',
		keepWatermark = prefs.keepWatermark ~= false,
		organize = prefs.organize or 'date',
		output = (prefs.output and prefs.output ~= '') and prefs.output or Bridge.defaultOutput(),
		reveal = prefs.reveal ~= false,
		mode = prefs.mode == 'direct' and 'direct' or 'edit',
	}
end

function Bridge.saveSettings(settings)
	local prefs = Bridge.prefs()
	prefs.template = settings.template
	prefs.keepWatermark = settings.keepWatermark
	prefs.organize = settings.organize
	prefs.output = settings.output
	prefs.reveal = settings.reveal
	if settings.mode then
		prefs.mode = settings.mode
	end
end

function Bridge.candidates()
	local home = LrPathUtils.getStandardFilePath('home')
	if WIN_ENV then
		local localData = LrPathUtils.child(LrPathUtils.child(home, 'AppData'), 'Local')
		return {
			LrPathUtils.child(LrPathUtils.child(localData, 'Margin'), 'liubai.exe'),
			LrPathUtils.child(LrPathUtils.child(localData, 'Margin'), 'Margin.exe'),
			'C:\\Program Files\\Margin\\liubai.exe',
			'C:\\Program Files\\Margin\\Margin.exe',
		}
	end
	return {
		'/Applications/Margin.app/' .. MAC_EXECUTABLE,
		LrPathUtils.child(home, 'Applications') .. '/Margin.app/' .. MAC_EXECUTABLE,
	}
end

--- The executable to run, or nil when Margin cannot be found.
function Bridge.executable()
	local chosen = Bridge.prefs().executable
	if chosen and chosen ~= '' then
		if not WIN_ENV and chosen:sub(-4) == '.app' then
			chosen = chosen .. '/' .. MAC_EXECUTABLE
		end
		if LrFileUtils.exists(chosen) == 'file' then
			return chosen
		end
	end
	for _, path in ipairs(Bridge.candidates()) do
		if LrFileUtils.exists(path) == 'file' then
			return path
		end
	end
	return nil
end

function Bridge.quote(value)
	if WIN_ENV then
		return '"' .. value .. '"'
	end
	return "'" .. (string.gsub(value, "'", "'\\''")) .. "'"
end

function Bridge.commandLine(executable, request, response)
	local line = Bridge.quote(executable) .. ' --lightroom ' .. Bridge.quote(request) .. ' ' .. Bridge.quote(response)
	if WIN_ENV then
		-- cmd.exe strips one outer pair of quotes from the whole line.
		line = '"' .. line .. '"'
	end
	return line
end

function Bridge.requestText(options, inputs)
	local lines = {}
	local function add(key, value)
		if value == nil or value == '' then
			return
		end
		value = tostring(value)
		if string.find(value, '[\r\n]') then
			error('Margin 请求中的 ' .. key .. ' 不能包含换行')
		end
		lines[#lines + 1] = key .. '=' .. value
	end
	add('command', options.command)
	add('template', options.template)
	add('watermark', options.watermark)
	add('output', options.output)
	add('organize', options.organize)
	add('batch', options.batch)
	add('preview_output', options.previewOutput)
	for _, input in ipairs(inputs or {}) do
		if input.date then
			add('input', input.path .. '\t' .. input.date)
		else
			add('input', input.path)
		end
	end
	return table.concat(lines, '\n') .. '\n'
end

local function split(value, separator)
	local fields = {}
	local start = 1
	while true do
		local first, last = string.find(value, separator, start, true)
		if not first then
			fields[#fields + 1] = string.sub(value, start)
			return fields
		end
		fields[#fields + 1] = string.sub(value, start, first - 1)
		start = last + 1
	end
end

function Bridge.parseResponse(text)
	local result = { status = 'error', templates = {}, outputs = {}, failed = {} }
	for line in string.gmatch((text or '') .. '\n', '([^\n]*)\n') do
		local key, value = string.match(line, '^([%w_]+)=(.*)$')
		if key == 'status' then
			result.status = value
		elseif key == 'message' then
			result.message = value
		elseif key == 'template' then
			local f = split(value, '\t')
			result.templates[#result.templates + 1] = { id = f[1], name = f[2], english = f[3], category = f[4] }
		elseif key == 'output' then
			local f = split(value, '\t')
			result.outputs[#result.outputs + 1] = { input = f[1], path = f[2] }
		elseif key == 'failed' then
			local f = split(value, '\t')
			result.failed[#result.failed + 1] = { input = f[1], reason = f[2] }
		elseif key == 'preview' then
			local f = split(value, '\t')
			result.preview = { path = f[1], width = tonumber(f[2]), height = tonumber(f[3]) }
		end
	end
	if result.status ~= 'ok' and not result.message then
		result.message = 'Margin 没有返回结果'
	end
	return result
end

local counter = 0

function Bridge.tempFolder()
	local folder = LrPathUtils.child(LrPathUtils.getStandardFilePath('temp'), 'Margin-Lightroom')
	LrFileUtils.createAllDirectories(folder)
	return folder
end

function Bridge.uniquePath(folder, prefix, extension)
	counter = counter + 1
	local stamp = math.floor(LrDate.currentTime() * 1000) % 1000000000
	return LrPathUtils.child(folder, string.format('%s-%d-%d-%d.%s', prefix, stamp, counter, math.random(100000, 999999), extension))
end

local function failure(message)
	return { status = 'error', message = message, templates = {}, outputs = {}, failed = {} }
end

--- Run one request. Must be called from an asynchronous task.
function Bridge.run(options, inputs)
	local executable = Bridge.executable()
	if not executable then
		return failure(NOT_FOUND)
	end
	local folder = Bridge.tempFolder()
	local request = Bridge.uniquePath(folder, 'request', 'txt')
	local response = Bridge.uniquePath(folder, 'response', 'txt')
	local ok, text = pcall(Bridge.requestText, options, inputs)
	if not ok then
		return failure(tostring(text))
	end
	local file = io.open(request, 'wb')
	if not file then
		return failure('无法写入临时文件：' .. request)
	end
	file:write(text)
	file:close()
	local status = LrTasks.execute(Bridge.commandLine(executable, request, response))
	local answer
	local handle = io.open(response, 'rb')
	if handle then
		answer = handle:read('*a')
		handle:close()
	end
	LrFileUtils.delete(request)
	LrFileUtils.delete(response)
	if not answer then
		return failure('Margin 没有完成（退出码 ' .. tostring(status) .. '）。请确认已安装支持 Lightroom 的 Margin 版本。')
	end
	return Bridge.parseResponse(answer)
end

function Bridge.templateItems()
	local result = Bridge.run({ command = 'templates' }, {})
	if result.status ~= 'ok' then
		return { Bridge.CURRENT_ITEM }, result.message
	end
	local items = {}
	for _, t in ipairs(result.templates) do
		local title = t.name
		if t.category == 'saved' then
			title = '我的模板 · ' .. t.name
		elseif t.category ~= 'current' then
			title = '内置 · ' .. t.name
		end
		items[#items + 1] = { title = title, value = t.id }
	end
	return items
end

--- YYYY-MM-DD from Lightroom's capture time, if the photo has one.
function Bridge.captureDate(photo)
	local time = photo:getRawMetadata('dateTimeOriginal')
		or photo:getRawMetadata('dateTimeDigitized')
		or photo:getRawMetadata('dateTime')
	if type(time) == 'number' then
		return LrDate.timeToUserFormat(time, '%Y-%m-%d')
	end
	return nil
end

function Bridge.sourceFolderName(photo)
	local path = photo:getRawMetadata('path')
	if path then
		return LrPathUtils.leafName(LrPathUtils.parent(path))
	end
	return nil
end

function Bridge.exportBatchLabel()
	return LrDate.timeToUserFormat(LrDate.currentTime(), '%Y-%m-%d %H.%M.%S')
end

--- Frame one JPEG that Lightroom has already rendered.
function Bridge.frameRendered(path, photo, settings, exportBatch)
	local organize = settings.organize or 'date'
	local batch
	if organize == 'folder' then
		organize = 'batch'
		batch = Bridge.sourceFolderName(photo) or '未知文件夹'
	elseif organize == 'batch' then
		batch = exportBatch
	end
	return Bridge.run({
		command = 'render',
		template = settings.template,
		watermark = settings.keepWatermark and 'keep' or 'none',
		output = settings.output,
		organize = organize,
		batch = batch,
	}, { { path = path, date = Bridge.captureDate(photo) } })
end

--- Export settings for Lightroom's own render: JPEG, sRGB, with camera
--- details kept so Margin's camera-info watermark still works; GPS removed.
function Bridge.renderSettings(folder, maxEdge)
	local settings = {
		LR_format = 'JPEG',
		LR_jpeg_quality = 0.95,
		LR_export_colorSpace = 'sRGB',
		LR_export_destinationType = 'specificFolder',
		LR_export_destinationPathPrefix = folder,
		LR_export_useSubfolder = false,
		LR_collisionHandling = 'rename',
		LR_extensionCase = 'lowercase',
		LR_renamingTokensOn = false,
		LR_minimizeEmbeddedMetadata = false,
		LR_embeddedMetadataOption = 'all',
		LR_removeLocationMetadata = true,
		LR_outputSharpeningOn = false,
		LR_reimportExportedPhoto = false,
		LR_includeVideoFiles = false,
		LR_size_doConstrain = false,
	}
	if maxEdge then
		settings.LR_size_doConstrain = true
		settings.LR_size_doNotEnlarge = true
		settings.LR_size_resizeType = 'longEdge'
		settings.LR_size_maxHeight = maxEdge
		settings.LR_size_maxWidth = maxEdge
		settings.LR_size_units = 'pixels'
	end
	return settings
end

--- Render photos with Lightroom into a private temporary folder and call
--- `each(photo, ok, pathOrMessage)` for every rendition. Returns false when
--- the user cancelled through `progress`.
function Bridge.renderPhotos(photos, maxEdge, progress, each)
	local folder = LrPathUtils.child(Bridge.tempFolder(), 'render-' .. tostring(math.random(100000, 999999)))
	LrFileUtils.createAllDirectories(folder)
	local session = LrExportSession {
		photosToExport = photos,
		exportSettings = Bridge.renderSettings(folder, maxEdge),
	}
	local cancelled = false
	for _, rendition in session:renditions { progressScope = progress, stopIfCanceled = true } do
		local ok, pathOrMessage = rendition:waitForRender()
		if progress and progress:isCanceled() then
			cancelled = true
			break
		end
		each(rendition.photo, ok, pathOrMessage)
		if ok then
			LrFileUtils.delete(pathOrMessage)
		end
	end
	LrFileUtils.delete(folder)
	return not cancelled
end

--- Folder that keeps one export's renders while they are edited in the Margin window.
function Bridge.handOverFolder(batch)
	return LrPathUtils.child(LrPathUtils.child(Bridge.defaultOutput(), '来自 Lightroom'), batch)
end

--- Move a rendered JPEG into folder, keeping its name unless it is taken.
--- Returns the new path, or nil when the file could not be kept.
function Bridge.keepRender(path, folder)
	LrFileUtils.createAllDirectories(folder)
	local leaf = LrPathUtils.leafName(path)
	local stem = LrPathUtils.removeExtension(leaf)
	local extension = LrPathUtils.extension(leaf)
	local target = LrPathUtils.child(folder, leaf)
	local number = 1
	while LrFileUtils.exists(target) do
		number = number + 1
		target = LrPathUtils.child(folder, stem .. '-' .. number .. '.' .. extension)
	end
	if LrFileUtils.move(path, target) and LrFileUtils.exists(target) == 'file' then
		return target
	end
	if LrFileUtils.copy(path, target) and LrFileUtils.exists(target) == 'file' then
		LrFileUtils.delete(path)
		return target
	end
	return nil
end

--- The command that opens photos in the Margin window and returns at once.
function Bridge.openCommand(executable, paths)
	local files = {}
	for _, path in ipairs(paths) do
		files[#files + 1] = Bridge.quote(path)
	end
	files = table.concat(files, ' ')
	if WIN_ENV then
		-- A Margin that is already open receives the paths from the new process and brings its window forward.
		return '"start "" ' .. Bridge.quote(executable) .. ' ' .. files .. '"'
	end
	local bundle = string.match(executable, '^(.-%.app)/Contents/MacOS/[^/]+$')
	if bundle then
		-- macOS delivers the photos to Margin whether it is starting or already open.
		return 'open -a ' .. Bridge.quote(bundle) .. ' ' .. files
	end
	return Bridge.quote(executable) .. ' ' .. files .. ' >/dev/null 2>&1 &'
end

--- Open photos in the Margin window. Must be called from an asynchronous task.
function Bridge.openInMargin(paths)
	local executable = Bridge.executable()
	if not executable then
		return false, NOT_FOUND
	end
	-- Small groups keep each command line well under the Windows length limit.
	for first = 1, #paths, 20 do
		local group = {}
		for index = first, math.min(first + 19, #paths) do
			group[#group + 1] = paths[index]
		end
		local status = LrTasks.execute(Bridge.openCommand(executable, group))
		if status ~= 0 then
			return false, 'Margin 没有打开（退出码 ' .. tostring(status) .. '）。'
		end
	end
	return true
end

return Bridge

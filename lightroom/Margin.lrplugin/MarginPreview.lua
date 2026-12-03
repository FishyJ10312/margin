--[[
"Margin 加框…" menu item. Shows the selected photo with a Margin frame, lets
the user switch templates and watermark, then frames every selected photo
into the chosen output folder. Lightroom renders each photo (with its
Develop adjustments); Margin adds the frame. Nothing in the catalog changes.
]]

local LrApplication = import 'LrApplication'
local LrBinding = import 'LrBinding'
local LrDialogs = import 'LrDialogs'
local LrFileUtils = import 'LrFileUtils'
local LrFunctionContext = import 'LrFunctionContext'
local LrPathUtils = import 'LrPathUtils'
local LrProgressScope = import 'LrProgressScope'
local LrShell = import 'LrShell'
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'

local Bridge = require 'MarginBridge'

local bind = LrView.bind
local PREVIEW_EDGE = 900

--- Render the target photo once with Lightroom at preview size.
local function renderPreviewSource(photo)
	local source
	local problem
	Bridge.renderPhotos({ photo }, PREVIEW_EDGE, nil, function(_, ok, pathOrMessage)
		if ok then
			-- Keep a copy: renderPhotos removes its own temporary render.
			source = Bridge.uniquePath(Bridge.tempFolder(), 'preview-source', 'jpg')
			LrFileUtils.copy(pathOrMessage, source)
		else
			problem = pathOrMessage
		end
	end)
	return source, problem
end

local sequence = 0

local function refresh(props, source)
	sequence = sequence + 1
	local mine = sequence
	props.busy = true
	props.status = '正在生成预览…'
	local output = Bridge.uniquePath(Bridge.tempFolder(), 'preview', 'jpg')
	local result = Bridge.run({
		command = 'preview',
		template = props.template,
		watermark = props.keepWatermark and 'keep' or 'none',
		previewOutput = output,
	}, { { path = source } })
	if mine ~= sequence then
		-- A newer template choice is already being rendered.
		if result.preview then
			LrFileUtils.delete(result.preview.path)
		end
		return
	end
	if result.status == 'ok' and result.preview then
		local old = props.previewPath
		props.previewPath = result.preview.path
		props.status = string.format('预览尺寸 %d × %d。导出时按照片原尺寸加框。', result.preview.width or 0, result.preview.height or 0)
		if old and old ~= '' and old ~= result.preview.path then
			LrFileUtils.delete(old)
		end
	else
		props.status = result.message or '无法生成预览'
	end
	props.busy = false
end

local function frameSelection(context, photos, settings)
	local progress = LrProgressScope {
		title = 'Margin 加框：' .. #photos .. ' 张照片',
		functionContext = context,
	}
	local batch = Bridge.exportBatchLabel()
	local done, failed, lastOutput = 0, {}, nil
	Bridge.renderPhotos(photos, nil, progress, function(photo, ok, pathOrMessage)
		if ok then
			local result = Bridge.frameRendered(pathOrMessage, photo, settings, batch)
			if result.status == 'ok' and result.outputs[1] then
				done = done + 1
				lastOutput = result.outputs[1].path
			else
				local reason = result.message or (result.failed[1] and result.failed[1].reason) or '未知错误'
				failed[#failed + 1] = photo:getFormattedMetadata('fileName') .. '：' .. reason
			end
		else
			failed[#failed + 1] = photo:getFormattedMetadata('fileName') .. '：' .. tostring(pathOrMessage)
		end
		progress:setPortionComplete(done + #failed, #photos)
	end)
	progress:done()
	if lastOutput and settings.reveal then
		LrShell.revealInShell(lastOutput)
	end
	if #failed > 0 then
		LrDialogs.message('Margin 加框', string.format('已完成 %d 张，%d 张未完成：\n%s', done, #failed, table.concat(failed, '\n')), 'warning')
	end
end

LrFunctionContext.postAsyncTaskWithContext('MarginPreview', function(context)
	LrDialogs.attachErrorDialogToFunctionContext(context)
	local catalog = LrApplication.activeCatalog()
	local target = catalog:getTargetPhoto()
	local photos = catalog:getTargetPhotos()
	if not target then
		LrDialogs.message('Margin 加框', '请先选择一张照片。', 'info')
		return
	end
	if not Bridge.executable() then
		LrDialogs.message('Margin 加框', '找不到 Margin。请先安装 Margin，或在“文件 > 增效工具管理器 > Margin 加框”中选择 Margin 的位置。', 'critical')
		return
	end

	local settings = Bridge.savedSettings()
	local props = LrBinding.makePropertyTable(context)
	props.template = settings.template
	props.keepWatermark = settings.keepWatermark
	props.organize = settings.organize
	props.output = settings.output
	props.reveal = settings.reveal
	props.status = '正在读取模板…'
	props.previewPath = ''
	props.busy = true

	local items, problem = Bridge.templateItems()
	props.templateItems = items
	local known = false
	for _, item in ipairs(items) do
		if item.value == props.template then
			known = true
		end
	end
	if not known then
		props.template = 'current'
	end

	local source, renderProblem = renderPreviewSource(target)
	if source then
		refresh(props, source)
	else
		props.status = '无法渲染这张照片：' .. tostring(renderProblem)
		props.busy = false
	end
	if problem then
		props.status = problem
	end

	local function regenerate()
		if source then
			LrTasks.startAsyncTask(function()
				refresh(props, source)
			end)
		end
	end
	props:addObserver('template', regenerate)
	props:addObserver('keepWatermark', regenerate)

	local f = LrView.osFactory()
	local previewView
	if props.previewPath ~= '' then
		previewView = f:picture { value = bind 'previewPath', frame_width = 0 }
	else
		previewView = f:static_text { title = '（没有可显示的预览）' }
	end
	local contents = f:column {
		bind_to_object = props,
		spacing = f:control_spacing(),
		f:row {
			f:static_text { title = '边框模板：', width = LrView.share 'label' },
			f:popup_menu { items = bind 'templateItems', value = bind 'template', width_in_chars = 30 },
			f:checkbox { title = '保留 Margin 中的水印', value = bind 'keepWatermark' },
		},
		previewView,
		f:static_text { title = bind 'status', fill_horizontal = 1 },
		f:separator { fill_horizontal = 1 },
		f:row {
			f:static_text { title = '保存到：', width = LrView.share 'label' },
			f:edit_field { value = bind 'output', width_in_chars = 34, immediate = true },
			f:push_button {
				title = '选择…',
				action = function()
					local chosen = LrDialogs.runOpenPanel {
						title = '选择加框照片的保存文件夹',
						canChooseFiles = false,
						canChooseDirectories = true,
						canCreateDirectories = true,
						allowsMultipleSelection = false,
					}
					if chosen and chosen[1] then
						props.output = chosen[1]
					end
				end,
			},
		},
		f:row {
			f:static_text { title = '分类方式：', width = LrView.share 'label' },
			f:popup_menu { items = Bridge.ORGANIZE_ITEMS, value = bind 'organize' },
			f:checkbox { title = '完成后在文件夹中显示', value = bind 'reveal' },
		},
		f:static_text {
			title = '加框后的 JPEG 只保存到上面的文件夹，RAW 原片和图库不会被修改。',
			fill_horizontal = 1,
		},
	}

	local action = LrDialogs.presentModalDialog {
		title = 'Margin 加框',
		contents = contents,
		actionVerb = #photos > 1 and ('为 ' .. #photos .. ' 张照片加框') or '为这张照片加框',
		otherVerb = '只保存设置',
		cancelVerb = '关闭',
	}

	local chosen = {
		template = props.template,
		keepWatermark = props.keepWatermark,
		organize = props.organize,
		output = props.output,
		reveal = props.reveal,
	}
	if props.previewPath ~= '' then
		LrFileUtils.delete(props.previewPath)
	end
	if source then
		LrFileUtils.delete(source)
	end
	if action == 'cancel' then
		return
	end
	if not chosen.output or chosen.output == '' or not LrPathUtils.isAbsolute(chosen.output) then
		LrDialogs.message('Margin 加框', '请选择加框照片的保存文件夹。', 'critical')
		return
	end
	Bridge.saveSettings(chosen)
	if action == 'ok' then
		frameSelection(context, photos, chosen)
	end
end)

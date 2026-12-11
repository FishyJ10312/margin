--[[
"Margin 加框" export destination. Lightroom renders JPEGs with the current
Develop adjustments, then, depending on the chosen mode:

- edit (default): the renders are kept in "Margin 加框/来自 Lightroom/<export>"
  and opened in the Margin window, where frames and watermarks are edited and
  exported as usual.
- direct: each render is framed by Margin in the background and saved below
  the chosen output folder, sorted by capture date, source folder or export
  batch.

RAW originals and the catalog are never changed.
]]

local LrDialogs = import 'LrDialogs'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrShell = import 'LrShell'
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'

local Bridge = require 'MarginBridge'

local bind = LrView.bind
local provider = {}

provider.hideSections = { 'exportLocation', 'fileNaming', 'video' }
provider.canExportToTemporaryLocation = true
provider.allowFileFormats = { 'JPEG' }
provider.allowColorSpaces = { 'sRGB' }
provider.canExportVideo = false
provider.hidePrintResolution = true

local saved = Bridge.savedSettings()
provider.exportPresetFields = {
	{ key = 'margin_template', default = saved.template },
	{ key = 'margin_keepWatermark', default = saved.keepWatermark },
	{ key = 'margin_organize', default = saved.organize },
	{ key = 'margin_output', default = saved.output },
	{ key = 'margin_reveal', default = saved.reveal },
	{ key = 'margin_mode', default = saved.mode },
}

local function settingsFrom(propertyTable)
	return {
		template = propertyTable.margin_template or 'current',
		keepWatermark = propertyTable.margin_keepWatermark ~= false,
		organize = propertyTable.margin_organize or 'date',
		output = propertyTable.margin_output,
		reveal = propertyTable.margin_reveal ~= false,
		mode = propertyTable.margin_mode == 'direct' and 'direct' or 'edit',
	}
end

function provider.startDialog(propertyTable)
	propertyTable.margin_templateItems = { Bridge.CURRENT_ITEM }
	propertyTable.margin_status = '正在读取 Margin 模板…'
	LrTasks.startAsyncTask(function()
		local items, problem = Bridge.templateItems()
		propertyTable.margin_templateItems = items
		propertyTable.margin_status = problem or '加框后的 JPEG 只会保存到下面的文件夹；RAW 原片和图库不会被修改。'
	end)
end

function provider.sectionsForTopOfDialog(f, propertyTable)
	-- Explicit bindings: Lightroom's export dialog does not refresh LrBinding.keyEquals visibility.
	local function whenMode(mode)
		return bind {
			key = 'margin_mode',
			object = propertyTable,
			transform = function(value)
				return (value == 'direct' and 'direct' or 'edit') == mode
			end,
		}
	end
	local direct = whenMode('direct')
	local edit = whenMode('edit')
	return {
		{
			title = 'Margin 加框',
			synopsis = bind {
				key = 'margin_mode',
				object = propertyTable,
				transform = function(value)
					return value == 'direct' and '直接加框导出' or '在 Margin 中编辑'
				end,
			},
			f:row {
				f:static_text { title = '导出方式：', width = LrView.share 'margin_label' },
				f:popup_menu { items = Bridge.MODE_ITEMS, value = bind 'margin_mode' },
			},
			f:column {
				place = 'overlapping',
				fill_horizontal = 1,
				f:view {
					visible = edit,
					fill_horizontal = 1,
					f:static_text {
						title = '点“导出”后，Lightroom 按当前修图渲染照片，并在 Margin 里打开。在 Margin 里边看边调边框、水印，再用 Margin 的导出按钮保存。渲染好的照片放在“图片/Margin 加框/来自 Lightroom”。',
						fill_horizontal = 1,
						height_in_lines = 3,
						width_in_chars = 60,
					},
				},
				f:view {
					visible = direct,
					spacing = f:control_spacing(),
					f:row {
						f:static_text { title = '边框模板：', width = LrView.share 'margin_label' },
						f:popup_menu {
							items = bind 'margin_templateItems',
							value = bind 'margin_template',
							width_in_chars = 30,
						},
						f:checkbox { title = '保留 Margin 中的水印', value = bind 'margin_keepWatermark' },
					},
					f:row {
						f:static_text { title = '保存到：', width = LrView.share 'margin_label' },
						f:edit_field { value = bind 'margin_output', width_in_chars = 34, immediate = true },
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
									propertyTable.margin_output = chosen[1]
								end
							end,
						},
					},
					f:row {
						f:static_text { title = '分类方式：', width = LrView.share 'margin_label' },
						f:popup_menu { items = Bridge.ORGANIZE_ITEMS, value = bind 'margin_organize' },
						f:checkbox { title = '完成后在文件夹中显示', value = bind 'margin_reveal' },
					},
					f:row {
						f:static_text { title = bind 'margin_status', fill_horizontal = 1, height_in_lines = 2 },
					},
				},
			},
		},
	}
end

function provider.updateExportSettings(exportSettings)
	-- Lightroom renders into its own temporary folder for this destination.
	exportSettings.LR_export_destinationType = 'tempFolder'
	exportSettings.LR_embeddedMetadataOption = 'all'
	exportSettings.LR_minimizeEmbeddedMetadata = false
end

local function frameDirectly(exportContext, settings)
	local session = exportContext.exportSession
	if not settings.output or settings.output == '' or not LrPathUtils.isAbsolute(settings.output) then
		LrDialogs.message('Margin 加框', '请先在导出对话框中选择加框照片的保存文件夹。', 'critical')
		return
	end
	Bridge.saveSettings(settings)

	local count = session:countRenditions()
	local progress = exportContext:configureProgress {
		title = count > 1 and ('Margin 加框：' .. count .. ' 张照片') or 'Margin 加框：1 张照片',
	}
	local batch = Bridge.exportBatchLabel()
	local lastOutput

	for index, rendition in exportContext:renditions { stopIfCanceled = true } do
		local ok, pathOrMessage = rendition:waitForRender()
		if progress:isCanceled() then
			break
		end
		if ok then
			local result = Bridge.frameRendered(pathOrMessage, rendition.photo, settings, batch)
			if result.status ~= 'ok' then
				rendition:uploadFailed(result.message)
			elseif result.failed[1] then
				rendition:uploadFailed(result.failed[1].reason)
			elseif result.outputs[1] then
				lastOutput = result.outputs[1].path
			end
			-- Lightroom's unframed render lives in its temporary folder; only the framed copy is kept.
			LrFileUtils.delete(pathOrMessage)
		else
			rendition:uploadFailed(pathOrMessage)
		end
		progress:setPortionComplete(index, count)
	end
	progress:done()

	if lastOutput and settings.reveal then
		LrShell.revealInShell(lastOutput)
	end
end

--- Keep Lightroom's renders and open them in the Margin window for editing.
local function editInMargin(exportContext, settings)
	local session = exportContext.exportSession
	if not Bridge.executable() then
		LrDialogs.message('Margin 加框', '找不到 Margin。请在“文件 > 增效工具管理器 > Margin 加框”中选择 Margin 的位置。', 'critical')
		return
	end
	Bridge.saveSettings(settings)
	local count = session:countRenditions()
	local progress = exportContext:configureProgress {
		title = 'Margin：准备 ' .. count .. ' 张照片',
	}
	local folder = Bridge.handOverFolder(Bridge.exportBatchLabel())
	local kept = {}
	for index, rendition in exportContext:renditions { stopIfCanceled = true } do
		local ok, pathOrMessage = rendition:waitForRender()
		if progress:isCanceled() then
			break
		end
		if ok then
			local path = Bridge.keepRender(pathOrMessage, folder)
			if path then
				kept[#kept + 1] = path
			else
				rendition:uploadFailed('无法保存到 ' .. folder)
			end
		else
			rendition:uploadFailed(pathOrMessage)
		end
		progress:setPortionComplete(index, count)
	end
	progress:done()
	if kept[1] then
		local opened, problem = Bridge.openInMargin(kept)
		if not opened then
			LrDialogs.message('Margin 加框', problem .. '\n渲染好的照片在：' .. folder, 'critical')
		end
	end
end

function provider.processRenderedPhotos(functionContext, exportContext)
	local settings = settingsFrom(exportContext.propertyTable)
	if settings.mode == 'direct' then
		frameDirectly(exportContext, settings)
	else
		editInMargin(exportContext, settings)
	end
end

return provider

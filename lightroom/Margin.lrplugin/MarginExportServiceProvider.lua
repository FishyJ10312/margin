--[[
"Margin 加框" export destination. Lightroom renders JPEGs into a temporary
folder; each one is framed by Margin and saved below the chosen output folder,
sorted by capture date, source folder or export batch. RAW originals, the
catalog and Lightroom's temporary renders are never mixed with the results.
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
}

local function settingsFrom(propertyTable)
	return {
		template = propertyTable.margin_template or 'current',
		keepWatermark = propertyTable.margin_keepWatermark ~= false,
		organize = propertyTable.margin_organize or 'date',
		output = propertyTable.margin_output,
		reveal = propertyTable.margin_reveal ~= false,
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
	return {
		{
			title = 'Margin 加框',
			synopsis = bind { key = 'margin_output', object = propertyTable },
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
	}
end

function provider.updateExportSettings(exportSettings)
	-- Lightroom renders into its own temporary folder for this destination.
	exportSettings.LR_export_destinationType = 'tempFolder'
	exportSettings.LR_embeddedMetadataOption = 'all'
	exportSettings.LR_minimizeEmbeddedMetadata = false
end

function provider.processRenderedPhotos(functionContext, exportContext)
	local session = exportContext.exportSession
	local settings = settingsFrom(exportContext.propertyTable)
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

return provider

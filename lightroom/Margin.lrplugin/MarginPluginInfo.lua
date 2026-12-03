--[[
Plug-in Manager section: shows which Margin installation is used and lets the
user pick another one (for example a copy outside /Applications, or Windows).
]]

local LrDialogs = import 'LrDialogs'
local LrView = import 'LrView'

local Bridge = require 'MarginBridge'

local bind = LrView.bind

local function describe(propertyTable)
	local found = Bridge.executable()
	propertyTable.margin_found = found and ('正在使用：' .. found) or '还没有找到 Margin。请安装 Margin，或点“选择 Margin…”指定位置。'
end

return {
	startDialog = function(propertyTable)
		propertyTable.margin_executable = Bridge.prefs().executable or ''
		describe(propertyTable)
		propertyTable:addObserver('margin_executable', function()
			Bridge.prefs().executable = propertyTable.margin_executable
			describe(propertyTable)
		end)
	end,

	sectionsForTopOfDialog = function(f, propertyTable)
		return {
			{
				title = 'Margin 加框',
				f:row {
					f:static_text { title = bind 'margin_found', fill_horizontal = 1, height_in_lines = 2 },
				},
				f:row {
					f:push_button {
						title = '选择 Margin…',
						action = function()
							local chosen = LrDialogs.runOpenPanel {
								title = WIN_ENV and '选择 Margin 程序（liubai.exe 或 Margin.exe）' or '选择 Margin.app',
								canChooseFiles = true,
								canChooseDirectories = not WIN_ENV,
								allowsMultipleSelection = false,
							}
							if chosen and chosen[1] then
								propertyTable.margin_executable = chosen[1]
							end
						end,
					},
					f:push_button {
						title = '恢复自动查找',
						action = function()
							propertyTable.margin_executable = ''
						end,
					},
				},
				f:row {
					f:static_text {
						title = '用法：在“导出”对话框顶部选择“Margin 加框”，或在“图库 > 增效工具附加功能”中打开“Margin 加框…”预览并加框。',
						fill_horizontal = 1,
						height_in_lines = 2,
					},
				},
			},
		}
	end,
}

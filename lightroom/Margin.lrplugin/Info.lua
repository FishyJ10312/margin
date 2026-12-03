--[[
Margin for Lightroom Classic.

Adds a "Margin 加框" export destination and a "Margin 加框…" menu item that
previews the frame on the selected photo and frames the selection. Framing is
done by the installed Margin app (run headless with --lightroom); RAW originals
and the Lightroom catalog are never changed.
]]

return {
	LrSdkVersion = 10.0,
	LrSdkMinimumVersion = 6.0,
	LrToolkitIdentifier = 'com.fishyj.margin.lightroom',
	LrPluginName = 'Margin 加框',
	LrPluginInfoUrl = 'https://github.com/FishyJ10312/margin',
	LrPluginInfoProvider = 'MarginPluginInfo.lua',

	LrExportServiceProvider = {
		title = 'Margin 加框',
		file = 'MarginExportServiceProvider.lua',
	},

	LrLibraryMenuItems = {
		{
			title = 'Margin 加框…',
			file = 'MarginPreview.lua',
			enabledWhen = 'photosSelected',
		},
	},

	LrExportMenuItems = {
		{
			title = 'Margin 加框…',
			file = 'MarginPreview.lua',
			enabledWhen = 'photosSelected',
		},
	},

	VERSION = { major = 0, minor = 1, revision = 0, display = '0.1.0' },
}

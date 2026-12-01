local mod = get_mod("Disco Cartel")

local TrackOptions = mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/TrackOptions")

mod.track_options = TrackOptions

local tracks = TrackOptions.list_tracks()

TrackOptions.tracks = tracks
TrackOptions.migrate(tracks)

local widgets = {
	{
		setting_id = "dc_audio_enabled",
		type = "checkbox",
		default_value = true,
	},
	{
		setting_id = "dc_master_volume",
		type = "numeric",
		default_value = 100,
		range = { 0, 200 },
		decimals_number = 0,
	},
	{
		setting_id = "dc_source_self",
		type = "checkbox",
		default_value = true,
	},
	{
		setting_id = "dc_source_others",
		type = "checkbox",
		default_value = true,
	},
	{
		setting_id = "dc_source_supply",
		type = "checkbox",
		default_value = true,
	},
	{
		setting_id = "dc_rainbow",
		type = "checkbox",
		default_value = false,
	},
	{
		setting_id = "dc_share_hear_others",
		type = "checkbox",
		default_value = true,
	},
	{
		setting_id = "dc_share_max_download_mb",
		type = "numeric",
		default_value = TrackOptions.DEFAULT_DOWNLOAD_MB,
		range = { TrackOptions.MIN_DOWNLOAD_MB, TrackOptions.MAX_DOWNLOAD_MB },
		decimals_number = 0,
	},
	{
		setting_id = "dc_share_announce",
		type = "checkbox",
		default_value = true,
	},
	{
		setting_id = "dc_debug",
		type = "checkbox",
		default_value = false,
	},
}

if #tracks > 0 then
	widgets[#widgets + 1] = TrackOptions.build_widgets(tracks)
	widgets[#widgets + 1] = {
		setting_id = "dc_preview_track",
		type = "button",
		title = "dc_preview_track",
		button_text = "dc_preview_track_button",
		button_trigger = "pressed",
		function_name = "preview_selected_track",
	}
end

return {
	name = mod:localize("mod_name"),
	description = mod:localize("mod_description"),
	is_togglable = true,
	options = {
		widgets = widgets,
	},
}

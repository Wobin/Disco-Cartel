local mod = get_mod("Disco Cartel")

local BPM = mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/bpm")

local M = {}

local EXTENSIONS = { "mp3", "ogg", "oga", "opus", "wav", "flac", "m4a", "aac", "wma", "mp4", "m4v", "webm", "mkv", "flv", "mov" }
local MOD_DIR = "mods/Disco Cartel/"
local AUDIO_DIR = MOD_DIR .. "audio/"

local DEFAULTS = { volume = 100, bpm = 100, intensity = 8, sweep = 12 }

M.EXTENSIONS = EXTENSIONS
M.MOD_DIR = MOD_DIR
M.AUDIO_DIR = AUDIO_DIR
M.DEFAULTS = DEFAULTS
M.bpm = BPM
M.MIN_DOWNLOAD_MB = 1
M.MAX_DOWNLOAD_MB = 8
M.DEFAULT_DOWNLOAD_MB = 8

M.basename = function(path)
	return string.match(path, "[^/\\]+$") or path
end

local function checksum(text)
	local h = 5381

	for i = 1, #text do
		h = (h * 33 + string.byte(text, i)) % 4294967296
	end

	return h % 100000
end

local function safe_id(name)
	local s = string.lower(name)
	s = string.gsub(s, "%.%w+$", "")
	s = string.gsub(s, "[^%w]+", "_")
	s = string.gsub(s, "^_+", "")
	s = string.gsub(s, "_+$", "")
	s = string.sub(s, 1, 40)

	if s == "" then
		s = "track"
	end

	return s
end

M.id_for = function(name)
	return "dc_song_" .. safe_id(name) .. "_" .. tostring(checksum(name))
end

local function by_name(a, b)
	return a.name < b.name
end

M.scan = function(sa)
	local found, seen = {}, {}

	if not sa or type(sa.glob) ~= "function" then
		return found
	end

	for _, ext in ipairs(EXTENSIONS) do
		local ok, result = pcall(sa.glob, AUDIO_DIR .. "*." .. ext)

		if ok and result then
			local ok_list, list = pcall(result.list, result)

			if ok_list and type(list) == "table" then
				for i = 1, #list do
					local path = tostring(list[i])
					local name = M.basename(path)

					if not seen[name] then
						seen[name] = true
						found[#found + 1] = { name = name, path = path }
					end
				end
			end
		end
	end

	table.sort(found, by_name)

	return found
end

M.list_tracks = function()
	local tracks = M.scan(get_mod("SimpleAudio"))

	for _, track in ipairs(tracks) do
		track.id = M.id_for(track.name)
		track.path = nil
	end

	return tracks
end

M.migrate = function(tracks)
	local old = mod:get("dc_song_settings")

	if type(old) ~= "table" then
		return
	end

	for _, track in ipairs(tracks) do
		local s = old[track.name]

		if type(s) == "table" then
			local id = track.id

			if mod:get(id .. "_volume") == nil and tonumber(s.volume) then
				mod:set(id .. "_volume", tonumber(s.volume))
			end

			if mod:get(id .. "_intensity") == nil and tonumber(s.intensity) then
				mod:set(id .. "_intensity", tonumber(s.intensity))
			end

			if mod:get(id .. "_sweep") == nil and tonumber(s.sweep) then
				mod:set(id .. "_sweep", tonumber(s.sweep))
			end

			if mod:get(id .. "_bpm_auto") == nil then
				if tonumber(s.bpm) then
					mod:set(id .. "_bpm_auto", false)
					mod:set(id .. "_bpm", tonumber(s.bpm))
				else
					mod:set(id .. "_bpm_auto", true)
				end
			end
		end
	end
end

M.sync = function()
	local out = {}

	for _, track in ipairs(M.tracks or {}) do
		local id = track.id
		local entry = {
			volume = mod:get(id .. "_volume") or DEFAULTS.volume,
			intensity = mod:get(id .. "_intensity") or DEFAULTS.intensity,
			sweep = mod:get(id .. "_sweep") or DEFAULTS.sweep,
		}

		if mod:get(id .. "_bpm_auto") == false then
			entry.bpm = mod:get(id .. "_bpm") or DEFAULTS.bpm
		end

		out[track.name] = entry
	end

	mod:set("dc_song_settings", out, false)

	return out
end

M.build_widgets = function(tracks)
	local blocks, options = {}, { localize = false }

	options[1] = { text = mod:localize("dc_select_song"), value = "none", show_widgets = {} }

	for i = 1, #tracks do
		local track = tracks[i]
		local id = track.id

		blocks[i] = {
			setting_id = id,
			type = "group",
			title = track.name,
			localize = false,
			sub_widgets = {
				{
					setting_id = id .. "_volume",
					type = "numeric",
					title = "dc_song_volume",
					localize = true,
					default_value = DEFAULTS.volume,
					range = { 0, 200 },
					decimals_number = 0,
				},
				{
					setting_id = id .. "_bpm_auto",
					type = "checkbox",
					title = "dc_song_bpm_auto",
					tooltip = "dc_song_bpm_auto_desc",
					localize = true,
					default_value = true,
				},
				{
					setting_id = id .. "_bpm",
					type = "numeric",
					title = "dc_song_bpm",
					localize = true,
					default_value = DEFAULTS.bpm,
					range = { BPM.MIN_BPM, BPM.MAX_BPM },
					decimals_number = 0,
				},
				{
					setting_id = id .. "_intensity",
					type = "numeric",
					title = "dc_song_intensity",
					localize = true,
					default_value = DEFAULTS.intensity,
					range = { 1, 200 },
					decimals_number = 0,
				},
				{
					setting_id = id .. "_sweep",
					type = "numeric",
					title = "dc_song_sweep",
					localize = true,
					default_value = DEFAULTS.sweep,
					range = { 0, 60 },
					decimals_number = 0,
				},
			},
		}

		options[i + 1] = { text = track.name, value = id, show_widgets = { i } }
	end

	local stored = mod:get("dc_track_selector")

	if stored ~= nil then
		local known = false

		for i = 1, #options do
			if options[i].value == stored then
				known = true
				break
			end
		end

		if not known then
			mod:set("dc_track_selector", "none")
		end
	end

	return {
		setting_id = "dc_track_selector",
		type = "dropdown",
		title = "dc_song_settings",
		default_value = "none",
		options = options,
		sub_widgets = blocks,
	}
end

M.selected_track = function()
	local id = mod:get("dc_track_selector")

	if not id or id == "none" then
		return nil
	end

	for _, track in ipairs(M.tracks or {}) do
		if track.id == id then
			return track
		end
	end

	return nil
end

return M

local mod = get_mod("Disco Cartel")

local TrackOptions = mod.track_options or mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/TrackOptions")

local ipairs = ipairs
local pcall = pcall
local type = type
local tostring = tostring

local scan = TrackOptions.scan

local function log(fmt, ...)
	if mod:get("dc_debug") then
		mod:info(fmt, ...)
	end
end

local function report_once(kind, fmt, ...)
	if mod.report_once then
		mod.report_once(kind, fmt, ...)
	end
end

local DiscoCartelJukebox = class("DiscoCartelJukebox")

DiscoCartelJukebox.init = function(self, simple_audio, resume_name)
	self.simple_audio = simple_audio
	self.tracks = {}
	self.path_lookup = {}
	self.next_index = 1
	self.durations = {}

	self:rebuild_playlist()
	self:seek(resume_name)
end

DiscoCartelJukebox.seek = function(self, name)
	if not name then
		return
	end

	for i, track in ipairs(self.tracks) do
		if track.file_path == name then
			self.next_index = i

			return
		end
	end
end

DiscoCartelJukebox.rebuild_playlist = function(self)
	local sa = self.simple_audio
	local current = self.tracks[self.next_index]

	self.tracks = {}
	self.path_lookup = {}

	for _, found in ipairs(scan(sa)) do
		self.tracks[#self.tracks + 1] = { file_path = found.name, _path = found.path }
		self.path_lookup[found.name] = found.path
	end

	if sa and #self.tracks == 0 then
		report_once("no_tracks", "Disco Cartel: no audio files were found in %s; discos play without music", TrackOptions.AUDIO_DIR)
	end

	self:seek(current and current.file_path)

	log("jukebox loaded %d track(s) total", #self.tracks)
end

DiscoCartelJukebox.has_tracks = function(self)
	return #self.tracks > 0
end

DiscoCartelJukebox.warm = function(self)
	local sa = self.simple_audio

	if not sa then
		return
	end

	for _, track in ipairs(self.tracks) do
		local ok, id = pcall(sa.play_file, track._path, { audio_type = "sfx", volume = 0, loop = false })

		if ok and id then
			pcall(sa.stop_file, id)
		end
	end

	log("jukebox: warmed %d track(s)", #self.tracks)
end

DiscoCartelJukebox.choose = function(self, seed)
	if #self.tracks == 0 then
		return nil
	end

	return self.tracks[(seed % #self.tracks) + 1].file_path
end

DiscoCartelJukebox.peek_next = function(self)
	local count = #self.tracks

	if count == 0 then
		return nil
	end

	if self.next_index > count then
		self.next_index = 1
	end

	return self.tracks[self.next_index]
end

DiscoCartelJukebox.advance = function(self)
	local count = #self.tracks

	if count > 0 then
		self.next_index = (self.next_index % count) + 1
	end
end

DiscoCartelJukebox.path_for = function(self, song_key)
	return (song_key and self.path_lookup[song_key]) or (self.tracks[1] and self.tracks[1]._path)
end

-- ─────────────────────────────────────────────────────────────────────

DiscoCartelJukebox.play = function(self, path, opts)
	local sa = self.simple_audio

	if not sa or not path then
		return nil
	end

	opts = opts or {}

	local settings = { audio_type = "sfx", volume = opts.volume or 100, loop = true }

	if opts.filters then
		settings.filters = opts.filters
	end

	if opts.start_at and opts.start_at > 0 then
		settings.pos = opts.start_at
	end

	local ok, id = pcall(sa.play_file, path, settings, opts.position, opts.decay, opts.min_distance, opts.max_distance)

	if ok and id then
		return id
	end

	report_once("play_file", "Disco Cartel: SimpleAudio could not play '%s': %s", tostring(path), tostring(id))

	return nil
end

DiscoCartelJukebox.set_position = function(self, id, source_pos, decay, min_distance, max_distance)
	local sa = self.simple_audio

	if sa and id then
		local ok, err = pcall(sa.set_position, id, source_pos, decay, min_distance, max_distance)

		if not ok then
			report_once("set_position", "Disco Cartel: SimpleAudio set_position failed: %s", tostring(err))
		end
	end
end

DiscoCartelJukebox.stop = function(self, id)
	local sa = self.simple_audio

	if sa and id then
		pcall(sa.stop_file, id)
	end
end

DiscoCartelJukebox.is_playing = function(self, id)
	local sa = self.simple_audio

	if not (sa and id and sa.is_file_playing) then
		return false
	end

	local ok, playing = pcall(sa.is_file_playing, id)

	return ok and playing or false
end

DiscoCartelJukebox.duration = function(self, path)
	local cached = self.durations[path]

	if cached == nil then
		local sa = self.simple_audio
		local ok, info = false, nil

		if sa and sa.file_info and path then
			ok, info = pcall(sa.file_info, path)
		end

		cached = ok and type(info) == "table" and type(info.duration) == "number" and info.duration > 0 and info.duration or nil
		self.durations[path] = cached
	end

	return cached
end

DiscoCartelJukebox.play_sample = function(self, song_key, volume)
	local sa = self.simple_audio
	local path = song_key and self.path_lookup[song_key]

	if not sa or not path then
		return nil
	end

	local ok, id = pcall(sa.play_file, path, { audio_type = "sfx", volume = volume or 100, loop = false })

	if ok then
		return id
	end
end

return DiscoCartelJukebox

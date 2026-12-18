local mod = get_mod("Disco Cartel")

local TrackOptions = mod.track_options or mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/TrackOptions")
local ShareExtra = mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/ShareExtra")

local DS_PATH = "Disco Cartel/scripts/mods/Disco Cartel/modules/disco_share/"
local DiscoShare = mod:io_dofile(DS_PATH .. "disco_share")(function(name)
	return mod:io_dofile(DS_PATH .. name)
end)

local pairs = pairs
local ipairs = ipairs
local tostring = tostring
local type = type
local os_time = os.time
local math_floor = math.floor

local CHANNEL = "DiscoCartel.share"
local MOD_DIR = TrackOptions.MOD_DIR
local MB = 1048576
local U32 = 4294967296
local CURRENT_WINDOW = 30

local Share = {}

Share.VERSION = DiscoShare.VERSION
Share.CURRENT_WINDOW = CURRENT_WINDOW

local live = nil
local cfg = nil
local create_failed = false
local max_fetch = TrackOptions.DEFAULT_DOWNLOAD_MB * MB
local debug_on = false
local hear_on = true
local playing_refs = {}
local last_published_name = nil
local rotation = mod:persistent_table("rotation")

local function hear_enabled()
	return hear_on
end

local function announce_enabled()
	return mod:get("dc_share_announce") ~= false
end

local function max_fetch_bytes()
	return max_fetch
end

local function on_event(kind, fields)
	mod:info("share %s: name=%s peer=%s size=%s reason=%s", tostring(kind), tostring(fields.name), tostring(fields.peer_name), tostring(fields.size), tostring(fields.reason))
end

local function astropath_api()
	local astropath = get_mod("Astropath")

	return astropath and astropath.api
end

local function share_tracks(jukebox)
	local list = {}

	for i, track in ipairs(jukebox and jukebox.tracks or {}) do
		list[i] = { path = track._path }
	end

	return list
end

local function bpm_of(track)
	local opts = mod.manager and mod.manager:resolve_song_settings(track.file_path, track._path)

	return opts and opts.bpm
end

local function crc_of(share, track)
	local library = share and share.library

	if not (library and library.local_crc and track) then
		return nil
	end

	return library:local_crc(track._path)
end

local function hash_pending(share, track)
	local library = share and share.library

	return library ~= nil and library.hashing ~= nil and library:hashing(track._path) == true
end

Share.server_ms = function()
	local backend = Managers.backend
	local ms = backend and backend.get_server_time and backend:get_server_time() or os_time() * 1000

	return math_floor(ms) % U32
end

Share.elapsed = function(started)
	local delta = (Share.server_ms() - started) % U32

	if delta >= U32 / 2 then
		return 0
	end

	return delta / 1000
end

Share.refresh_settings = function()
	local mb = mod:get("dc_share_max_download_mb") or TrackOptions.DEFAULT_DOWNLOAD_MB

	max_fetch = mb * MB
	debug_on = mod:get("dc_debug") == true
	hear_on = mod:get("dc_share_hear_others") ~= false

	if cfg then
		cfg.on_event = debug_on and on_event or nil
	end
end

Share.hear = hear_enabled

Share.live = function()
	return live ~= nil and live.available and live or nil
end

local function current_extra()
	local now = rotation.now

	if not (now and now.crc and Share.elapsed(now.started) < CURRENT_WINDOW) then
		return nil
	end

	return now
end

Share.announce_next = function()
	local share = Share.live()

	if not share then
		return
	end

	local jukebox = mod.jukebox
	local track = jukebox and jukebox:peek_next()

	if not track or not announce_enabled() then
		share:announce(nil)

		return
	end

	if crc_of(share, track) then
		last_published_name = track.file_path
	end

	share:announce({
		name = track.file_path,
		path = track._path,
		silent = false,
		extra = { bpm = bpm_of(track), current = current_extra() },
	})
end

local function track_named(name)
	local jukebox = mod.jukebox

	if not (name and jukebox) then
		return nil
	end

	for _, track in ipairs(jukebox.tracks) do
		if track.file_path == name then
			return track
		end
	end

	return nil
end

Share.trigger = function(kind)
	local jukebox = mod.jukebox
	local track = jukebox and jukebox:peek_next()

	if not track then
		return nil
	end

	local share = Share.live()
	local crc, size = crc_of(share, track)
	local advance = true
	local published = track_named(last_published_name)

	if share and announce_enabled() and not crc and hash_pending(share, track) and published and published.file_path ~= track.file_path then
		track = published
		crc, size = crc_of(share, track)
		advance = false
	end

	rotation.now = { kind = kind, name = track.file_path, crc = crc, size = size, bpm = bpm_of(track), started = Share.server_ms() }

	if crc then
		last_published_name = track.file_path
	end

	if advance then
		jukebox:advance()

		local next_track = jukebox:peek_next()

		rotation.next = next_track and next_track.file_path or nil
	end

	Share.announce_next()

	return track
end

Share.resume_name = function()
	return rotation.next
end

Share.now_playing = function(kind)
	local now = rotation.now

	if not (now and now.kind == kind and Share.elapsed(now.started) < CURRENT_WINDOW) then
		return nil
	end

	return track_named(now.name)
end

Share.now_offset = function(track)
	local now = rotation.now

	if not (now and track and now.name == track.file_path) then
		return 0
	end

	local elapsed = Share.elapsed(now.started)

	return elapsed < CURRENT_WINDOW and elapsed or 0
end

Share.refresh_tracks = function()
	local share = Share.live()

	if not share then
		return
	end

	share:set_tracks(share_tracks(mod.jukebox))
	Share.announce_next()
end

Share.shutdown = function()
	if live then
		live:shutdown()
	end

	live = nil
	cfg = nil
end

Share.create = function()
	Share.shutdown()

	cfg = {
		channel_id = CHANNEL,
		mod_dir = MOD_DIR,
		extensions = TrackOptions.EXTENSIONS,
		extra = ShareExtra,
		hear = hear_enabled,
		announce = announce_enabled,
		max_fetch_bytes = max_fetch_bytes,
		on_event = debug_on and on_event or nil,
		astropath_api_or_nil = astropath_api(),
	}

	live = DiscoShare.new(mod, cfg)

	if live.available then
		for sa_path in pairs(playing_refs) do
			live:mark_playing(sa_path, true)
		end

		Share.refresh_tracks()
	elseif cfg.astropath_api_or_nil then
		create_failed = true
	end
end

Share.revive = function()
	if Share.live() then
		Share.refresh_tracks()
	elseif astropath_api() and not create_failed then
		Share.create()
	end
end

Share.update = function(dt)
	local share = Share.live()

	if share then
		share:update(dt)
	end
end

Share.setting_changed = function(setting_id)
	Share.refresh_settings()

	if setting_id == nil or setting_id == "dc_share_announce" then
		Share.announce_next()

		return
	end

	local track = mod.jukebox and mod.jukebox:peek_next()
	local id = track and TrackOptions.id_for(track.file_path)

	if id and (setting_id == id .. "_bpm" or setting_id == id .. "_bpm_auto") then
		Share.announce_next()
	end
end

Share.remote = function(owner_unit)
	local share = Share.live()

	if not (share and owner_unit) then
		return nil
	end

	local account_id, is_local = DiscoShare.owner_account_of_unit(owner_unit)

	if not account_id or is_local then
		return nil
	end

	local announce = share:remote(account_id)

	if not announce or announce.silent then
		return nil
	end

	return announce
end

Share.playing_now = function(announce, kind)
	local extra = announce and announce.extra
	local current = type(extra) == "table" and extra.current

	if not current or current.kind ~= kind then
		return nil
	end

	local elapsed = Share.elapsed(current.started)

	if elapsed >= CURRENT_WINDOW then
		return nil
	end

	return current, elapsed
end

Share.status = function(crc, size)
	local share = Share.live()

	if not share then
		return "none"
	end

	return share:status(crc, size)
end

Share.on_ready = function(crc, size, fn)
	local share = Share.live()

	if share then
		share:on_ready(crc, size, fn)
	end
end

Share.hold = function(sa_path)
	local n = (playing_refs[sa_path] or 0) + 1

	playing_refs[sa_path] = n

	local share = Share.live()

	if n == 1 and share then
		share:mark_playing(sa_path, true)
	end
end

Share.release = function(sa_path)
	local n = (playing_refs[sa_path] or 1) - 1

	if n > 0 then
		playing_refs[sa_path] = n

		return
	end

	playing_refs[sa_path] = nil

	local share = Share.live()

	if share then
		share:mark_playing(sa_path, false)
	end
end

return Share

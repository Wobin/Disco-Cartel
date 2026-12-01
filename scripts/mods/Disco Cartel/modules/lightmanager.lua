local mod = get_mod("Disco Cartel")

local TrackOptions = mod.track_options or mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/TrackOptions")
local BPM = TrackOptions.bpm

local ScriptUnit = ScriptUnit
local Managers = Managers
local Unit = Unit
local Vector3 = Vector3
local pairs = pairs
local ipairs = ipairs
local next = next
local pcall = pcall
local require = require
local type = type
local tostring = tostring
local setmetatable = setmetatable
local string_match = string.match
local unit_alive = Unit.alive
local unit_world = Unit.world
local unit_world_position = Unit.world_position
local vector3_length = Vector3.length
local vector3_normalize = Vector3.normalize
local vector3_dot = Vector3.dot
local math_clamp = math.clamp
local math_abs = math.abs

local BRANCH_COLOUR = {
	combat = { 0.9, 0, 0 },
	concentration = { 0, 0.75, 0.75 },
	durability = { 0, 0.75, 0 },
	celerity = { 0.78, 0.88, 0.08 },
}

local BRANCH_ORDER = { "combat", "concentration", "durability", "celerity" }

local RAINBOW_COLOURS = {
	BRANCH_COLOUR.combat,
	BRANCH_COLOUR.concentration,
	BRANCH_COLOUR.durability,
	BRANCH_COLOUR.celerity,
}

local FALLBACK_COLOUR = { 1, 1, 1 }

local function rainbow_or(colours)
	if mod:get("dc_rainbow") then
		return RAINBOW_COLOURS
	end

	return colours
end

local TALENT_SETTINGS_PATH = "scripts/settings/talent/talent_settings_broker"
local BUFF_TEMPLATES_PATH = "scripts/settings/buff/buff_templates"
local DURATION_PASSIVE = "broker_passive_stimm_increased_duration"
local STIMM_BUFF = "syringe_broker_buff"
local HUSK_BUFF_CLASS = "PlayerHuskBuffExtension"
local POCKETABLE_ABILITY = "pocketable_ability"
local HUSK_STIMM_TOKEN = "husk_stimm"

local FALLBACK_STIMM_DURATION = 15
local FALLBACK_DURATION_BONUS = 5
local FALLBACK_SUPPLY_DURATION = 20
local LIFETIME_MARGIN = 3
local HUSK_LIFETIME_MARGIN = 10
local POLL_INTERVAL = 0.25
local AUDIO_STEP = 0.05
local LATE_START_MIN = 1
local MATCH_SLACK = 2

local AUDIO_MIN = 5
local AUDIO_MAX = 90
local AUDIO_DECAY = 0
local FACING_PENALTY = 55
local LOWPASS = "lowpass=f=500"
local ORBIT_SPEED = 2.5
local ORBIT_RADIUS = 0.4

local EYEBEAM_LIGHTS = 2
local FACEORBIT_LIGHTS = 4
local SUPPLY_LIGHTS = 4

local REMOTE_VOLUME_SCALE = 0.8

local SUPPLY_ORBIT_RADIUS = 1.2
local SUPPLY_ORBIT_HEIGHT = 0.8
local SUPPLY_TILT = 0.35
local SUPPLY_TILT_BIAS = -0.55

local SUPPLY_PROFILE = {
	volumetric = 5,
	spot_end = 40 / 180 * math.pi,
	falloff_end = 8,
}

local SONG_DEFAULTS = TrackOptions.DEFAULTS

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

local function source_enabled(key)
	local value = mod:get(key)

	return value == nil or value
end

local function in_first_person(unit)
	local fp = ScriptUnit.has_extension(unit, "first_person_system")

	return fp and fp:is_in_first_person_mode() or false
end

local function local_camera_pose()
	local player = Managers.player and Managers.player:local_player_safe(1)
	local cam = Managers.state and Managers.state.camera
	local vp = player and player.viewport_name

	if not (player and cam and vp and cam:has_viewport(vp) and cam:has_camera(vp)) then
		return nil
	end

	return cam:camera_position(vp)
end

local function viewer_position(cam_pos)
	local ff = Managers.free_flight
	local cameras = ff and ff._free_flight_cameras
	local global = cameras and cameras.global

	if global and global.active then
		local pos = ff:camera_position_rotation("global")

		if pos then
			return pos
		end
	end

	return cam_pos
end

-- ─────────────────────────────────────────────────────────────────────

local settings_loaded = false
local talent_settings
local buff_templates

local function game_settings()
	if not settings_loaded then
		settings_loaded = true

		local ok_talents, talents = pcall(require, TALENT_SETTINGS_PATH)

		if ok_talents and type(talents) == "table" then
			talent_settings = talents
		else
			report_once("talent_settings", "Disco Cartel: require '%s' failed: %s", TALENT_SETTINGS_PATH, tostring(talents))
		end

		local ok_buffs, buffs = pcall(require, BUFF_TEMPLATES_PATH)

		if ok_buffs and type(buffs) == "table" then
			buff_templates = buffs
		else
			report_once("buff_templates", "Disco Cartel: require '%s' failed: %s", BUFF_TEMPLATES_PATH, tostring(buffs))
		end
	end

	return talent_settings, buff_templates
end

local function stimm_duration(has_bonus)
	local talents, buffs = game_settings()
	local template = buffs and buffs[STIMM_BUFF]
	local base = template and template.duration or FALLBACK_STIMM_DURATION

	if not has_bonus then
		return base
	end

	local broker = talents and talents.broker
	local passive = broker and broker[DURATION_PASSIVE]

	return base + (passive and passive.duration_increase or FALLBACK_DURATION_BONUS)
end

local function supply_duration()
	local talents = game_settings()
	local broker = talents and talents.broker
	local ability = broker and broker.combat_ability
	local field = ability and ability.stimm_field

	return field and field.life_time or FALLBACK_SUPPLY_DURATION
end

local function stimm_token(unit)
	local ext = ScriptUnit.has_extension(unit, "buff_system")

	if not ext then
		return nil
	end

	if ext.__class_name == HUSK_BUFF_CLASS then
		local data = ScriptUnit.has_extension(unit, "unit_data_system")
		local ability = data and data:read_component(POCKETABLE_ABILITY)

		if ability and ability.resource_regen_paused then
			return HUSK_STIMM_TOKEN, nil
		end

		return nil
	end

	local buffs = ext:buffs()

	for i = 1, #buffs do
		local buff = buffs[i]

		if buff:template_name() == STIMM_BUFF and not buff:finished() then
			return buff, buff
		end
	end

	return nil
end

-- ─────────────────────────────────────────────────────────────────────

local DiscoCartelLightManager = class("DiscoCartelLightManager")

DiscoCartelLightManager.init = function(self, eyelights_class)
	self.EyeLights = eyelights_class
	self.discos = {}
	self.latched = setmetatable({}, { __mode = "k" })
	self.triggered = setmetatable({}, { __mode = "k" })
	self.pinned = setmetatable({}, { __mode = "k" })
	self.seen_at = setmetatable({}, { __mode = "k" })
	self.clock = 0
	self.play_counter = 0
	self.poll_timer = 0
	self.opts_dirty = false
end

DiscoCartelLightManager.mark_settings_changed = function(self)
	self.opts_dirty = true
end

DiscoCartelLightManager.lights_ready = function(self)
	return mod.package_ready ~= nil and mod.package_ready(self.EyeLights.LIGHT_PACKAGE)
end

DiscoCartelLightManager.resolve_song_settings = function(self, name, path, all, bpm)
	all = all or (name and mod:get("dc_song_settings"))

	local s = name and all and all[name]
	local auto_bpm = bpm or (path and BPM.resolve(path, name, SONG_DEFAULTS.bpm)) or SONG_DEFAULTS.bpm

	if not s then
		return { volume = SONG_DEFAULTS.volume, bpm = auto_bpm, intensity = SONG_DEFAULTS.intensity, sweep = SONG_DEFAULTS.sweep }
	end

	return {
		volume = s.volume or SONG_DEFAULTS.volume,
		bpm = bpm or s.bpm or auto_bpm,
		intensity = s.intensity or SONG_DEFAULTS.intensity,
		sweep = s.sweep or SONG_DEFAULTS.sweep,
	}
end

DiscoCartelLightManager.refresh_disco_opts = function(self)
	local all

	for _, disco in pairs(self.discos) do
		if disco.song_key then
			all = all or mod:get("dc_song_settings") or {}
			disco.opts = self:resolve_song_settings(disco.song_key, disco.song_path, all, disco.song_bpm)
		end
	end
end

DiscoCartelLightManager.prime_bpm = function(self, tracks)
	if not tracks then
		return
	end

	for _, track in ipairs(tracks) do
		BPM.resolve(track._path, track.file_path, SONG_DEFAULTS.bpm)
	end
end

DiscoCartelLightManager.resolve_mix = function(self, scum_unit)
	local talents = game_settings()
	local stimm_talents = talents and talents.broker_stimm
	local talent = ScriptUnit.has_extension(scum_unit, "talent_system")
	local present = {}

	if talent and stimm_talents then
		for talent_name in pairs(stimm_talents) do
			local tier = talent:buff_template_tier(talent_name)

			if tier and tier > 0 then
				local branch = string_match(talent_name, "^broker_stimm_([a-z]+)_")

				if branch and BRANCH_COLOUR[branch] then
					present[branch] = true
				end
			end
		end
	end

	local colours = {}

	for _, branch in ipairs(BRANCH_ORDER) do
		if present[branch] then
			colours[#colours + 1] = BRANCH_COLOUR[branch]
		end
	end

	if #colours == 0 then
		colours[1] = FALLBACK_COLOUR
	end

	local has_duration = false

	if talent then
		local tier = talent:buff_template_tier(DURATION_PASSIVE)
		has_duration = tier and tier >= 1 or false
	end

	return colours, has_duration
end

-- ─────────────────────────────────────────────────────────────────────

DiscoCartelLightManager.note_trigger = function(self, unit, token)
	if self.triggered[unit] == token then
		return
	end

	self.triggered[unit] = token
	self.seen_at[unit] = self.clock

	local local_player = Managers.player and Managers.player:local_player_safe(1)

	if local_player ~= nil and local_player.player_unit == unit then
		self.pinned[unit] = mod.share and mod.share.trigger("stimm") or nil
	end
end

DiscoCartelLightManager.prime = function(self, now_track)
	local players = Managers.player and Managers.player:players()
	local local_player = Managers.player and Managers.player:local_player_safe(1)
	local local_unit = local_player and local_player.player_unit

	for _, player in pairs(players or {}) do
		local unit = player.player_unit

		if unit and unit_alive(unit) then
			local token = stimm_token(unit)

			if token then
				self.triggered[unit] = token

				if unit == local_unit then
					self.pinned[unit] = now_track
				end
			end
		end
	end
end

DiscoCartelLightManager.start_stimm = function(self, unit, token, buff)
	if not self:lights_ready() then
		return false
	end

	self:start(unit, { token = token, buff = buff })

	if self.discos[unit] then
		self.latched[unit] = token
	end

	return true
end

DiscoCartelLightManager.try_start_stimm = function(self, unit)
	local token, buff = stimm_token(unit)

	if token then
		self:note_trigger(unit, token)
	end

	if self.discos[unit] then
		return true
	end

	if not token then
		return false
	end

	if token == self.latched[unit] then
		return true
	end

	return self:start_stimm(unit, token, buff)
end

DiscoCartelLightManager.poll_stimms = function(self)
	local latched = self.latched

	for unit, token in pairs(latched) do
		if not unit_alive(unit) or stimm_token(unit) ~= token then
			latched[unit] = nil
		end
	end

	local triggered = self.triggered

	for unit, token in pairs(triggered) do
		if not unit_alive(unit) or stimm_token(unit) ~= token then
			triggered[unit] = nil
		end
	end

	for unit, disco in pairs(self.discos) do
		if disco.token and unit_alive(unit) then
			local current = stimm_token(unit)

			if not current then
				self:stop(unit)
			elseif current ~= disco.token then
				disco.token = current
				latched[unit] = current

				if type(current) == "table" and current.duration then
					disco.timer = current:duration() + LIFETIME_MARGIN
				end
			end
		end
	end

	local players = Managers.player and Managers.player:players()

	if not players then
		return
	end

	local local_player = Managers.player:local_player_safe(1)
	local local_unit = local_player and local_player.player_unit

	for _, player in pairs(players) do
		local unit = player.player_unit

		if unit and unit_alive(unit) then
			local has_disco = self.discos[unit] ~= nil

			if not has_disco or unit == local_unit then
				local token, buff = stimm_token(unit)

				if token then
					self:note_trigger(unit, token)

					if not has_disco and token ~= latched[unit] then
						self:start_stimm(unit, token, buff)
					end
				end
			end
		end
	end
end

-- ─────────────────────────────────────────────────────────────────────

DiscoCartelLightManager.fallback_song = function(self)
	local jukebox = mod.jukebox

	if not (jukebox and jukebox:has_tracks()) then
		return nil
	end

	self.play_counter = self.play_counter + 1

	local name = jukebox:choose(self.play_counter)

	return { name = name, path = jukebox:path_for(name) }
end

DiscoCartelLightManager.pick_song = function(self, owner_unit, owner_is_local, pinned, delay, kind)
	local jukebox = mod.jukebox
	local share = mod.share

	if mod:get("dc_audio_enabled") == false or not jukebox then
		return nil
	end

	if owner_is_local then
		local track = pinned or jukebox:peek_next()

		if not track then
			return nil
		end

		return { name = track.file_path, path = track._path, start_at = pinned and share and share.now_offset(track) or 0 }
	end

	local announce = share and share.remote(owner_unit)

	if announce then
		local name, crc, size = announce.name, announce.crc, announce.size
		local bpm = announce.extra and announce.extra.bpm
		local current, elapsed = share.playing_now(announce, kind)
		local start_at = delay or 0
		local just_joined = mod.just_joined ~= nil and mod.just_joined()

		if current and (just_joined or math_abs(elapsed - start_at) <= MATCH_SLACK) then
			name, crc, size, bpm, start_at = current.name, current.crc, current.size, current.bpm, elapsed
		end

		local status, sa_path = share.status(crc, size)

		if status == "ready" then
			return { name = name, path = sa_path, bpm = bpm, shared = true, start_at = start_at }
		elseif status == "fetching" then
			return { name = name, bpm = bpm, crc = crc, size = size, shared = true, start_at = start_at }
		end

		log("share: %s not available, playing an own track", tostring(name or "the current track"))
	end

	return self:fallback_song()
end

DiscoCartelLightManager.start_audio = function(self, disco, song, start_at)
	if not (song and song.path and mod.jukebox) then
		return
	end

	local host_unit = disco.host_unit
	local path = song.path
	local master = (mod:get("dc_master_volume") or 100) / 100

	if start_at and start_at > 0 then
		local length = mod.jukebox:duration(path)

		if length then
			start_at = start_at % length
		end
	end

	local volume = disco.opts.volume * master

	if song.shared and mod.share then
		mod.share.hold(path)
		disco.held = path
	end

	if disco.is_supply then
		volume = volume * REMOTE_VOLUME_SCALE

		disco.audio = {
			clean = mod.jukebox:play(path, {
				volume = volume,
				position = host_unit,
				decay = AUDIO_DECAY,
				min_distance = AUDIO_MIN,
				max_distance = AUDIO_MAX,
				start_at = start_at,
			}),
		}
	elseif disco.is_local then
		disco.audio = {
			clean = mod.jukebox:play(path, { volume = volume, start_at = start_at }),
		}
	else
		volume = volume * REMOTE_VOLUME_SCALE

		disco.audio = {
			clean = mod.jukebox:play(path, {
				volume = volume,
				position = host_unit,
				decay = AUDIO_DECAY,
				min_distance = AUDIO_MIN,
				max_distance = AUDIO_MAX,
				start_at = start_at,
			}),
			muffle = mod.jukebox:play(path, {
				volume = volume,
				filters = LOWPASS,
				position = host_unit,
				decay = AUDIO_DECAY,
				min_distance = AUDIO_MIN,
				max_distance = AUDIO_MAX,
				start_at = start_at,
			}),
		}
	end
end

DiscoCartelLightManager.use_fallback = function(self, disco)
	disco.awaiting = nil

	local song = self:fallback_song()

	disco.song_key = song and song.name or nil
	disco.song_path = song and song.path or nil
	disco.song_bpm = nil
	disco.opts = self:resolve_song_settings(disco.song_key, disco.song_path)

	self:start_audio(disco, song)
end

DiscoCartelLightManager.await_song = function(self, disco, song)
	local host_unit = disco.host_unit
	local share = mod.share

	disco.awaiting = { crc = song.crc, size = song.size, base = song.start_at or 0 }
	disco.on_ready = function(sa_path)
		if self.discos[host_unit] ~= disco or not disco.awaiting or disco.audio then
			return
		end

		if not (mod.share and mod.share.hear()) then
			self:use_fallback(disco)

			return
		end

		local base = disco.awaiting.base

		disco.awaiting = nil

		if disco.timer < LATE_START_MIN then
			return
		end

		local start_at = base + disco.age

		disco.song_path = sa_path

		self:start_audio(disco, { path = sa_path, shared = true }, start_at)

		log("share: %s arrived, started %.1f s in", tostring(disco.song_key), start_at)
	end

	if share then
		share.on_ready(song.crc, song.size, disco.on_ready)
	end
end

DiscoCartelLightManager.poll_fetches = function(self)
	local share = mod.share

	for _, disco in pairs(self.discos) do
		local awaiting = disco.awaiting

		if awaiting and not (share and share.hear()) then
			self:use_fallback(disco)
		elseif awaiting then
			local status, sa_path = "none", nil

			if share then
				status, sa_path = share.status(awaiting.crc, awaiting.size)
			end

			if status == "ready" then
				disco.on_ready(sa_path)
			elseif status == "fetching" then
				share.on_ready(awaiting.crc, awaiting.size, disco.on_ready)
			else
				log("share: %s did not arrive, playing an own track", tostring(disco.song_key))
				self:use_fallback(disco)
			end
		end
	end
end

DiscoCartelLightManager.update_audio = function(self, disco, listener)
	local audio = disco.audio
	local host = disco.host_unit

	if not audio or not (host and unit_alive(host)) then
		return
	end

	if disco.is_supply then
		if audio.clean then
			mod.jukebox:set_position(audio.clean, unit_world_position(host, 1), AUDIO_DECAY, AUDIO_MIN, AUDIO_MAX)
		end

		return
	end

	if not audio.muffle or not listener then
		return
	end

	local source = unit_world_position(host, 1)
	local to_source = source - listener
	local dist = vector3_length(to_source)

	if dist < 0.001 then
		return
	end

	local dir = vector3_normalize(to_source)
	local _, forward = disco.eyelights:face_frame(host)
	local facing = vector3_dot(forward, dir * -1)
	local f = math_clamp(0.5 + 0.5 * facing, 0, 1)

	local clean_pos = listener + dir * (dist + FACING_PENALTY * (1 - f))
	local muffle_pos = listener + dir * (dist + FACING_PENALTY * f)

	mod.jukebox:set_position(audio.clean, clean_pos, AUDIO_DECAY, AUDIO_MIN, AUDIO_MAX)
	mod.jukebox:set_position(audio.muffle, muffle_pos, AUDIO_DECAY, AUDIO_MIN, AUDIO_MAX)
end

DiscoCartelLightManager.stop_audio = function(self, disco)
	disco.awaiting = nil

	if disco.audio then
		mod.jukebox:stop(disco.audio.clean)
		mod.jukebox:stop(disco.audio.muffle)
		disco.audio = nil
	end

	if disco.held then
		if mod.share then
			mod.share.release(disco.held)
		end

		disco.held = nil
	end
end

DiscoCartelLightManager.stop_all_audio = function(self)
	for _, disco in pairs(self.discos) do
		self:stop_audio(disco)
	end
end

-- ─────────────────────────────────────────────────────────────────────

local function first_beat(disco, orbit)
	local eyelights = disco.eyelights

	eyelights:set_orbit(orbit)

	if orbit then
		eyelights:strobe_cycle(disco.opts.intensity, disco.colours, 1)
	else
		eyelights:strobe(disco.opts.intensity, disco.colours[1])
	end
end

local function new_disco(eyelights, host_unit, colours, timer, song)
	return {
		eyelights = eyelights,
		host_unit = host_unit,
		is_local = false,
		is_test = false,
		is_supply = false,
		colours = colours,
		timer = timer,
		song_key = song and song.name or nil,
		song_path = song and song.path or nil,
		song_bpm = song and song.bpm or nil,
		age = 0,
		audio_step = AUDIO_STEP,
		beat_timer = 0,
		cycle_index = 1,
		strobe_on = true,
		sweep_sign = 1,
		theta = 0,
	}
end

DiscoCartelLightManager.start = function(self, host_unit, opts)
	if not (host_unit and unit_alive(host_unit)) or self.discos[host_unit] then
		return
	end

	if not self:lights_ready() then
		return
	end

	opts = opts or {}

	local local_player = Managers.player and Managers.player:local_player_safe(1)
	local is_local = local_player ~= nil and local_player.player_unit == host_unit

	if not opts.is_test then
		if not source_enabled(is_local and "dc_source_self" or "dc_source_others") then
			return
		end
	end

	local colours, timer

	if opts.is_test then
		colours, timer = RAINBOW_COLOURS, stimm_duration(false)
	else
		local has_duration

		colours, has_duration = self:resolve_mix(host_unit)
		colours = rainbow_or(colours)

		local exact = opts.buff and opts.buff:duration()

		timer = (exact or stimm_duration(has_duration)) + (exact and LIFETIME_MARGIN or HUSK_LIFETIME_MARGIN)
	end

	local eyelights = self.EyeLights:new(unit_world(host_unit), colours[1])

	eyelights:spawn(host_unit, is_local and FACEORBIT_LIGHTS or EYEBEAM_LIGHTS)

	local pinned = not opts.is_test and opts.token ~= nil and self.triggered[host_unit] == opts.token and self.pinned[host_unit] or nil
	local seen_at = self.seen_at[host_unit]
	local delay = seen_at and self.clock - seen_at or 0
	local song = self:pick_song(host_unit, is_local, pinned, delay, "stimm")
	local disco = new_disco(eyelights, host_unit, colours, timer, song)

	disco.is_local = is_local
	disco.is_test = opts.is_test or false
	disco.token = opts.token
	disco.opts = self:resolve_song_settings(disco.song_key, disco.song_path, nil, disco.song_bpm)

	self.discos[host_unit] = disco

	local orbit = is_local and in_first_person(host_unit)

	first_beat(disco, orbit)

	if not orbit then
		eyelights:pose_eyebeam(host_unit, disco.opts.sweep)
	end

	if song and not song.path then
		self:await_song(disco, song)
	else
		self:start_audio(disco, song, song and song.start_at)
	end

	log("start: unit=%s local=%s test=%s colours=%d timer=%.1f bpm=%s", tostring(host_unit), tostring(is_local), tostring(disco.is_test), #colours, timer, tostring(disco.opts.bpm))
end

DiscoCartelLightManager.start_supply = function(self, crate_unit, owner_unit, pinned, delay)
	if not (crate_unit and unit_alive(crate_unit)) or self.discos[crate_unit] then
		return true
	end

	if not self:lights_ready() then
		return false
	end

	local local_player = Managers.player and Managers.player:local_player_safe(1)
	local owner_is_local = owner_unit ~= nil and local_player ~= nil and local_player.player_unit == owner_unit

	if not source_enabled("dc_source_supply") then
		return true
	end

	local colours

	if owner_unit and unit_alive(owner_unit) then
		colours = self:resolve_mix(owner_unit)
	else
		colours = { FALLBACK_COLOUR }
	end

	colours = rainbow_or(colours)

	local timer = supply_duration()
	local eyelights = self.EyeLights:new(unit_world(crate_unit), colours[1], SUPPLY_PROFILE)

	eyelights:spawn(crate_unit, SUPPLY_LIGHTS)

	local song = self:pick_song(owner_unit, owner_is_local, owner_is_local and pinned or nil, delay, "crate")
	local disco = new_disco(eyelights, crate_unit, colours, timer, song)

	disco.is_supply = true
	disco.opts = self:resolve_song_settings(disco.song_key, disco.song_path, nil, disco.song_bpm)

	self.discos[crate_unit] = disco

	first_beat(disco, true)

	if song and not song.path then
		self:await_song(disco, song)
	else
		self:start_audio(disco, song, song and song.start_at)
	end

	log("start_supply: crate=%s colours=%d timer=%.1f", tostring(crate_unit), #colours, timer)

	return true
end

DiscoCartelLightManager.stop = function(self, host_unit)
	local disco = self.discos[host_unit]

	if not disco then
		return
	end

	if disco.eyelights then
		disco.eyelights:despawn()
	end

	self:stop_audio(disco)

	self.discos[host_unit] = nil

	log("stop: unit=%s", tostring(host_unit))
end

DiscoCartelLightManager.stop_all_tests = function(self)
	for unit, disco in pairs(self.discos) do
		if disco.is_test then
			self:stop(unit)
		end
	end
end

DiscoCartelLightManager.update = function(self, dt)
	self.clock = self.clock + dt
	self.poll_timer = self.poll_timer + dt

	if self.poll_timer >= POLL_INTERVAL then
		self.poll_timer = 0
		self:poll_stimms()

		if self.opts_dirty then
			self.opts_dirty = false
			self:refresh_disco_opts()
		end

		self:poll_fetches()
	end

	if next(self.discos) == nil then
		return
	end

	local cam_pos = local_camera_pose()
	local viewer_pos = viewer_position(cam_pos)

	for unit, disco in pairs(self.discos) do
		if not (disco.eyelights and disco.eyelights:alive()) or not unit_alive(disco.host_unit) then
			self:stop(unit)
		else
			disco.timer = disco.timer - dt

			if disco.timer <= 0 then
				self:stop(unit)
			else
				local o = disco.opts
				local eyelights = disco.eyelights

				disco.age = disco.age + dt
				disco.beat_timer = disco.beat_timer + dt
				disco.theta = disco.theta + ORBIT_SPEED * dt

				local interval = 60 / (o.bpm > 0 and o.bpm or SONG_DEFAULTS.bpm)
				local orbit = disco.is_supply or (disco.is_local and cam_pos ~= nil and in_first_person(disco.host_unit))

				eyelights:set_orbit(orbit)

				if disco.beat_timer >= interval then
					disco.beat_timer = disco.beat_timer - interval
					disco.strobe_on = not disco.strobe_on
					disco.sweep_sign = -disco.sweep_sign
					disco.cycle_index = (disco.cycle_index % #disco.colours) + 1

					local lit = disco.strobe_on and o.intensity or (o.intensity * 0.12)

					if orbit then
						eyelights:strobe_cycle(lit, disco.colours, disco.cycle_index)
					else
						eyelights:strobe(lit, disco.colours[disco.cycle_index])
					end
				end

				if disco.is_supply then
					eyelights:pose_faceorbit(unit_world_position(disco.host_unit, 1), disco.theta, SUPPLY_ORBIT_RADIUS, SUPPLY_ORBIT_HEIGHT, SUPPLY_TILT, SUPPLY_TILT_BIAS)
				elseif orbit then
					eyelights:clear_face_on()
					eyelights:pose_faceorbit(cam_pos, disco.theta, ORBIT_RADIUS)
				else
					eyelights:pose_eyebeam(disco.host_unit, disco.sweep_sign * o.sweep, viewer_pos)
				end

				disco.audio_step = disco.audio_step + dt

				if disco.audio_step >= AUDIO_STEP then
					disco.audio_step = disco.audio_step % AUDIO_STEP
					self:update_audio(disco, cam_pos)
				end
			end
		end
	end
end

DiscoCartelLightManager.teardown = function(self)
	local latched = self.latched

	for unit in pairs(latched) do
		latched[unit] = nil
	end

	for unit, disco in pairs(self.discos) do
		if disco.eyelights then
			disco.eyelights:despawn()
		end

		self:stop_audio(disco)

		self.discos[unit] = nil
	end
end

return DiscoCartelLightManager

--[[
	Name: Disco Cartel
	Author: Wobin
	Date: 01/12/2026
	Repository: https://github.com/Wobin/Disco-Cartel
]]--

local mod = get_mod("Disco Cartel")
mod.version = mod.get_metadata and mod:get_metadata("version") or "unknown"

local reported = {}

mod.report_once = function(kind, fmt, ...)
	if reported[kind] then
		return
	end

	reported[kind] = true
	mod:info(fmt, ...)
end

local EyeLights = mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/eyelights")
local Jukebox = mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/jukebox")
local LightManager = mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/lightmanager")
local TrackOptions = mod.track_options or mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/TrackOptions")
local Share = mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/share")

mod.share = Share

local Managers = Managers
local Unit = Unit
local ScriptUnit = ScriptUnit
local Application = Application
local pairs = pairs
local ipairs = ipairs
local next = next
local pcall = pcall
local require = require
local type = type
local tostring = tostring
local unit_alive = Unit.alive

local LIGHT_PACKAGE = EyeLights.LIGHT_PACKAGE
local EYE_PACKAGE = EyeLights.EYE_PACKAGE
local PACKAGES = { LIGHT_PACKAGE, EYE_PACKAGE }
local REFERENCE_NAME = "Disco Cartel"
local STIMM_PARTICLE = "content/fx/particles/pocketables/syringe_power_3p"
local STIMM_RETRY_WINDOW = 1
local STIMM_RETRY_STEP = 0.25
local CRATE_JOIN_GRACE = 1
local JOIN_WINDOW = 10

local function log(fmt, ...)
	if mod:get("dc_debug") then
		mod:info(fmt, ...)
	end
end

local function in_gameplay()
	local state = Managers.state

	return state ~= nil and state.extension ~= nil
end

-- ─────────────────────────────────────────────────────────────────────

local package_ids = {}

mod.ensure_packages = function()
	local package_manager = Managers.package

	if not package_manager then
		return
	end

	for _, name in ipairs(PACKAGES) do
		if not package_ids[name] then
			if Application.can_get_resource("package", name) then
				package_ids[name] = package_manager:load(name, REFERENCE_NAME)
				log("package requested: %s", name)
			else
				mod.report_once("package_" .. name, "Disco Cartel: package '%s' is not available; effects that need it are skipped", name)
			end
		end
	end
end

mod.package_ready = function(name)
	local id = package_ids[name]
	local package_manager = Managers.package

	return id ~= nil and package_manager ~= nil and package_manager:has_loaded_id(id)
end

local function release_packages()
	local package_manager = Managers.package

	for name, id in pairs(package_ids) do
		if package_manager then
			package_manager:release(id)
		end

		package_ids[name] = nil
	end
end

-- ─────────────────────────────────────────────────────────────────────

local CRATE_TEMPLATE = "scripts/extension_systems/unit_templates/broker_stimm_field_crate_deployable_unit_template"

mod.pending_crates = {}
mod.pending_stimms = {}

local crate_hooked = false
local gameplay_age = nil
local level_age = nil
local stimm_step = 0

mod.just_joined = function()
	return level_age ~= nil and level_age < JOIN_WINDOW
end

local function queue_crate(unit, owner_unit)
	if not unit or not gameplay_age or gameplay_age < CRATE_JOIN_GRACE then
		return
	end

	local local_player = Managers.player and Managers.player:local_player_safe(1)
	local track = nil

	if owner_unit and local_player and local_player.player_unit == owner_unit then
		track = Share.trigger("crate")
	end

	mod.pending_crates[#mod.pending_crates + 1] = { unit = unit, owner = owner_unit, track = track, queued_at = gameplay_age }
end

local function on_crate_husk_init(unit, config, template_context, game_session, game_object_id)
	local owner_unit
	local owner_unit_id = GameSession.game_object_field(game_session, game_object_id, "owner_unit_id")

	if owner_unit_id ~= NetworkConstants.invalid_game_object_id then
		owner_unit = Managers.state.unit_spawner:unit(owner_unit_id)
	end

	queue_crate(unit, owner_unit)
end

local function on_crate_local_init(unit, config, template_context, game_object_data, side_id, deployable, placed_on_unit, owner_unit)
	queue_crate(unit, owner_unit)
end

mod.wrap_crate_template = function()
	if crate_hooked then
		return
	end

	local ok, template = pcall(require, CRATE_TEMPLATE)

	if not ok or type(template) ~= "table" then
		mod.report_once("crate_template", "Disco Cartel: require '%s' failed: %s", CRATE_TEMPLATE, tostring(template))

		return
	end

	crate_hooked = true

	if template.husk_init then
		mod:hook_safe(template, "husk_init", on_crate_husk_init)
	end

	if template.local_init then
		mod:hook_safe(template, "local_init", on_crate_local_init)
	end

	if not (template.husk_init or template.local_init) then
		mod.report_once("crate_hooks", "Disco Cartel: the Stimm Supply template has no init functions to hook; the Stimm Supply light show is unavailable")
	end

	log("crate template hooked")
end

local function clear_queues()
	local crates = mod.pending_crates

	for i = #crates, 1, -1 do
		crates[i] = nil
	end

	local stimms = mod.pending_stimms

	for unit in pairs(stimms) do
		stimms[unit] = nil
	end
end

local function stop_preview()
	if mod.preview_id and mod.jukebox then
		mod.jukebox:stop(mod.preview_id)
	end

	mod.preview_id = nil
end

local function gameplay_setup()
	mod.wrap_crate_template()
	mod.ensure_packages()

	local jukebox = mod.jukebox

	if jukebox then
		jukebox:rebuild_playlist()
		jukebox:warm()

		if mod.manager then
			mod.manager:prime_bpm(jukebox.tracks)
		end
	end

	Share.revive()
end

local function teardown()
	clear_queues()

	if mod.manager then
		mod.manager:teardown()
	end
end

local function shutdown()
	teardown()
	stop_preview()
	Share.shutdown()
end

-- ─────────────────────────────────────────────────────────────────────

mod.on_all_mods_loaded = function()
	mod.simple_audio = get_mod("SimpleAudio")

	if not mod.simple_audio then
		mod:echo(mod:localize("dc_requires_sa"))
	end

	mod.jukebox = Jukebox:new(mod.simple_audio, Share.resume_name())
	mod.manager = LightManager:new(EyeLights)

	mod:info("Disco Cartel " .. tostring(mod.version) .. " loaded")
	mod:info("disco_share " .. tostring(Share.VERSION))

	if mod.track_options then
		mod.track_options.sync()
	end

	Share.refresh_settings()

	if mod:is_enabled() then
		Share.create()
	end

	if in_gameplay() then
		gameplay_age = CRATE_JOIN_GRACE
		level_age = 0

		if mod:is_enabled() then
			gameplay_setup()
			mod.manager:prime(Share.now_playing("stimm"))
		end
	end
end

mod.on_setting_changed = function(setting_id)
	if mod.manager and mod:get("dc_audio_enabled") == false then
		mod.manager:stop_all_audio()
	end

	if setting_id == "dc_track_selector" then
		return
	end

	if mod.track_options then
		mod.track_options.sync()
	end

	if mod.manager then
		mod.manager:mark_settings_changed()
	end

	Share.setting_changed(setting_id)
end

mod.preview_selected_track = function()
	local jukebox = mod.jukebox

	if not jukebox then
		return
	end

	if mod.preview_id and jukebox:is_playing(mod.preview_id) then
		stop_preview()

		return
	end

	mod.preview_id = nil

	local track = TrackOptions.selected_track()

	if not track then
		return
	end

	local defaults = TrackOptions.DEFAULTS
	local volume = (mod:get(track.id .. "_volume") or defaults.volume) * (mod:get("dc_master_volume") or 100) / 100

	mod.preview_id = jukebox:play_sample(track.name, volume)
end

mod.on_settings_reset = function()
	mod.on_setting_changed()
end

mod.on_game_state_changed = function(status, state_name)
	if state_name == "GameplayStateRun" and status == "enter" then
		level_age = 0

		return
	end

	if state_name ~= "StateGameplay" then
		return
	end

	if status == "enter" then
		gameplay_age = 0
		level_age = nil

		if mod:is_enabled() then
			gameplay_setup()
		end
	elseif status == "exit" then
		gameplay_age = nil
		level_age = nil

		teardown()
		release_packages()
	end
end

mod.on_enabled = function(initial_call)
	if initial_call then
		return
	end

	if in_gameplay() then
		gameplay_setup()
	else
		Share.revive()
	end
end

mod.on_disabled = function()
	shutdown()
	release_packages()
end

mod.on_unload = function()
	shutdown()
	release_packages()
end

-- ─────────────────────────────────────────────────────────────────────

mod:hook_safe("PlayerUnitFxExtension", "rpc_spawn_player_particles", function(self, channel_id, game_object_id, particle_name_id)
	if not mod.manager or not mod:is_enabled() then
		return
	end

	local lookup = NetworkLookup and NetworkLookup.player_character_particles

	if not (lookup and lookup[particle_name_id] == STIMM_PARTICLE) then
		return
	end

	local unit = self._unit

	if unit and unit_alive(unit) and not mod.pending_stimms[unit] then
		mod.pending_stimms[unit] = 0
	end
end)

local function process_crates(manager)
	local pending = mod.pending_crates
	local kept = 0

	for i = 1, #pending do
		local entry = pending[i]

		pending[i] = nil

		if entry.unit and unit_alive(entry.unit) and not manager:start_supply(entry.unit, entry.owner, entry.track, (gameplay_age or entry.queued_at) - entry.queued_at) then
			kept = kept + 1
			pending[kept] = entry
		end
	end
end

local function prune_crates()
	local pending = mod.pending_crates
	local kept = 0

	for i = 1, #pending do
		local entry = pending[i]

		pending[i] = nil

		if entry.unit and unit_alive(entry.unit) then
			kept = kept + 1
			pending[kept] = entry
		end
	end
end

local function process_stimms(manager, dt, can_start)
	local pending = mod.pending_stimms

	for unit, age in pairs(pending) do
		age = age + dt

		if not unit_alive(unit) or age > STIMM_RETRY_WINDOW or (can_start and manager:try_start_stimm(unit)) then
			pending[unit] = nil
		else
			pending[unit] = age
		end
	end
end

mod.update = function(dt)
	if gameplay_age then
		gameplay_age = gameplay_age + dt
	end

	if level_age then
		level_age = level_age + dt
	end

	local manager = mod.manager

	if not manager or not mod:is_enabled() then
		return
	end

	Share.update(dt)

	if #mod.pending_crates > 0 then
		if manager:lights_ready() then
			process_crates(manager)
		else
			prune_crates()
		end
	end

	if next(mod.pending_stimms) ~= nil then
		stimm_step = stimm_step + dt

		local due = stimm_step >= STIMM_RETRY_STEP

		if due then
			process_stimms(manager, stimm_step, manager:lights_ready())
			stimm_step = 0
		end
	else
		stimm_step = 0
	end

	manager:update(dt)
end

-- ─────────────────────────────────────────────────────────────────────

local function find_test_units()
	local units = {}
	local bots = Managers.player and Managers.player:bot_players()

	if bots then
		for _, bot in pairs(bots) do
			if bot.player_unit and unit_alive(bot.player_unit) then
				units[#units + 1] = bot.player_unit
			end
		end
	end

	local player = Managers.player and Managers.player:local_player_safe(1)
	local player_unit = player and player.player_unit

	if player_unit and unit_alive(player_unit) then
		local targeting = ScriptUnit.has_extension(player_unit, "smart_targeting_system")
		local data = targeting and targeting:targeting_data()
		local target = data and data.unit

		if target and unit_alive(target) then
			units[#units + 1] = target
		end
	end

	return units
end

mod:command("dc_test", mod:localize("dc_test_desc"), function(arg)
	if not mod.manager then
		return
	end

	if arg == "off" then
		mod.manager:stop_all_tests()
		mod:echo(mod:localize("dc_test_off"))
		return
	end

	local units = find_test_units()

	if #units == 0 then
		mod:echo(mod:localize("dc_test_no_target"))
		return
	end

	for i = 1, #units do
		mod.manager:start(units[i], { is_test = true })
	end

	mod:echo(mod:localize("dc_test_on"))
end)

mod:command("dc_test_self", mod:localize("dc_test_self_desc"), function(arg)
	if not mod.manager then
		return
	end

	local player = Managers.player and Managers.player:local_player_safe(1)
	local unit = player and player.player_unit

	if not (unit and unit_alive(unit)) then
		mod:echo(mod:localize("dc_test_no_player"))
		return
	end

	if arg == "off" then
		mod.manager:stop(unit)
		mod:echo(mod:localize("dc_test_off"))
		return
	end

	mod.manager:start(unit, { is_test = true })
	mod:echo(mod:localize("dc_test_on"))
end)

local mod = get_mod("Disco Cartel")

local Unit = Unit
local World = World
local Light = Light
local Application = Application
local Vector3 = Vector3
local Quaternion = Quaternion
local math = math
local math_pi = math.pi
local math_rad = math.rad
local math_sin = math.sin
local math_min = math.min
local pcall = pcall
local tostring = tostring

local unit_node = Unit.node
local unit_has_node = Unit.has_node
local unit_alive = Unit.alive
local unit_light = Unit.light
local unit_world_position = Unit.world_position
local unit_world_rotation = Unit.world_rotation
local unit_set_local_position = Unit.set_local_position
local unit_set_local_rotation = Unit.set_local_rotation
local unit_num_meshes = Unit.num_meshes
local unit_set_mesh_visibility = Unit.set_mesh_visibility
local world_spawn_unit_ex = World.spawn_unit_ex
local world_destroy_unit = World.destroy_unit
local world_update_unit = World.update_unit
local world_create_particles = World.create_particles
local world_destroy_particles = World.destroy_particles
local world_move_particles = World.move_particles
local world_set_particles_material_vector3 = World.set_particles_material_vector3
local application_can_get_resource = Application.can_get_resource
local quaternion_identity = Quaternion.identity
local quaternion_forward = Quaternion.forward
local quaternion_right = Quaternion.right
local quaternion_up = Quaternion.up
local quaternion_look = Quaternion.look
local quaternion_rotate = Quaternion.rotate
local vector3_up = Vector3.up
local vector3_normalize = Vector3.normalize
local vector3_dot = Vector3.dot
local light_set_enabled = Light.set_enabled
local light_set_intensity = Light.set_intensity
local light_set_ies_profile = Light.set_ies_profile
local light_set_color_filter = Light.set_color_filter
local light_set_spot_reflector = Light.set_spot_reflector
local light_set_casts_shadows = Light.set_casts_shadows
local light_set_falloff_start = Light.set_falloff_start
local light_set_falloff_end = Light.set_falloff_end
local light_set_spot_angle_start = Light.set_spot_angle_start
local light_set_spot_angle_end = Light.set_spot_angle_end
local light_set_volumetric_intensity = Light.set_volumetric_intensity

local LIGHT_PACKAGE = "content/weapons/player/attachments/flashlights/flashlight_01/flashlight_01"
local LIGHT_UNIT = "content/weapons/player/attachments/flashlights/flashlight_01/flashlight_01"
local EYE_PACKAGE = "content/fx/particles/enemies/red_glowing_eyes"
local EYE_FX = "content/fx/particles/enemies/red_glowing_eyes"
local IES_PROFILE = "content/environment/ies_profiles/narrow/flashlight_custom_03"

local HEAD_NODE = "j_head"

local SPOT_START = 2 / 180 * math_pi
local SPOT_END = 26 / 180 * math_pi
local FALLOFF_START = 0
local FALLOFF_END = 30
local VOLUMETRIC = 0.5

local EYE_SIDE = 0.032
local EYE_FWD = 0.095
local EYE_UP = 0.075

local EYEBEAM_ACTIVE = 2
local FACE_ON_ENTER = 0.8
local FACE_ON_LEAVE = 0.72

local ORBIT_HEIGHT = 0.2
local TILT_AMP = 0.8
local TILT_FREQ_STEP = 0.37
local TILT_PHASE_STEP = 1.9

local function log(fmt, ...)
	if mod:get("dc_debug") then
		mod:info(fmt, ...)
	end
end

local DiscoCartelEyeLights = class("DiscoCartelEyeLights")

DiscoCartelEyeLights.LIGHT_PACKAGE = LIGHT_PACKAGE
DiscoCartelEyeLights.EYE_PACKAGE = EYE_PACKAGE

DiscoCartelEyeLights.init = function(self, world, colour, profile)
	self.world = world
	self.colour = colour
	self.profile = profile
	self.node = 1
	self.lights = {}
	self.count = 0
	self.active = 0
	self.spawned = false
	self.intensity = 0
	self.face_on = false
	self.eyes = nil
end

local function side_of(index)
	return (index % 2 == 1) and -1 or 1
end

local function colour_vector(c)
	return Vector3(c[1] or 1, c[2] or 0, c[3] or 0)
end

-- ─────────────────────────────────────────────────────────────────────

local function configure_light(light, color, intensity, profile)
	if not light then
		return
	end

	light_set_enabled(light, true)
	light_set_casts_shadows(light, false)
	light_set_spot_reflector(light, true)
	light_set_ies_profile(light, IES_PROFILE)
	light_set_spot_angle_start(light, SPOT_START)
	light_set_spot_angle_end(light, profile and profile.spot_end or SPOT_END)
	light_set_falloff_start(light, FALLOFF_START)
	light_set_falloff_end(light, profile and profile.falloff_end or FALLOFF_END)
	light_set_volumetric_intensity(light, profile and profile.volumetric or VOLUMETRIC)
	light_set_intensity(light, intensity)
	light_set_color_filter(light, colour_vector(color))
end

local function spawn_one(self, index, color, pos, rot)
	local ok, light_unit = pcall(world_spawn_unit_ex, self.world, LIGHT_UNIT, nil, pos, rot)

	if not ok or not light_unit then
		if mod.report_once then
			mod.report_once("light_spawn", "Disco Cartel: light unit spawn failed: %s", tostring(light_unit))
		end

		return nil
	end

	local light = unit_light(light_unit, 1)

	configure_light(light, color, 0, self.profile)

	for i = 1, unit_num_meshes(light_unit) do
		unit_set_mesh_visibility(light_unit, i, false)
	end

	world_update_unit(self.world, light_unit)

	return { unit = light_unit, light = light, index = index }
end

local function eyes_available()
	return mod.package_ready ~= nil and mod.package_ready(EYE_PACKAGE) and application_can_get_resource("particles", EYE_FX)
end

DiscoCartelEyeLights.spawn = function(self, host_unit, count)
	if self.spawned then
		return
	end

	local pos = Vector3(0, 0, 0)
	local rot = quaternion_identity()

	if host_unit and unit_alive(host_unit) then
		self.node = unit_has_node(host_unit, HEAD_NODE) and unit_node(host_unit, HEAD_NODE) or 1
		pos = unit_world_position(host_unit, self.node)
		rot = unit_world_rotation(host_unit, 1)
	end

	for i = 1, count do
		self.lights[i] = spawn_one(self, i, self.colour, pos, rot)
	end

	self.count = count
	self.active = count
	self.spawned = true
	self.eyes_ok = eyes_available()
end

-- ─────────────────────────────────────────────────────────────────────

local function head_frame(host_unit, node)
	if node == 1 then
		local rot = unit_world_rotation(host_unit, 1)

		return unit_world_position(host_unit, 1), quaternion_forward(rot), vector3_up(), quaternion_right(rot)
	end

	local rot = unit_world_rotation(host_unit, node)

	return unit_world_position(host_unit, node), -quaternion_forward(rot), quaternion_right(rot), quaternion_up(rot)
end

DiscoCartelEyeLights.face_frame = function(self, host_unit)
	return head_frame(host_unit, self.node or 1)
end

local function eye_position(base, fwd, up, right, side)
	return base + right * (side * EYE_SIDE) + fwd * EYE_FWD + up * EYE_UP
end

local function light_ok(e)
	return e and e.light and e.unit and unit_alive(e.unit)
end

local function apply_intensity(self, intensity)
	for i = 1, self.active do
		local e = self.lights[i]

		if light_ok(e) then
			light_set_intensity(e.light, intensity)
		end
	end
end

local function tint_eyes(self)
	local eyes = self.eyes

	if not eyes then
		return
	end

	local col = colour_vector(self.colour)

	for i = 1, #eyes do
		local id = eyes[i]

		world_set_particles_material_vector3(self.world, id, "eye_socket", "material_variable_21872256", col)
		world_set_particles_material_vector3(self.world, id, "eye_glow", "trail_color", col)
		world_set_particles_material_vector3(self.world, id, "eye_glow", "material_variable_21872256_69bf7e2a", col)
	end
end

local function destroy_eyes(self)
	local eyes = self.eyes

	if eyes then
		for i = 1, #eyes do
			world_destroy_particles(self.world, eyes[i])
		end

		self.eyes = nil
	end
end

local function set_face_on(self, on, base)
	if on == self.face_on then
		return
	end

	if on then
		if not self.eyes_ok then
			return
		end

		self.eyes = { world_create_particles(self.world, EYE_FX, base), world_create_particles(self.world, EYE_FX, base) }
		self.face_on = true

		tint_eyes(self)
		apply_intensity(self, 0)
	else
		self.face_on = false

		destroy_eyes(self)
		apply_intensity(self, self.intensity)
	end
end

DiscoCartelEyeLights.set_orbit = function(self, orbit)
	local active = orbit and self.count or math_min(EYEBEAM_ACTIVE, self.count)

	if active == self.active then
		return
	end

	local previous = self.active

	self.active = active

	for i = active + 1, self.count do
		local e = self.lights[i]

		if light_ok(e) then
			light_set_intensity(e.light, 0)
		end
	end

	if active > previous then
		local col = colour_vector(self.colour)
		local lit = self.face_on and 0 or self.intensity

		for i = previous + 1, active do
			local e = self.lights[i]

			if light_ok(e) then
				light_set_intensity(e.light, lit)
				light_set_color_filter(e.light, col)
			end
		end
	end
end

DiscoCartelEyeLights.pose_eyebeam = function(self, host_unit, sweep, viewer_pos)
	if not (host_unit and unit_alive(host_unit)) then
		return
	end

	local base, fwd, up, right = head_frame(host_unit, self.node or 1)

	for i = 1, self.active do
		local e = self.lights[i]

		if e and e.unit and unit_alive(e.unit) then
			local side = side_of(i)
			local sweep_q = Quaternion(up, math_rad(side * sweep))
			local dir = quaternion_rotate(sweep_q, fwd)

			unit_set_local_position(e.unit, 1, eye_position(base, fwd, up, right, side))
			unit_set_local_rotation(e.unit, 1, quaternion_look(dir, up))
		end
	end

	local on = false

	if viewer_pos then
		local facing = vector3_dot(fwd, vector3_normalize(viewer_pos - base))

		on = facing > (self.face_on and FACE_ON_LEAVE or FACE_ON_ENTER)
	end

	set_face_on(self, on, base)

	local eyes = self.eyes

	if eyes then
		local look = quaternion_look(fwd, up)

		for i = 1, #eyes do
			world_move_particles(self.world, eyes[i], eye_position(base, fwd, up, right, i == 1 and -1 or 1), look)
		end
	end
end

DiscoCartelEyeLights.clear_face_on = function(self)
	set_face_on(self, false)
end

DiscoCartelEyeLights.pose_faceorbit = function(self, cam_pos, theta, radius, height, tilt_amp, tilt_bias)
	local up = vector3_up()
	local base_dir = Vector3(1, 0, 0)
	local pivot = cam_pos + up * (height or ORBIT_HEIGHT)
	local amp = tilt_amp or TILT_AMP
	local bias = tilt_bias or 0
	local n = self.active > 0 and self.active or 1
	local step = 2 * math_pi / n

	for i = 1, self.active do
		local e = self.lights[i]

		if e and e.unit and unit_alive(e.unit) then
			local radial = quaternion_rotate(Quaternion(up, theta + (i - 1) * step), base_dir)
			local pos = pivot + radial * radius
			local tilt = bias + amp * math_sin(theta * (1 + i * TILT_FREQ_STEP) + i * TILT_PHASE_STEP)
			local dir = vector3_normalize(radial + up * tilt)

			unit_set_local_position(e.unit, 1, pos)
			unit_set_local_rotation(e.unit, 1, quaternion_look(dir, up))
		end
	end
end

DiscoCartelEyeLights.strobe = function(self, intensity, colour)
	local recolour = colour ~= nil and colour ~= self.colour

	if colour then
		self.colour = colour
	end

	self.intensity = intensity

	local col = colour and colour_vector(colour)
	local lit = self.face_on and 0 or intensity

	for i = 1, self.active do
		local e = self.lights[i]

		if light_ok(e) then
			light_set_intensity(e.light, lit)

			if col then
				light_set_color_filter(e.light, col)
			end
		end
	end

	if recolour then
		tint_eyes(self)
	end
end

DiscoCartelEyeLights.strobe_cycle = function(self, intensity, colours, start_index)
	local n = #colours
	local first = colours[start_index]
	local recolour = first ~= self.colour

	self.intensity = intensity
	self.colour = first

	local lit = self.face_on and 0 or intensity

	for i = 1, self.active do
		local e = self.lights[i]

		if light_ok(e) then
			light_set_intensity(e.light, lit)
			light_set_color_filter(e.light, colour_vector(colours[((start_index + i - 2) % n) + 1]))
		end
	end

	if recolour then
		tint_eyes(self)
	end
end

DiscoCartelEyeLights.alive = function(self)
	if not self.spawned then
		return false
	end

	for i = 1, self.count do
		local e = self.lights[i]

		if e and e.unit and unit_alive(e.unit) then
			return true
		end
	end

	return false
end

DiscoCartelEyeLights.despawn = function(self)
	destroy_eyes(self)
	self.face_on = false

	for i = 1, self.count do
		local e = self.lights[i]

		if e and e.unit and unit_alive(e.unit) then
			world_destroy_unit(self.world, e.unit)
		end

		self.lights[i] = nil
	end

	self.count = 0
	self.active = 0
	self.spawned = false

	log("eyelights: despawned")
end

return DiscoCartelEyeLights

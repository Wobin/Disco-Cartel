local mod = get_mod("Disco Cartel")

local Mods = rawget(_G, "Mods")
local io = Mods and Mods.lua and Mods.lua.io

local tonumber = tonumber
local pcall = pcall
local math_floor = math.floor
local string_match = string.match

local MIN_BPM = 40
local MAX_BPM = 300
local READ_BYTES = 131072

local BPM = {}

BPM.MIN_BPM = MIN_BPM
BPM.MAX_BPM = MAX_BPM
BPM._cache = {}

local function log(fmt, ...)
	if mod:get("dc_debug") then
		mod:info(fmt, ...)
	end
end

local function sane(value)
	local n = tonumber(value)

	if n and n >= MIN_BPM and n <= MAX_BPM then
		return math_floor(n + 0.5)
	end

	return nil
end

local function fs_path(path)
	local p = path:gsub("\\", "/")

	if p:match("^%a:/") then
		return p
	end

	if p:sub(1, 5) == "mods/" then
		return "../" .. p
	end

	return p
end

local function read_header(path)
	if not io then
		return nil
	end

	local ok, data = pcall(function()
		local f = io.open(fs_path(path), "rb")

		if not f then
			return nil
		end

		local d = f:read(READ_BYTES)

		f:close()

		return d
	end)

	return ok and data or nil
end

-- ─────────────────────────────────────────────────────────────────────

BPM.from_tag = function(path)
	local data = read_header(path)

	if not data then
		return nil
	end

	local vorbis = sane(string_match(data, "[Bb][Pp][Mm]=(%d+%.?%d*)"))

	if vorbis then
		return vorbis
	end

	local idx = data:find("TBPM", 1, true)

	if idx then
		local id3 = sane(string_match(data:sub(idx + 4, idx + 44), "(%d+%.?%d*)"))

		if id3 then
			return id3
		end
	end

	return nil
end

BPM.from_filename = function(name)
	return sane(string_match(name, "(%d+)[%s_%-]*[Bb][Pp][Mm]"))
end

BPM.resolve = function(path, name, fallback)
	local cached = BPM._cache[path]

	if cached == nil then
		cached = BPM.from_tag(path) or (name and BPM.from_filename(name)) or false
		BPM._cache[path] = cached

		log("bpm: %s -> %s", tostring(name or path), tostring(cached))
	end

	return cached or fallback
end

return BPM

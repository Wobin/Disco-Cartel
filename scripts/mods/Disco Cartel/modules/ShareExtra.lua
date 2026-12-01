local mod = get_mod("Disco Cartel")

local TrackOptions = mod.track_options or mod:io_dofile("Disco Cartel/scripts/mods/Disco Cartel/modules/TrackOptions")

local math_floor = math.floor
local tonumber = tonumber
local type = type
local string_byte = string.byte
local string_sub = string.sub

local MIN_BPM = TrackOptions.bpm.MIN_BPM
local MAX_BPM = TrackOptions.bpm.MAX_BPM
local DEFAULT_BPM = TrackOptions.DEFAULTS.bpm
local U32 = 4294967296
local MAX_NAME = 255
local KIND_CODE = { stimm = 1, crate = 2 }
local CODE_KIND = { "stimm", "crate" }

local M = {}

local function clamp(bpm)
	if bpm < MIN_BPM then
		return MIN_BPM
	elseif bpm > MAX_BPM then
		return MAX_BPM
	end

	return bpm
end

local function bpm_u16(value)
	return math_floor(clamp(tonumber(value) or DEFAULT_BPM) + 0.5)
end

local function short_name(name)
	if type(name) ~= "string" then
		return ""
	end

	if #name <= MAX_NAME then
		return name
	end

	local cut = MAX_NAME

	while cut > 0 do
		local b = string_byte(name, cut + 1)

		if not b or b < 128 or b >= 192 then
			break
		end

		cut = cut - 1
	end

	return string_sub(name, 1, cut)
end

M.encode = function(writer, x)
	writer:u16(bpm_u16(x and x.bpm))

	local current = x and x.current

	if type(current) == "table" and current.crc and current.size and current.started then
		local name = short_name(current.name)

		writer:u8(KIND_CODE[current.kind] or KIND_CODE.stimm)
		writer:u32(current.crc % U32)
		writer:u32(current.size % U32)
		writer:u16(bpm_u16(current.bpm))
		writer:u32(current.started % U32)
		writer:u8(#name)
		writer:bytes(name)
	else
		writer:u8(0)
	end
end

M.decode = function(reader)
	local bpm = reader:u16()

	if not reader:ok() then
		return nil
	end

	local out = { bpm = clamp(bpm) }

	local kind = reader:remaining() > 0 and CODE_KIND[reader:u8()] or nil

	if kind then
		local crc = reader:u32()
		local size = reader:u32()
		local current_bpm = reader:u16()
		local started = reader:u32()
		local name_length = reader:u8()
		local name = name_length and name_length > 0 and reader:bytes(name_length) or nil

		if reader:ok() then
			out.current = { kind = kind, crc = crc, size = size, bpm = clamp(current_bpm), started = started, name = name }
		end
	end

	return out
end

return M

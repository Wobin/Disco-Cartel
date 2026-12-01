return {
	run = function()
		fassert(rawget(_G, "new_mod"), "`Disco Cartel` encountered an error loading the Darktide Mod Framework.")

		new_mod("Disco Cartel", {
			mod_script       = "Disco Cartel/scripts/mods/Disco Cartel/Disco Cartel",
			mod_data         = "Disco Cartel/scripts/mods/Disco Cartel/Disco Cartel_data",
			mod_localization = "Disco Cartel/scripts/mods/Disco Cartel/Disco Cartel_localization",
		})
	end,
	packages = {},
	load_after = {
		"SimpleAudio",
		"Astropath",
	},
	require = {
		"SimpleAudio",
	},
}

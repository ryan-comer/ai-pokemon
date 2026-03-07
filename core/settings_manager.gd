extends Node

const SETTINGS_FILE = "user://settings.cfg"
var config = ConfigFile.new()

func _ready():
	load_settings()

func load_settings():
	var err = config.load(SETTINGS_FILE)
	if err != OK:
		print("No settings file found, using defaults.")

func save_settings():
	config.save(SETTINGS_FILE)

func set_setting(section: String, key: String, value: Variant):
	config.set_value(section, key, value)

func get_setting(section: String, key: String, default: Variant = null) -> Variant:
	return config.get_value(section, key, default)

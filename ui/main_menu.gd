extends Control

@onready var theme_prompt = $VBoxContainer/HBoxContainer/ThemePrompt
@onready var generate_world_button = $VBoxContainer/HBoxContainer/GenerateWorldButton
@onready var stop_resume_button = $VBoxContainer/HBoxContainer/StopResumeButton
@onready var status_label = $VBoxContainer/StatusLabel
@onready var world_list = $VBoxContainer/WorldList
@onready var start_world_button = $VBoxContainer/HBoxContainer2/StartWorldButton
@onready var pokedex_button = $VBoxContainer/HBoxContainer2/ViewPokedexButton
@onready var test_combat_button = $VBoxContainer/HBoxContainer2/TestCombatButton
@onready var debug_world_button = $VBoxContainer/HBoxContainer2/DebugWorldButton
@onready var delete_world_button = $VBoxContainer/HBoxContainer2/DeleteWorldButton
@onready var settings_button = $VBoxContainer/SettingsButton

var worlds: Array[GameWorldData] = []
var selected_world: GameWorldData

func _ready():
	generate_world_button.pressed.connect(_on_generate_world_pressed)
	stop_resume_button.pressed.connect(_on_stop_resume_pressed)
	start_world_button.pressed.connect(_on_start_world_pressed)
	pokedex_button.pressed.connect(_on_pokedex_pressed)
	test_combat_button.pressed.connect(_on_test_combat_pressed)
	debug_world_button.pressed.connect(_on_debug_world_pressed)
	delete_world_button.pressed.connect(_on_delete_world_pressed)
	settings_button.pressed.connect(_on_settings_pressed)
	world_list.item_selected.connect(_on_world_selected)

	AIOperations.generation_progress.connect(_on_generation_progress)
	AIOperations.world_generated.connect(_on_world_generated)
	AIOperations.error_occurred.connect(_on_error_occurred)
	AIOperations.generation_paused.connect(_on_generation_paused)
	AIOperations.generation_resumed.connect(_on_generation_resumed)
	
	_load_existing_worlds()

func _load_existing_worlds():
	worlds = AssetManager.get_all_game_worlds()
	world_list.clear()
	for world in worlds:
		if world.name != "":
			world_list.add_item(world.name + " (" + world.theme_prompt + ")")

func _on_generate_world_pressed():
	if theme_prompt.text.is_empty():
		return

	generate_world_button.disabled = true
	stop_resume_button.disabled = false
	stop_resume_button.text = "Stop"
	start_world_button.disabled = true
	AIOperations.generate_game_world(theme_prompt.text)

func _on_stop_resume_pressed():
	if AIOperations.is_paused():
		AIOperations.resume_generation()
	else:
		AIOperations.stop_generation()

func _on_generation_paused():
	stop_resume_button.text = "Resume"

func _on_generation_resumed():
	stop_resume_button.text = "Stop"

func _on_generation_progress(msg: String):
	status_label.text = msg

func _on_world_generated(world: GameWorldData):
	status_label.text = "World Generated: " + world.name
	generate_world_button.disabled = false
	stop_resume_button.disabled = true
	stop_resume_button.text = "Stop"

	AssetManager.save_game_world(world)
	_load_existing_worlds()

func _on_error_occurred(msg: String):
	status_label.text = "Error: " + msg
	generate_world_button.disabled = false
	stop_resume_button.disabled = true
	stop_resume_button.text = "Stop"

func _on_world_selected(index: int):
	selected_world = worlds[index]
	start_world_button.disabled = false
	pokedex_button.disabled = false
	test_combat_button.disabled = false
	debug_world_button.disabled = false
	delete_world_button.disabled = false

func _on_delete_world_pressed():
	if selected_world:
		AssetManager.delete_game_world(selected_world.id)
		selected_world = null
		start_world_button.disabled = true
		pokedex_button.disabled = true
		test_combat_button.disabled = true
		debug_world_button.disabled = true
		delete_world_button.disabled = true
		_load_existing_worlds()

func _on_start_world_pressed():
	if selected_world:
		GameManager.current_world = selected_world
		# Transition to the save selection screen before playing
		get_tree().change_scene_to_file("res://ui/save_select.tscn")

func _on_pokedex_pressed():
	if selected_world:
		GameManager.current_world = selected_world
		get_tree().change_scene_to_file("res://ui/pokedex_viewer.tscn")

func _on_test_combat_pressed():
	if selected_world:
		GameManager.current_world = selected_world
		get_tree().change_scene_to_file("res://ui/party_selector.tscn")

func _on_debug_world_pressed():
	if selected_world:
		GameManager.current_world = selected_world
		get_tree().change_scene_to_file("res://ui/world_debugger.tscn")

func _on_settings_pressed():
	get_tree().change_scene_to_file("res://ui/settings_menu.tscn")

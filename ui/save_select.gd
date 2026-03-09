extends Control

@onready var save_list = $VBoxContainer/SaveList
@onready var delete_button = $VBoxContainer/HBoxContainer/DeleteButton
@onready var start_button = $VBoxContainer/HBoxContainer/StartButton
@onready var new_player_name = $VBoxContainer/NewPlayerName
@onready var create_button = $VBoxContainer/CreateButton
@onready var back_button = $VBoxContainer/BackButton
@onready var world_name_label = $VBoxContainer/WorldNameLabel

var available_saves: Array[PlayerSaveData] = []
var current_world: GameWorldData
var selected_save: PlayerSaveData

func _ready():
	_connect_signals()
	current_world = GameManager.current_world
	if current_world:
		world_name_label.text = "World: " + current_world.name
		_refresh_save_list()
	else:
		world_name_label.text = "Error: No World Selected"
		create_button.disabled = true

func _connect_signals():
	save_list.item_selected.connect(_on_save_selected)
	save_list.empty_clicked.connect(_on_empty_clicked)
	delete_button.pressed.connect(_on_delete_pressed)
	start_button.pressed.connect(_on_start_pressed)
	create_button.pressed.connect(_on_create_pressed)
	back_button.pressed.connect(_on_back_pressed)
	new_player_name.text_changed.connect(_on_name_changed)

func _refresh_save_list():
	save_list.clear()
	selected_save = null
	_update_ui()
	
	if not current_world: return
	
	available_saves = AssetManager.get_all_saves_for_world(current_world.id)
	for save in available_saves:
		var display_text = "%s (Zone: %s)" % [save.player_name, save.current_region_id if save.current_region_id != "" else "Start"]
		save_list.add_item(display_text)

func _on_save_selected(index: int):
	selected_save = available_saves[index]
	_update_ui()

func _on_empty_clicked(_at_position: Vector2, _mouse_button_index: int):
	save_list.deselect_all()
	selected_save = null
	_update_ui()

func _update_ui():
	delete_button.disabled = (selected_save == null)
	start_button.disabled = (selected_save == null)
	create_button.disabled = new_player_name.text.strip_edges() == ""

func _on_name_changed(_new_text: String):
	_update_ui()

func _on_delete_pressed():
	if selected_save:
		AssetManager.delete_player_data(selected_save.save_id)
		_refresh_save_list()

func _on_start_pressed():
	if selected_save:
		if selected_save.current_region_id == "" and current_world and current_world.zones.size() > 0:
			selected_save.current_region_id = current_world.zones[0].id
			AssetManager.save_player_data(selected_save)
		GameManager.current_save = selected_save
		_go_to_game()

func _on_create_pressed():
	if current_world:
		var new_save = PlayerSaveData.new()
		new_save.save_id = str(Time.get_unix_time_from_system()) + "_" + str(randi() % 1000)
		new_save.world_id = current_world.id
		new_save.player_name = new_player_name.text.strip_edges()
		
		# Set initial region if available
		if current_world.zones.size() > 0:
			new_save.current_region_id = current_world.zones[0].id
			
		AssetManager.save_player_data(new_save)
		GameManager.current_save = new_save
		_go_to_game()

func _go_to_game():
	if GameManager.current_save and GameManager.current_save.party_pokemon_ids.is_empty():
		get_tree().change_scene_to_file("res://ui/starter_selection.tscn")
	else:
		get_tree().change_scene_to_file("res://world/zone_level.tscn")

func _on_back_pressed():
	GameManager.current_world = null
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")

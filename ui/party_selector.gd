extends Control

@onready var pokedex_list = $MarginContainer/VBoxContainer/HBoxContainer/PokedexPanel/VBoxContainer/PokedexList
@onready var add_player_btn = $MarginContainer/VBoxContainer/HBoxContainer/PokedexPanel/VBoxContainer/Buttons/AddToPlayerBtn
@onready var add_enemy_btn = $MarginContainer/VBoxContainer/HBoxContainer/PokedexPanel/VBoxContainer/Buttons/AddToEnemyBtn

@onready var player_list = $MarginContainer/VBoxContainer/HBoxContainer/PartiesPanel/VBoxContainer/PlayerList
@onready var enemy_list = $MarginContainer/VBoxContainer/HBoxContainer/PartiesPanel/VBoxContainer/EnemyList

@onready var clear_player_btn = $MarginContainer/VBoxContainer/HBoxContainer/PartiesPanel/VBoxContainer/ClearPlayerBtn
@onready var clear_enemy_btn = $MarginContainer/VBoxContainer/HBoxContainer/PartiesPanel/VBoxContainer/ClearEnemyBtn

@onready var back_btn = $MarginContainer/VBoxContainer/ActionButtons/BackBtn
@onready var start_battle_btn = $MarginContainer/VBoxContainer/ActionButtons/StartBattleBtn

var world: GameWorldData
var default_icon = load("res://icon.svg")

var player_party: Array[PokemonData] = []
var enemy_party: Array[PokemonData] = []

func _ready():
	world = GameManager.current_world
	if not world:
		print("Error: No current world set for Party Selector.")
		return
		
	_populate_pokedex()
	
	add_player_btn.pressed.connect(_on_add_player_pressed)
	add_enemy_btn.pressed.connect(_on_add_enemy_pressed)
	clear_player_btn.pressed.connect(_on_clear_player_pressed)
	clear_enemy_btn.pressed.connect(_on_clear_enemy_pressed)
	back_btn.pressed.connect(_on_back_pressed)
	start_battle_btn.pressed.connect(_on_start_battle_pressed)

func _populate_pokedex():
	pokedex_list.clear()
	for p in world.pokedex:
		var icon = p.image_texture if p.image_texture else default_icon
		pokedex_list.add_item(p.name, icon)

func _on_add_player_pressed():
	if player_party.size() >= 6: return
	var selected = pokedex_list.get_selected_items()
	if selected.is_empty(): return
	var p = world.pokedex[selected[0]]
	player_party.append(p)
	_update_party_lists()

func _on_add_enemy_pressed():
	if enemy_party.size() >= 6: return
	var selected = pokedex_list.get_selected_items()
	if selected.is_empty(): return
	var p = world.pokedex[selected[0]]
	enemy_party.append(p)
	_update_party_lists()

func _update_party_lists():
	player_list.clear()
	for p in player_party:
		player_list.add_item(p.name, p.image_texture if p.image_texture else default_icon)
		
	enemy_list.clear()
	for p in enemy_party:
		enemy_list.add_item(p.name, p.image_texture if p.image_texture else default_icon)

func _on_clear_player_pressed():
	player_party.clear()
	_update_party_lists()

func _on_clear_enemy_pressed():
	enemy_party.clear()
	_update_party_lists()

func _on_back_pressed():
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")

func _on_start_battle_pressed():
	if player_party.is_empty() or enemy_party.is_empty():
		print("Both parties must have at least 1 Pokemon!")
		return
		
	# Store the selected parties globally for the next scene
	GameManager.player_combat_party = player_party
	GameManager.enemy_combat_party = enemy_party
	
	get_tree().change_scene_to_file("res://ui/combat_screen.tscn")

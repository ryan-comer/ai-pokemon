extends Control

@onready var pokemon_list = $HBoxContainer/ListPanel/VBoxContainer/PokemonList
@onready var back_button = $HBoxContainer/ListPanel/VBoxContainer/BackButton
@onready var image_rect = $HBoxContainer/DetailPanel/VBoxContainer/HBoxContainer/ImageRect
@onready var stats_label = $HBoxContainer/DetailPanel/VBoxContainer/HBoxContainer/StatsLabel
@onready var desc_label = $HBoxContainer/DetailPanel/VBoxContainer/DescLabel

var current_world: GameWorldData
var default_icon = load("res://icon.svg")

func _ready():
	back_button.pressed.connect(_on_back_pressed)
	pokemon_list.item_selected.connect(_on_pokemon_selected)
	pokemon_list.fixed_icon_size = Vector2(64, 64)
	
	current_world = GameManager.current_world
	if current_world:
		_populate_list()
	else:
		stats_label.text = "Error: No game world selected."

func _populate_list():
	pokemon_list.clear()
	for p in current_world.pokedex:
		var icon = p.image_texture if p.image_texture else default_icon
		pokemon_list.add_item(p.name, icon)

func _on_pokemon_selected(index: int):
	if not current_world or index < 0 or index >= current_world.pokedex.size():
		return
		
	var p = current_world.pokedex[index]
	
	image_rect.texture = p.image_texture if p.image_texture else default_icon
	
	desc_label.text = p.description
	
	var stats = "[b]%s[/b] (ID: %s)\n" % [p.name, p.id]
	stats += "Types: %s\n\n" % str(p.types)
	
	stats += "HP: %d\n" % p.hp
	stats += "Attack: %d\n" % p.attack
	stats += "Defense: %d\n" % p.defense
	stats += "Sp. Attack: %d\n" % p.special_attack
	stats += "Sp. Defense: %d\n" % p.special_defense
	stats += "Speed: %d\n\n" % p.speed
	
	if not p.evolves_to.is_empty():
		# Try to look up the name of the evolution if we can
		var evo_name = p.evolves_to
		for other in current_world.pokedex:
			if other.id == p.evolves_to:
				evo_name = other.name
				break
				
		stats += "Evolves to: %s\n" % evo_name
		stats += "Requirement: %s\n" % p.evolution_requirements
		
	stats_label.text = stats

func _on_back_pressed():
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")

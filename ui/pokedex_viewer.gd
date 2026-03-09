extends Control

@onready var pokemon_list = $HBoxContainer/ListPanel/VBoxContainer/PokemonList
@onready var moves_list = $HBoxContainer/ListPanel/VBoxContainer/MovesList
@onready var view_toggle_btn = $HBoxContainer/ListPanel/VBoxContainer/ViewToggleButton
@onready var back_button = $HBoxContainer/ListPanel/VBoxContainer/BackButton
@onready var image_rect = $HBoxContainer/DetailPanel/VBoxContainer/HBoxContainer/ImageRect
@onready var stats_label = $HBoxContainer/DetailPanel/VBoxContainer/HBoxContainer/StatsLabel
@onready var desc_label = $HBoxContainer/DetailPanel/VBoxContainer/DescLabel

var current_world: GameWorldData
var default_icon = load("res://icon.svg")

func _ready():
	back_button.pressed.connect(_on_back_pressed)
	view_toggle_btn.pressed.connect(_on_view_toggle)
	pokemon_list.item_selected.connect(_on_pokemon_selected)
	moves_list.item_selected.connect(_on_move_selected)
	pokemon_list.fixed_icon_size = Vector2(64, 64)
	
	current_world = GameManager.current_world
	if current_world:
		_populate_list()
	else:
		stats_label.text = "Error: No game world selected."

func _populate_list():
	pokemon_list.clear()
	moves_list.clear()
	
	for p in current_world.pokedex:
		var icon = p.image_texture if p.image_texture else default_icon
		pokemon_list.add_item(p.name, icon)
		
	for a in current_world.moves:
		moves_list.add_item(a.get("name", "Unknown"))

var viewing_pokemon = true

func _on_view_toggle():
	viewing_pokemon = !viewing_pokemon
	if viewing_pokemon:
		view_toggle_btn.text = "Switch to Moves"
		pokemon_list.show()
		moves_list.hide()
		image_rect.show()
		stats_label.text = "Select a Pokemon to view details."
		desc_label.text = ""
	else:
		view_toggle_btn.text = "Switch to Pokemon"
		pokemon_list.hide()
		moves_list.show()
		image_rect.hide()
		stats_label.text = "Select a Move to view details."
		desc_label.text = ""

func _on_move_selected(index: int):
	if not current_world or index < 0 or index >= current_world.moves.size(): return
	var a = current_world.moves[index]
	
	var stats = "[color=#4a90e2][b]%s[/b][/color] (ID: %s)\n\n" % [a.get("name", ""), a.get("id", "")]
	stats += "[b]Type:[/b] %s\n" % a.get("type", "Normal")
	stats += "[b]Power:[/b] %s  [b]Accuracy:[/b] %s\n\n" % [str(a.get("power", 0)), str(a.get("accuracy", 100))]
	stats += "[b]Description:[/b]\n"
	stats += "[color=#cccccc]%s[/color]\n\n" % a.get("description", "")
	
	var effects = a.get("effects", [])
	if not effects.is_empty():
		var json = JSON.stringify(effects, "  ")
		stats += "[color=#aaeeaa][b]DSL Ruleset:[/b][/color]\n" + json + "\n\n"
	
	# Find pokemon that have this move in their movepool
	var mons_with_move = []
	for p in current_world.pokedex:
		for mp in p.movepool:
			if typeof(mp) == TYPE_DICTIONARY and mp.get("move_id", "") == a.get("id", ""):
				var m_name = p.name + " (Lv. " + str(mp.get("level", 1)) + ")"
				mons_with_move.append(m_name)
				break
			
	if mons_with_move.size() > 0:
		stats += "[color=#e2904a][b]Learned By:[/b][/color]\n"
		for m in mons_with_move:
			stats += "• %s\n" % m
	else:
		stats += "[i]No known Pokemon learn this move.[/i]\n"
		
	stats_label.text = stats
	desc_label.text = ""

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
	
	stats += "[color=#4a90e2][b]Level-Up Movepool:[/b][/color]\n"
	if p.movepool.size() == 0:
		stats += "[i]None[/i]\n"
	else:
		# Copy the movepool to an array of dicts so we can sort it by level
		var sorted_movepool = []
		for map in p.movepool:
			if typeof(map) == TYPE_DICTIONARY:
				sorted_movepool.append(map)
				
		sorted_movepool.sort_custom(func(a,b): return a.get("level", 1) < b.get("level", 1))
		
		for mp in sorted_movepool:
			var move_id = mp.get("move_id", "")
			var lvl = mp.get("level", 1)
			
			var mname = move_id
			var mtype = "???"
			var mpow = 0
			var macc = 100
			
			# Lookup in world moves
			for w_move in current_world.moves:
				if w_move.get("id", "") == move_id:
					mname = w_move.get("name", move_id)
					mtype = w_move.get("type", "???")
					mpow = w_move.get("power", 0)
					macc = w_move.get("accuracy", 100)
					break
			
			var pow_str = str(mpow) if mpow > 0 else "-"
			var acc_str = str(macc) if macc > 0 else "-"
			stats += "• [b]Lv. %d[/b] - %s [color=#a0a0a0](%s | Pow: %s | Acc: %s)[/color]\n" % [lvl, mname, mtype, pow_str, acc_str]
	stats += "\n"
	
	if not p.evolves_to.is_empty():
		# Try to look up the name of the evolution if we can
		var evo_name = p.evolves_to
		for other in current_world.pokedex:
			if other.id == p.evolves_to:
				evo_name = other.name
				break
				
		stats += "[color=#e2904a][b]Evolves to:[/b][/color] %s\n" % evo_name
		stats += "[color=#e2904a][b]Requirement:[/b][/color] %s\n" % p.evolution_requirements
		
	stats_label.text = stats

func _on_back_pressed():
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")

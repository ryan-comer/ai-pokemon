extends Control

@onready var back_btn = $Panel/MarginContainer/VBoxContainer/HBoxContainer/BackBtn
@onready var title_label = $Panel/MarginContainer/VBoxContainer/HBoxContainer/Title
@onready var data_tree = $Panel/MarginContainer/VBoxContainer/ContentSplit/DataTree
@onready var detail_text = $Panel/MarginContainer/VBoxContainer/ContentSplit/DetailPanel/MarginContainer/RichTextLabel

func _ready():
	back_btn.pressed.connect(func(): get_tree().change_scene_to_file("res://ui/main_menu.tscn"))
	data_tree.item_selected.connect(_on_tree_item_selected)
	_populate_tree()

func _populate_tree():
	var world = GameManager.current_world
	if not world:
		title_label.text = "No World Loaded!"
		return
		
	title_label.text = "World Data Debugger: " + world.name
	data_tree.clear()
	
	var root = data_tree.create_item()
	data_tree.hide_root = true
	
	# 1. Story & Narrative
	var story_root = data_tree.create_item(root)
	story_root.set_text(0, "Narrative Overview")
	var story_content = "[b]Theme Prompt:[/b]\n[color=#4a90e2]%s[/color]\n\n" % world.theme_prompt
	story_content += "[b]Core Premise:[/b]\n%s\n\n" % world.description
	story_content += "[b]Track A (Personal Quest):[/b]\n%s\n\n" % world.track_a_personal_quest
	story_content += "[b]Track B (Disruptor):[/b]\n%s\n\n" % world.track_b_disruptor
	story_content += "[b]Plot Summary:[/b]\n%s\n\n" % world.plot_summary
	
	story_content += "[color=#ffcc00][b]--- Narrative Structure ---[/b][/color]\n"
	
	story_content += "[b]Intersection Events:[/b]\n"
	if world.intersection_events.is_empty():
		story_content += "- None defined.\n"
	else:
		for ra in world.intersection_events:
			story_content += "- %s\n" % ra
	
	story_content += "\n[b]Convergence Point:[/b]\n%s\n\n" % world.convergence_point
	story_content += "[b]Resolution:[/b]\n%s" % world.resolution
	story_root.set_metadata(0, story_content)
	
	# 2. Characters
	var chars_root = data_tree.create_item(root)
	chars_root.set_text(0, "Major Characters")
	for c in world.major_characters:
		var char_item = data_tree.create_item(chars_root)
		char_item.set_text(0, c.name)
		var char_content = "[color=#4a90e2][b]%s[/b][/color]\n[b]Role:[/b] %s\n\n" % [c.name, c.role]
		char_content += "[b]Motivation:[/b]\n%s\n\n" % c.motivation
		char_content += "[b]Fatal Flaw:[/b]\n%s\n\n" % c.flaw
		char_content += "[b]Description:[/b]\n%s" % c.dialog_tree.get("description", "No description provided.")
		char_item.set_metadata(0, char_content)
	
	# 3. Zones & Connections
	var zones_root = data_tree.create_item(root)
	zones_root.set_text(0, "Zones Graph")
	var map_pokemon = _map_pokemon_data(world.pokedex)
	
	for z in world.zones:
		var zone_item = data_tree.create_item(zones_root)
		var type_str = ["Town/City", "Route", "Dungeon"][z.zone_type]
		zone_item.set_text(0, "%s (%s)" % [z.name, type_str])
		
		var z_content = "[color=#4a90e2][b]%s[/b][/color]\n" % z.name
		z_content += "[b]ID:[/b] %s\n" % z.id
		z_content += "[b]Type:[/b] %s\n\n" % type_str
		z_content += "[b]Description:[/b]\n%s\n\n" % z.description
		z_content += "[b]Narrative Purpose:[/b]\n%s\n\n" % z.narrative_purpose
		z_content += "[b]Apex Objective:[/b]\n%s\n\n" % z.apex_objective
		z_content += "[b]Validation Token:[/b]\n%s\n\n" % z.validation_token
		
		z_content += "[color=#ffcc00][b]Landmarks:[/b][/color]\n"
		if z.landmarks.is_empty():
			z_content += "- None\n\n"
		else:
			for lm in z.landmarks:
				z_content += "- %s\n" % lm
			z_content += "\n"
		
		z_content += "[color=#ffcc00][b]Connected Regions:[/b][/color]\n"
		if z.connected_regions.is_empty():
			z_content += "- None\n"
		else:
			for conn in z.connected_regions:
				var target_name = _get_zone_name(world.zones, conn)
				z_content += "- %s (%s)\n" % [target_name, conn]
				
		z_content += "\n[color=#aaeeaa][b]Wild Encounters (Levels %d-%d):[/b][/color]\n" % [z.base_level, z.max_level]
		if z.possible_encounters.is_empty() or z.zone_type == 0:
			z_content += "- None (Safe Zone)\n"
		else:
			for enc_id in z.possible_encounters:
				if map_pokemon.has(enc_id):
					var p = map_pokemon[enc_id]
					var types = ", ".join(p.types)
					z_content += "- %s ([color=#aaaaaa]%s[/color])\n" % [p.name, types]
				else:
					z_content += "- Unknown Pokemon ID: %s\n" % enc_id
					
		var zone_data = AssetManager.load_zone_data(z.id, world.id)
		if zone_data:
			z_content += "\n[color=#ffaa00][b]NPCs (Exterior):[/b][/color]\n"
			if zone_data.npcs.is_empty():
				z_content += "- None\n"
			else:
				for npc in zone_data.npcs:
					z_content += "- [b]%s[/b] (%s): \"%s\"\n" % [npc.name, npc.movement_type, npc.dialog]
					z_content += "  - [i]Goals:[/i] %s\n" % npc.goals
					z_content += "  - [i]Relationships:[/i] %s\n" % npc.relationships
					z_content += "  - [i]Relevance:[/i] %s\n" % npc.story_relevance
					
			z_content += "\n[color=#ffaa00][b]Buildings & Interiors:[/b][/color]\n"
			if zone_data.buildings.is_empty():
				z_content += "- None\n"
			else:
				for b in zone_data.buildings:
					z_content += "- [b]%s[/b] (%dx%d)\n" % [b.name, b.width_tiles, b.height_tiles]
					for npc in b.npcs:
						z_content += "  - [b]NPC:[/b] %s: \"%s\"\n" % [npc.name, npc.dialog]
						z_content += "    - [i]Goals:[/i] %s\n" % npc.goals
						z_content += "    - [i]Relationships:[/i] %s\n" % npc.relationships
						z_content += "    - [i]Relevance:[/i] %s\n" % npc.story_relevance
		
		zone_item.set_metadata(0, z_content)

func _get_zone_name(zones: Array[RegionData], search_id: String) -> String:
	for z in zones:
		if z.id == search_id: return z.name
	return "Unknown Region"

func _map_pokemon_data(pokedex: Array[PokemonData]) -> Dictionary:
	var dict = {}
	for p in pokedex:
		dict[p.id] = p
	return dict

func _on_tree_item_selected():
	var item = data_tree.get_selected()
	if item and item.get_metadata(0) != null:
		detail_text.text = item.get_metadata(0)
	else:
		detail_text.text = ""

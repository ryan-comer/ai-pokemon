extends Control

signal starter_chosen

@onready var container = $MarginContainer/VBoxContainer/HBoxContainer
@onready var detail_panel = $MarginContainer/VBoxContainer/DetailPanel
@onready var pokemon_name = $MarginContainer/VBoxContainer/DetailPanel/VBoxContainer/NameLabel
@onready var pokemon_desc = $MarginContainer/VBoxContainer/DetailPanel/VBoxContainer/DescLabel
@onready var pokemon_stats = $MarginContainer/VBoxContainer/DetailPanel/VBoxContainer/StatsLabel
@onready var choose_button = $MarginContainer/VBoxContainer/DetailPanel/VBoxContainer/ChooseButton

var starters: Array[PokemonData] = []
var selected_starter: PokemonData = null

func _ready():
	detail_panel.hide()
	choose_button.pressed.connect(_on_choose_pressed)
	_pick_starters()
	_build_ui()
	GameManager.is_in_dialogue = true # Block player movement

func _pick_starters():
	var world = GameManager.current_world
	if not world or world.pokedex.is_empty(): return
	
	for p in world.pokedex:
		if p.is_starter:
			starters.append(p)
			if starters.size() >= 3:
				break
				
	# Fallback if the LLM completely failed to flag any starters
	if starters.size() < 3:
		var evolutions = {}
		for p in world.pokedex:
			if p.evolves_to != "":
				evolutions[p.evolves_to] = true
		for p in world.pokedex:
			if not evolutions.has(p.id) and not starters.has(p):
				starters.append(p)
				if starters.size() >= 3:
					break

func _build_ui():
	for child in container.get_children():
		child.queue_free()
		
	for p in starters:
		var btn = Button.new()
		btn.custom_minimum_size = Vector2(250, 400)
		
		var vbox = VBoxContainer.new()
		vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		vbox.alignment = BoxContainer.ALIGNMENT_CENTER
		vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
		
		if p.image_texture:
			var tr = TextureRect.new()
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.custom_minimum_size = Vector2(200, 200)
			tr.texture = p.image_texture
			tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
			vbox.add_child(tr)
			
		var lbl = Label.new()
		lbl.text = p.name + " Lv. 5\n" + "/".join(p.types)
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 24)
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(lbl)
		
		btn.pressed.connect(_on_starter_clicked.bind(p))
		btn.add_child(vbox)
		container.add_child(btn)

func _on_starter_clicked(p: PokemonData):
	selected_starter = p
	pokemon_name.text = p.name + " Lv. 5 (" + "/".join(p.types) + ")"
	var d = p.description.replace("<br>", "\n").replace("\\n", "\n").replace("<b>", "[b]").replace("</b>", "[/b]").replace("<i>", "[i]").replace("</i>", "[/i]")
	pokemon_desc.text = "[center]" + d + "[/center]"
	
	var c_mon = CombatPokemon.new(p, 5)
	var stats = "HP: %d | ATK: %d | DEF: %d | SPA: %d | SPD: %d | SPE: %d" % [c_mon.max_hp, c_mon.attack, c_mon.defense, c_mon.sp_attack, c_mon.sp_defense, c_mon.speed]
	pokemon_stats.text = stats
	
	detail_panel.show()

func _on_choose_pressed():
	if not selected_starter or not GameManager.current_save: return
	
	GameManager.current_save.party_pokemon_ids.append(selected_starter.id)
	AssetManager.save_player_data(GameManager.current_save)
	
	GameManager.is_in_dialogue = false
	starter_chosen.emit()
	queue_free()

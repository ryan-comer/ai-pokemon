extends Control

@onready var pokemon_list = $MarginContainer/HBoxContainer/ListScroll/PokemonList
@onready var detail_panel = $MarginContainer/HBoxContainer/DetailPanel
@onready var p_name = $MarginContainer/HBoxContainer/DetailPanel/VBoxContainer/NameLabel
@onready var p_stats = $MarginContainer/HBoxContainer/DetailPanel/VBoxContainer/StatsLabel
@onready var p_moves_list = $MarginContainer/HBoxContainer/DetailPanel/VBoxContainer/MovesScroll/MovesList
@onready var close_btn = $MarginContainer/HBoxContainer/DetailPanel/VBoxContainer/CloseButton

func _ready():
	close_btn.pressed.connect(func(): hide())
	detail_panel.hide()
	
func setup_party():
	for child in pokemon_list.get_children():
		child.queue_free()
	detail_panel.hide()
	
	if not GameManager.current_save: return
	
	for pid in GameManager.current_save.party_pokemon_ids:
		var p: PokemonData = null
		if GameManager.current_world:
			for pokedex_entry in GameManager.current_world.pokedex:
				if pokedex_entry.id == pid:
					p = pokedex_entry
					break
					
		if p:
			var btn = Button.new()
			btn.custom_minimum_size = Vector2(0, 100)
			var hbox = HBoxContainer.new()
			hbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 8)
			hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
			btn.add_child(hbox)
			
			if p.image_texture:
				var tr = TextureRect.new()
				tr.texture = p.image_texture
				tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				tr.custom_minimum_size = Vector2(80, 80)
				tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
				hbox.add_child(tr)
				
			var lbl = Label.new()
			lbl.text = p.name + " Lv. 5 (" + "/".join(p.types) + ")"
			lbl.add_theme_font_size_override("font_size", 24)
			lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			hbox.add_child(lbl)
			
			btn.pressed.connect(_on_pokemon_selected.bind(p))
			pokemon_list.add_child(btn)

func _on_pokemon_selected(p: PokemonData):
	var c_mon = CombatPokemon.new(p, 5)
	if GameManager.current_world:
		c_mon.assign_moves_from_world(GameManager.current_world)
		
	p_name.text = p.name + " Lv. 5 (" + "/".join(p.types) + ")"
	p_stats.text = "HP: %d | ATK: %d | DEF: %d | SPA: %d | SPD: %d | SPE: %d" % [c_mon.max_hp, c_mon.attack, c_mon.defense, c_mon.sp_attack, c_mon.sp_defense, c_mon.speed]
	
	for child in p_moves_list.get_children():
		child.queue_free()
		
	for move_data in c_mon.known_moves:
		if move_data:
			var pow_val = move_data.get("power", 0)
			var pow_str = str(pow_val) if pow_val > 0 else "-"
			var acc_val = move_data.get("accuracy", 100)
			var acc_str = str(acc_val) if acc_val > 0 else "-"
			
			var btn_text = "%s (%s | Pow: %s | Acc: %s)" % [
				move_data.get("name", "Unknown"), 
				move_data.get("type", "Normal"), 
				pow_str, 
				acc_str
			]
			
			var move_vbox = VBoxContainer.new()
			p_moves_list.add_child(move_vbox)
			
			var btn = Button.new()
			btn.text = btn_text
			btn.add_theme_font_size_override("font_size", 20)
			btn.custom_minimum_size = Vector2(0, 40)
			move_vbox.add_child(btn)
			
			var detail_rt = RichTextLabel.new()
			detail_rt.bbcode_enabled = true
			detail_rt.fit_content = true
			var desc = move_data.get("description", "").replace("<br>", "\n").replace("\\n", "\n").replace("<b>", "[b]").replace("</b>", "[/b]").replace("<i>", "[i]").replace("</i>", "[/i]")
			var effects = move_data.get("effects", [])
			if not effects.is_empty():
				var json = JSON.stringify(effects, "  ")
				desc += "\n\n[color=#ffffff][b]DSL Ruleset:[/b][/color]\|n" + json.replace("\n", "|n") # Encode newlines to avoid RTF breakages before setting bbcode
			
			detail_rt.text = "[color=#cccccc]%s[/color]" % desc.replace("|n", "\n")
			detail_rt.add_theme_font_size_override("normal_font_size", 18)
			detail_rt.hide()
			
			var margin = MarginContainer.new()
			margin.add_theme_constant_override("margin_left", 16)
			margin.add_theme_constant_override("margin_bottom", 8)
			margin.add_child(detail_rt)
			move_vbox.add_child(margin)
			
			btn.pressed.connect(func(): detail_rt.visible = !detail_rt.visible)
			
	detail_panel.show()

func _find_move(move_id: String) -> Dictionary:
	if GameManager.current_world:
		for m in GameManager.current_world.moves:
			if m.get("id", "") == move_id:
				return m
	return {}

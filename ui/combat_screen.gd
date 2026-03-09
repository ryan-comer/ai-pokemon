extends Control

@onready var enemy_sprite = $BattleArea/EnemySprite
@onready var enemy_name_label = $BattleArea/EnemyInfo/VBoxContainer/NameLabel
@onready var enemy_hp_bar = $BattleArea/EnemyInfo/VBoxContainer/HPBar

@onready var player_sprite = $BattleArea/PlayerSprite
@onready var player_name_label = $BattleArea/PlayerInfo/VBoxContainer/NameLabel
@onready var player_hp_bar = $BattleArea/PlayerInfo/VBoxContainer/HPBar
@onready var player_hp_label = $BattleArea/PlayerInfo/VBoxContainer/HPLabel

@onready var combat_log = $BottomUI/LogPanel/MarginContainer/CombatLog
@onready var main_action_menu = $BottomUI/ActionPanel/MarginContainer/Menus/MainActionMenu
@onready var fight_btn = $BottomUI/ActionPanel/MarginContainer/Menus/MainActionMenu/FightBtn
@onready var run_btn = $BottomUI/ActionPanel/MarginContainer/Menus/MainActionMenu/RunBtn

@onready var moves_menu = $BottomUI/ActionPanel/MarginContainer/Menus/MovesMenu
@onready var move_btns = [
	$BottomUI/ActionPanel/MarginContainer/Menus/MovesMenu/MovesGrid/Move1Btn,
	$BottomUI/ActionPanel/MarginContainer/Menus/MovesMenu/MovesGrid/Move2Btn,
	$BottomUI/ActionPanel/MarginContainer/Menus/MovesMenu/MovesGrid/Move3Btn,
	$BottomUI/ActionPanel/MarginContainer/Menus/MovesMenu/MovesGrid/Move4Btn
]
@onready var cancel_moves_btn = $BottomUI/ActionPanel/MarginContainer/Menus/MovesMenu/CancelMovesBtn

@onready var move_detail_menu = $BottomUI/ActionPanel/MarginContainer/Menus/MoveDetailMenu
@onready var move_stats_label = $BottomUI/ActionPanel/MarginContainer/Menus/MoveDetailMenu/MoveStatsLabel
@onready var cancel_detail_btn = $BottomUI/ActionPanel/MarginContainer/Menus/MoveDetailMenu/HBoxContainer/CancelDetailBtn
@onready var pokemon_btn = $BottomUI/ActionPanel/MarginContainer/Menus/MainActionMenu/PokemonBtn
@onready var pokemon_menu = $BottomUI/ActionPanel/MarginContainer/Menus/PokemonMenu
@onready var pokemon_list = $BottomUI/ActionPanel/MarginContainer/Menus/PokemonMenu/PokemonList
@onready var cancel_pokemon_btn = $BottomUI/ActionPanel/MarginContainer/Menus/PokemonMenu/CancelPokemonBtn

@onready var pokemon_detail_menu = $BottomUI/ActionPanel/MarginContainer/Menus/PokemonDetailMenu
@onready var pd_icon = $BottomUI/ActionPanel/MarginContainer/Menus/PokemonDetailMenu/HBox/IconRect
@onready var pd_stats = $BottomUI/ActionPanel/MarginContainer/Menus/PokemonDetailMenu/HBox/StatsLabel
@onready var pd_moves = $BottomUI/ActionPanel/MarginContainer/Menus/PokemonDetailMenu/HBox/MovesLabel
@onready var pd_back_btn = $BottomUI/ActionPanel/MarginContainer/Menus/PokemonDetailMenu/CancelDetailBtn

@onready var activate_move_btn = $BottomUI/ActionPanel/MarginContainer/Menus/MoveDetailMenu/HBoxContainer/ActivateMoveBtn
@onready var end_battle_btn = $EndBattleBtn

var combat_manager: CombatManager
var default_icon = load("res://icon.svg")

func _ready():
	combat_manager = CombatManager.new()
	add_child(combat_manager)
	
	combat_manager.log_message.connect(_on_log_message)
	combat_manager.health_changed.connect(_on_health_changed)
	combat_manager.pokemon_fainted.connect(_on_pokemon_fainted)
	combat_manager.combat_ended.connect(_on_combat_ended)
	
	EventBus.on_attack_started.connect(_on_attack_started)
	
	end_battle_btn.pressed.connect(func():
		if GameManager.current_save != null:
			get_tree().change_scene_to_file("res://world/zone_level.tscn")
		else:
			get_tree().change_scene_to_file("res://ui/main_menu.tscn")
	)
	
	fight_btn.pressed.connect(_show_moves_menu)
	pokemon_btn.pressed.connect(_show_pokemon_menu)
	pokemon_btn.disabled = false
	run_btn.pressed.connect(func(): _on_log_message("Can't escape!"))
	
	cancel_moves_btn.pressed.connect(_show_main_menu)
	cancel_detail_btn.pressed.connect(_show_moves_menu)
	activate_move_btn.pressed.connect(_on_activate_move)
	
	cancel_pokemon_btn.pressed.connect(_show_main_menu)
	pokemon_list.item_selected.connect(_on_pokemon_selected)
	pd_back_btn.pressed.connect(_show_pokemon_menu)
	
	for i in range(4):
		move_btns[i].pressed.connect(func(): _on_move_btn_pressed(i))
	
	_show_main_menu()
	_initialize_match()

func _initialize_match():
	var world = GameManager.current_world
	if not world: return
	
	var raw_p_party = GameManager.player_combat_party
	var raw_e_party = GameManager.enemy_combat_party
	  
	if raw_p_party.is_empty() or raw_e_party.is_empty():
		_on_log_message("Error: Not enough Pokemon to battle!")
		return
		
	var c_p_party: Array[CombatPokemon] = []
	for p in raw_p_party:
		var c_mon = CombatPokemon.new(p, 5) # Default Player Pokemon to level 5
		c_mon.assign_moves_from_world(world)
		c_p_party.append(c_mon)
		
	var enemy_level = 5
	if GameManager.current_save and GameManager.current_region:
		enemy_level = randi_range(GameManager.current_region.base_level, GameManager.current_region.max_level)
		
	var c_e_party: Array[CombatPokemon] = []
	for e in raw_e_party:
		var c_mon = CombatPokemon.new(e, enemy_level)
		c_mon.assign_moves_from_world(world)
		c_e_party.append(c_mon)
		
	combat_manager.start_combat(c_p_party, c_e_party)
	_update_ui_state()

func _update_ui_state():
	var p_mon = combat_manager.get_active_player()
	var e_mon = combat_manager.get_active_enemy()
	
	if p_mon:
		player_sprite.texture = p_mon.base_data.image_texture if p_mon.base_data.image_texture else default_icon
		var p_status = "  [%s]" % p_mon.status_effect.to_upper() if p_mon.status_effect != "" else ""
		player_name_label.text = "%s Lv.%d%s" % [p_mon.base_data.name, p_mon.level, p_status]
		player_hp_bar.value = p_mon.get_health_percent() * 100.0
		player_hp_label.text = "%d / %d" % [p_mon.current_hp, p_mon.max_hp]
		
		# Update actions
		for i in range(4):
			if i < p_mon.known_moves.size():
				var m = p_mon.known_moves[i]
				move_btns[i].text = m.get("name", "Unknown")
				move_btns[i].disabled = false
			else:
				move_btns[i].text = "-"
				move_btns[i].disabled = true
	
	if e_mon:
		enemy_sprite.texture = e_mon.base_data.image_texture if e_mon.base_data.image_texture else default_icon
		var e_status = "  [%s]" % e_mon.status_effect.to_upper() if e_mon.status_effect != "" else ""
		enemy_name_label.text = "%s Lv.%d%s" % [e_mon.base_data.name, e_mon.level, e_status]
		enemy_hp_bar.value = e_mon.get_health_percent() * 100.0

func _show_main_menu():
	main_action_menu.show()
	moves_menu.hide()
	move_detail_menu.hide()
	pokemon_menu.hide()
	pokemon_detail_menu.hide()
	
func _show_moves_menu():
	main_action_menu.hide()
	moves_menu.show()
	move_detail_menu.hide()
	pokemon_menu.hide()
	pokemon_detail_menu.hide()

func _show_pokemon_menu():
	main_action_menu.hide()
	moves_menu.hide()
	move_detail_menu.hide()
	pokemon_menu.show()
	pokemon_detail_menu.hide()
	
	pokemon_list.clear()
	for p_mon in combat_manager.player_party:
		var status = (" [%s]" % p_mon.status_effect.to_upper()) if p_mon.status_effect != "" else ""
		var txt = "%s (Lv.%d)%s - HP: %d/%d" % [p_mon.base_data.name, p_mon.level, status, p_mon.current_hp, p_mon.max_hp]
		var icon = p_mon.base_data.image_texture if p_mon.base_data.image_texture else default_icon
		pokemon_list.add_item(txt, icon)
		
func _on_pokemon_selected(idx: int):
	if idx < 0 or idx >= combat_manager.player_party.size(): return
	var p_mon = combat_manager.player_party[idx]
	
	pokemon_menu.hide()
	pokemon_detail_menu.show()
	
	pd_icon.texture = p_mon.base_data.image_texture if p_mon.base_data.image_texture else default_icon
	
	var status = (" [color=#ffcc00][%s][/color]" % p_mon.status_effect.to_upper()) if p_mon.status_effect != "" else ""
	var s_txt = "[color=#4a90e2][b]%s[/b][/color] Lv.%d%s\n" % [p_mon.base_data.name, p_mon.level, status]
	s_txt += "[b]HP:[/b] %d / %d\n" % [p_mon.current_hp, p_mon.max_hp]
	s_txt += "[b]Attack:[/b] %s     [b]Defense:[/b] %s\n" % [_get_stat_string(p_mon, "attack"), _get_stat_string(p_mon, "defense")]
	s_txt += "[b]Sp.Atk:[/b] %s     [b]Sp.Def:[/b] %s\n" % [_get_stat_string(p_mon, "sp_attack"), _get_stat_string(p_mon, "sp_defense")]
	s_txt += "[b]Speed:[/b] %s\n" % _get_stat_string(p_mon, "speed")
	pd_stats.text = s_txt
	
	var m_txt = "[b]Moves:[/b]\n"
	if p_mon.known_moves.is_empty():
		m_txt += "None\n"
	else:
		for m in p_mon.known_moves:
			m_txt += "• %s [color=#aaaaaa](%s)[/color]\n" % [m.get("name", "Unknown"), m.get("type", "Normal")]
	pd_moves.text = m_txt
	
var selected_move_idx: int = -1

func _on_move_btn_pressed(idx: int):
	var p_mon = combat_manager.get_active_player()
	if not p_mon or idx >= p_mon.known_moves.size(): return
	
	selected_move_idx = idx
	var m = p_mon.known_moves[idx]
	
	main_action_menu.hide()
	moves_menu.hide()
	move_detail_menu.show()
	
	var text = "[color=#4a90e2][b]%s[/b][/color]\n" % m.get("name", "Unknown")
	text += "[b]Type:[/b] %s\n" % m.get("type", "Normal")
	text += "[b]Power:[/b] %s     [b]Accuracy:[/b] %s\n" % [str(m.get("power", 0)), str(m.get("accuracy", 100))]
	text += "[color=#cccccc]%s[/color]" % m.get("description", "")
	
	var effects = m.get("effects", [])
	if not effects.is_empty():
		var json = JSON.stringify(effects, "  ")
		text += "\n\n[color=#aaeeaa][b]DSL Ruleset:[/b][/color]\n" + json
		
	move_stats_label.text = text

func _on_activate_move():
	if selected_move_idx == -1: return
	
	_show_main_menu()
	main_action_menu.hide() # Hide everything while attack plays
	
	await combat_manager.execute_turn(selected_move_idx)
	
	if !end_battle_btn.visible:
		_update_ui_state()
		_show_main_menu()

func _on_log_message(msg: String):
	combat_log.text += msg + "\n"

func _on_attack_started(attacker: CombatPokemon, defender: CombatPokemon, move: Dictionary):
	var is_player = (attacker == combat_manager.get_active_player())
	var sprite_to_shake = player_sprite if is_player else enemy_sprite
	
	var tween = create_tween()
	var original_pos = sprite_to_shake.position
	
	var shake_amount = 15.0 if is_player else -15.0
	
	tween.tween_property(sprite_to_shake, "position:x", original_pos.x + shake_amount, 0.05)
	tween.tween_property(sprite_to_shake, "position:x", original_pos.x - shake_amount, 0.05)
	tween.tween_property(sprite_to_shake, "position:x", original_pos.x + shake_amount, 0.05)
	tween.tween_property(sprite_to_shake, "position:x", original_pos.x - shake_amount, 0.05)
	tween.tween_property(sprite_to_shake, "position:x", original_pos.x, 0.05)

func _on_health_changed(is_player: bool, percent: float):
	if is_player:
		var p_mon = combat_manager.get_active_player()
		player_hp_bar.value = percent * 100.0
		if p_mon: player_hp_label.text = "%d / %d" % [p_mon.current_hp, p_mon.max_hp]
	else:
		enemy_hp_bar.value = percent * 100.0

func _on_pokemon_fainted(is_player: bool):
	pass

func _on_combat_ended(player_won: bool):
	if player_won:
		_on_log_message("You won the battle!")
	else:
		_on_log_message("You blacked out!")
		
	for btn in move_btns: btn.disabled = true
	end_battle_btn.show()

func _get_stat_string(p_mon: CombatPokemon, stat_name: String) -> String:
	var base_val = 0
	match stat_name:
		"attack": base_val = p_mon.attack
		"defense": base_val = p_mon.defense
		"sp_attack": base_val = p_mon.sp_attack
		"sp_defense": base_val = p_mon.sp_defense
		"speed": base_val = p_mon.speed
	
	var eff_val = p_mon.get_effective_stat(stat_name)
	var stage = p_mon.stat_stages[stat_name]
	var stage_str = ""
	if stage > 0: stage_str = " [color=#00ff00](+%d)[/color]" % stage
	elif stage < 0: stage_str = " [color=#ff0000](%d)[/color]" % stage
	
	if eff_val > base_val:
		return "[color=#00ff00]%d[/color]%s" % [eff_val, stage_str]
	elif eff_val < base_val:
		return "[color=#ff0000]%d[/color]%s" % [eff_val, stage_str]
	return "%d%s" % [base_val, stage_str]

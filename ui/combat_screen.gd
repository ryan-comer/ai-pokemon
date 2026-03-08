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
	
	end_battle_btn.pressed.connect(func(): get_tree().change_scene_to_file("res://ui/main_menu.tscn"))
	
	fight_btn.pressed.connect(_show_moves_menu)
	run_btn.pressed.connect(func(): _on_log_message("Can't escape!"))
	
	cancel_moves_btn.pressed.connect(_show_main_menu)
	cancel_detail_btn.pressed.connect(_show_moves_menu)
	activate_move_btn.pressed.connect(_on_activate_move)
	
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
		var c_mon = CombatPokemon.new(p, 50)
		c_mon.assign_moves_from_world(world)
		c_p_party.append(c_mon)
		
	var c_e_party: Array[CombatPokemon] = []
	for e in raw_e_party:
		var c_mon = CombatPokemon.new(e, 50)
		c_mon.assign_moves_from_world(world)
		c_e_party.append(c_mon)
		
	combat_manager.start_combat(c_p_party, c_e_party)
	_update_ui_state()

func _update_ui_state():
	var p_mon = combat_manager.get_active_player()
	var e_mon = combat_manager.get_active_enemy()
	
	if p_mon:
		player_sprite.texture = p_mon.base_data.image_texture if p_mon.base_data.image_texture else default_icon
		player_name_label.text = "%s Lv.%d" % [p_mon.base_data.name, p_mon.level]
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
		enemy_name_label.text = "%s Lv.%d" % [e_mon.base_data.name, e_mon.level]
		enemy_hp_bar.value = e_mon.get_health_percent() * 100.0

func _show_main_menu():
	main_action_menu.show()
	moves_menu.hide()
	move_detail_menu.hide()
	
func _show_moves_menu():
	main_action_menu.hide()
	moves_menu.show()
	move_detail_menu.hide()
	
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
	move_stats_label.text = text

func _on_activate_move():
	if selected_move_idx == -1: return
	
	_show_main_menu()
	main_action_menu.hide() # Hide everything while attack plays
	
	combat_manager.execute_turn(selected_move_idx)
	
	# Small delay before letting them click again unless battle is over
	await get_tree().create_timer(1.0).timeout
	if !end_battle_btn.visible:
		_update_ui_state()
		_show_main_menu()

func _on_log_message(msg: String):
	combat_log.text += msg + "\n"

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

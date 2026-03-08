class_name CombatManager
extends Node

signal log_message(msg: String)
signal health_changed(is_player: bool, percent: float)
signal pokemon_fainted(is_player: bool)
signal combat_ended(player_won: bool)

var player_party: Array[CombatPokemon]
var enemy_party: Array[CombatPokemon]

var active_player_idx: int = 0
var active_enemy_idx: int = 0

func start_combat(p_party: Array[CombatPokemon], e_party: Array[CombatPokemon]):
	player_party = p_party
	enemy_party = e_party
	active_player_idx = 0
	active_enemy_idx = 0
	
	log_message.emit("Enemy Trainer sent out %s!" % get_active_enemy().base_data.name)
	log_message.emit("Go! %s!" % get_active_player().base_data.name)

func get_active_player() -> CombatPokemon:
	if active_player_idx < player_party.size(): return player_party[active_player_idx]
	return null

func get_active_enemy() -> CombatPokemon:
	if active_enemy_idx < enemy_party.size(): return enemy_party[active_enemy_idx]
	return null

func execute_turn(player_move_idx: int):
	var p_mon = get_active_player()
	var e_mon = get_active_enemy()
	
	if p_mon == null or e_mon == null: return
	
	var p_move = p_mon.known_moves[player_move_idx] if player_move_idx < p_mon.known_moves.size() else null
	if p_move == null: return
	
	# Enemy selects a random move
	var e_move = e_mon.known_moves[randi() % max(1, e_mon.known_moves.size())] if e_mon.known_moves.size() > 0 else null
	
	# Determine turn order (Speed check)
	# Extremely basic: tie goes to player
	var p_first = p_mon.speed >= e_mon.speed
	
	if p_first:
		_process_attack(p_mon, e_mon, p_move, true)
		if not e_mon.is_fainted() and e_move != null:
			_process_attack(e_mon, p_mon, e_move, false)
	else:
		if e_move != null:
			_process_attack(e_mon, p_mon, e_move, false)
		if not p_mon.is_fainted():
			_process_attack(p_mon, e_mon, p_move, true)
			
	_check_faint_states()

func _process_attack(attacker: CombatPokemon, defender: CombatPokemon, move: Dictionary, is_player_attacking: bool):
	var move_name = move.get("name", "Struggle")
	log_message.emit("%s used %s!" % [attacker.base_data.name, move_name])
	
	var power = move.get("power", 0)
	if power <= 0:
		log_message.emit("It had no effect... (Status moves not fully implemented)")
		return
		
	# Retro rule: Physical/Special determined by Type.
	# Let's mock a simple dictionary.
	var special_types = ["Fire", "Water", "Grass", "Electric", "Ice", "Psychic", "Dragon", "Dark"]
	var m_type = move.get("type", "Normal")
	var is_special = m_type in special_types
	
	var a_stat = attacker.sp_attack if is_special else attacker.attack
	var d_stat = defender.sp_defense if is_special else defender.defense
	
	# Basic Damage Formula
	# Level 50 assumed. (2 * 50 / 5) + 2 = 22
	var dmg = floor(((22.0 * power * (float(a_stat) / float(d_stat))) / 50.0) + 2.0)
	
	# STAB (Same Type Attack Bonus)
	if m_type in attacker.base_data.types:
		dmg = floor(dmg * 1.5)
		
	# Ignoring type effectiveness mechanics for the absolute basic prototype, or mock a simple roll
	# Let's add slight variance (85% to 100%)
	var variance = randf_range(0.85, 1.0)
	dmg = floor(dmg * variance)
	
	if dmg <= 0: dmg = 1
	
	defender.take_damage(dmg)
	health_changed.emit(!is_player_attacking, defender.get_health_percent())

func _check_faint_states():
	var p_faint = get_active_player().is_fainted()
	var e_faint = get_active_enemy().is_fainted()
	
	if p_faint:
		log_message.emit("%s fainted!" % get_active_player().base_data.name)
		pokemon_fainted.emit(true)
		active_player_idx += 1
		if active_player_idx >= player_party.size():
			combat_ended.emit(false)
		else:
			log_message.emit("Go! %s!" % get_active_player().base_data.name)
			
	if e_faint:
		log_message.emit("Foe's %s fainted!" % get_active_enemy().base_data.name)
		pokemon_fainted.emit(false)
		active_enemy_idx += 1
		if active_enemy_idx >= enemy_party.size():
			combat_ended.emit(true)
		else:
			log_message.emit("Enemy Trainer sent out %s!" % get_active_enemy().base_data.name)

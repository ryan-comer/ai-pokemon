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
	
	# Speed check
	var p_first = p_mon.get_effective_stat("speed") >= e_mon.get_effective_stat("speed")
	
	if p_first:
		await _execute_move(p_mon, e_mon, p_move, true)
		if not e_mon.is_fainted() and e_move != null:
			await _execute_move(e_mon, p_mon, e_move, false)
	else:
		if e_move != null:
			await _execute_move(e_mon, p_mon, e_move, false)
		if not p_mon.is_fainted():
			await _execute_move(p_mon, e_mon, p_move, true)
			
	await _process_end_of_turn(p_mon, true)
	if e_mon and not e_mon.is_fainted():
		await _process_end_of_turn(e_mon, false)
			
	await _check_faint_states()
	
	# Pass control back to UI
	EventBus.on_turn_end.emit(get_active_player(), get_active_enemy())

const TYPE_EFFECTIVENESS = {
	"Normal": {"Rock": 0.5, "Ghost": 0.0, "Steel": 0.5},
	"Fire": {"Fire": 0.5, "Water": 0.5, "Grass": 2.0, "Ice": 2.0, "Bug": 2.0, "Rock": 0.5, "Dragon": 0.5, "Steel": 2.0},
	"Water": {"Fire": 2.0, "Water": 0.5, "Grass": 0.5, "Ground": 2.0, "Rock": 2.0, "Dragon": 0.5},
	"Electric": {"Water": 2.0, "Electric": 0.5, "Grass": 0.5, "Ground": 0.0, "Flying": 2.0, "Dragon": 0.5},
	"Grass": {"Fire": 0.5, "Water": 2.0, "Grass": 0.5, "Poison": 0.5, "Ground": 2.0, "Flying": 0.5, "Bug": 0.5, "Rock": 2.0, "Dragon": 0.5, "Steel": 0.5},
	"Ice": {"Fire": 0.5, "Water": 0.5, "Grass": 2.0, "Ice": 0.5, "Ground": 2.0, "Flying": 2.0, "Dragon": 2.0, "Steel": 0.5},
	"Fighting": {"Normal": 2.0, "Ice": 2.0, "Poison": 0.5, "Flying": 0.5, "Psychic": 0.5, "Bug": 0.5, "Rock": 2.0, "Ghost": 0.0, "Dark": 2.0, "Steel": 2.0},
	"Poison": {"Grass": 2.0, "Poison": 0.5, "Ground": 0.5, "Rock": 0.5, "Ghost": 0.5, "Steel": 0.0},
	"Ground": {"Fire": 2.0, "Electric": 2.0, "Grass": 0.5, "Poison": 2.0, "Flying": 0.0, "Bug": 0.5, "Rock": 2.0, "Steel": 2.0},
	"Flying": {"Electric": 0.5, "Grass": 2.0, "Fighting": 2.0, "Bug": 2.0, "Rock": 0.5, "Steel": 0.5},
	"Psychic": {"Fighting": 2.0, "Poison": 2.0, "Psychic": 0.5, "Dark": 0.0, "Steel": 0.5},
	"Bug": {"Fire": 0.5, "Grass": 2.0, "Fighting": 0.5, "Poison": 0.5, "Flying": 0.5, "Psychic": 2.0, "Ghost": 0.5, "Dark": 2.0, "Steel": 0.5},
	"Rock": {"Fire": 2.0, "Ice": 2.0, "Fighting": 0.5, "Ground": 0.5, "Flying": 2.0, "Bug": 2.0, "Steel": 0.5},
	"Ghost": {"Normal": 0.0, "Psychic": 2.0, "Ghost": 2.0, "Dark": 0.5},
	"Dragon": {"Dragon": 2.0, "Steel": 0.5},
	"Dark": {"Fighting": 0.5, "Psychic": 2.0, "Ghost": 2.0, "Dark": 0.5},
	"Steel": {"Fire": 0.5, "Water": 0.5, "Electric": 0.5, "Ice": 2.0, "Rock": 2.0, "Steel": 0.5}
}

func get_type_multiplier(move_type: String, target_types: Array) -> float:
	var mult = 1.0
	if not TYPE_EFFECTIVENESS.has(move_type): return mult
	var matchups = TYPE_EFFECTIVENESS[move_type]
	for t in target_types:
		if matchups.has(t):
			mult *= matchups[t]
	return mult

func _execute_move(attacker: CombatPokemon, defender: CombatPokemon, move: Dictionary, is_player: bool):
	EventBus.on_attack_started.emit(attacker, defender, move)
	
	# Flinch prevents action and clears immediately (volatile status)
	if "flinch" in attacker.volatile_statuses:
		attacker.volatile_statuses.erase("flinch")
		log_message.emit("%s flinched and couldn't move!" % attacker.base_data.name)
		await get_tree().create_timer(1.2).timeout
		return

	if attacker.status_effect == "paralysis" and randf() < 0.25:
		log_message.emit("%s is fully paralyzed!" % attacker.base_data.name)
		await get_tree().create_timer(1.2).timeout
		return
	elif attacker.status_effect == "sleep":
		if randf() < 0.33:
			attacker.status_effect = ""
			log_message.emit("%s woke up!" % attacker.base_data.name)
			await get_tree().create_timer(1.2).timeout
		else:
			log_message.emit("%s is fast asleep." % attacker.base_data.name)
			await get_tree().create_timer(1.2).timeout
			return
	elif attacker.status_effect == "freeze":
		if randf() < 0.20:
			attacker.status_effect = ""
			log_message.emit("%s thawed out!" % attacker.base_data.name)
			await get_tree().create_timer(1.2).timeout
		else:
			log_message.emit("%s is frozen solid!" % attacker.base_data.name)
			await get_tree().create_timer(1.2).timeout
			return
	# Confusion check (volatile status, checked after primary status)
	if "confusion" in attacker.volatile_statuses:
		if randf() < 0.33:
			attacker.volatile_statuses.erase("confusion")
			log_message.emit("%s snapped out of confusion!" % attacker.base_data.name)
			await get_tree().create_timer(1.2).timeout
		else:
			log_message.emit("%s is confused!" % attacker.base_data.name)
			await get_tree().create_timer(1.0).timeout
			if randf() < 0.5:
				# Hit self in confusion: fixed formula using own attack vs own defense
				var conf_dmg = max(1, floor(((2.0 * attacker.level / 5.0 + 2.0) * 40.0 * (float(attacker.get_effective_stat("attack")) / float(attacker.get_effective_stat("defense")))) / 50.0) + 2.0)
				attacker.take_damage(int(conf_dmg))
				EventBus.on_damage_dealt.emit(attacker, int(conf_dmg))
				log_message.emit("It hurt itself in its confusion!")
				health_changed.emit(is_player, attacker.get_health_percent())
				await get_tree().create_timer(1.2).timeout
				return
			
	var move_name = move.get("name", "Struggle")
	log_message.emit("%s used %s!" % [attacker.base_data.name, move_name])
	await get_tree().create_timer(1.2).timeout
	
	var effects = move.get("effects", [])
	
	if effects.is_empty() and move.get("power", 0) > 0:
		print("> DEBUG: No DSL effects found. Using fallback damage calculation.")
		var accuracy = int(move.get("accuracy", 100))
		var stat_acc = max(0.33, min(3.0, attacker.stat_stages.get("accuracy", 0) * 0.33 + 1.0))
		var stat_eva = max(0.33, min(3.0, defender.stat_stages.get("evasion", 0) * 0.33 + 1.0))
		if accuracy > 0 and randf() > (accuracy / 100.0) * (stat_acc / stat_eva):
			log_message.emit("%s's attack missed!" % attacker.base_data.name)
			await get_tree().create_timer(1.2).timeout
		else:
			await _deal_damage(attacker, defender, move, is_player)
		return
		
	# 1. Fire on_use effects
	for eff in effects:
		if eff.get("trigger", "") == "on_use":
			await _evaluate_effect(eff, attacker, defender, move, is_player, 0)
			
	# 2. Roll for accuracy if it's an attack that can miss
	var accuracy = int(move.get("accuracy", 100))
	var stat_acc = max(0.33, min(3.0, attacker.stat_stages.get("accuracy", 0) * 0.33 + 1.0))
	var stat_eva = max(0.33, min(3.0, defender.stat_stages.get("evasion", 0) * 0.33 + 1.0))
	var hits = true
	
	if accuracy > 0:
		var hit_chance = (accuracy / 100.0) * (stat_acc / stat_eva)
		hits = randf() <= hit_chance
		
	if not hits:
		log_message.emit("%s's attack missed!" % attacker.base_data.name)
		await get_tree().create_timer(1.2).timeout
		
		# Fire on_miss effects
		for eff in effects:
			if eff.get("trigger", "") == "on_miss":
				await _evaluate_effect(eff, attacker, defender, move, is_player, 0)
		return
		
	# 3. Hit successful. Fire on_hit effects.
	var damage_dealt = 0
	for eff in effects:
		if eff.get("trigger", "") == "on_hit":
			var dmg = await _evaluate_effect(eff, attacker, defender, move, is_player, damage_dealt)
			if dmg > 0 and eff.get("action", "") == "deal_damage":
				damage_dealt = dmg

func _evaluate_effect(eff: Dictionary, attacker: CombatPokemon, defender: CombatPokemon, move: Dictionary, is_player: bool, last_damage: int) -> int:
	var cond = eff.get("condition", {})
	if cond.has("chance"):
		var chance = float(cond["chance"])
		if randf() > chance: return 0
			
	var action = eff.get("action", "")
	var target_str = eff.get("target", "enemy")
	var target = defender if target_str == "enemy" else attacker
	if target_str == "all_enemies": target = defender
	
	var is_target_player = is_player if target == attacker else !is_player
	
	if action == "deal_damage":
		return await _deal_damage(attacker, target, move, is_player)
	elif action == "apply_status":
		await _apply_status(target, eff.get("status_type", ""), is_target_player)
	elif action == "modify_stat":
		await _modify_stat(target, eff.get("stat", "attack"), int(eff.get("stages", 1)), is_target_player)
	elif action == "heal":
		var percent = float(eff.get("percent", 0.5))
		var heal_amt = max(1, int(target.max_hp * percent))
		target.heal(heal_amt)
		log_message.emit("%s recovered health!" % target.base_data.name)
		health_changed.emit(is_target_player, target.get_health_percent())
		await get_tree().create_timer(1.2).timeout
	elif action == "recoil":
		var percent = float(eff.get("percent", 0.25))
		var recoil_dmg = max(1, int(last_damage * percent))
		target.take_damage(recoil_dmg)
		EventBus.on_damage_dealt.emit(target, recoil_dmg)
		log_message.emit("%s is hit with recoil!" % target.base_data.name)
		health_changed.emit(is_target_player, target.get_health_percent())
		await get_tree().create_timer(1.2).timeout
	elif action == "lifesteal":
		var percent = float(eff.get("percent", 0.5))
		var heal_amt = max(1, int(last_damage * percent))
		target.heal(heal_amt)
		log_message.emit("%s drained health!" % target.base_data.name)
		health_changed.emit(is_target_player, target.get_health_percent())
		await get_tree().create_timer(1.2).timeout
		
	return 0

func _deal_damage(attacker: CombatPokemon, defender: CombatPokemon, move: Dictionary, is_player: bool) -> int:
	var power = int(move.get("power", 0))
	if power <= 0: return 0

	var m_type = move.get("type", "Normal")
	var category = move.get("category", "").to_lower()
	# Use category field if available, otherwise fall back to type-based split
	var is_special: bool
	if category == "special":
		is_special = true
	elif category == "physical":
		is_special = false
	else:
		var special_types = ["Fire", "Water", "Grass", "Electric", "Ice", "Psychic", "Dragon", "Dark"]
		is_special = m_type in special_types

	var a_stat = attacker.get_effective_stat("sp_attack") if is_special else attacker.get_effective_stat("attack")
	var d_stat = defender.get_effective_stat("sp_defense") if is_special else defender.get_effective_stat("defense")
	
	var dmg = floor(((2.0 * attacker.level / 5.0 + 2.0) * power * (float(a_stat) / float(d_stat))) / 50.0) + 2.0
	
	if m_type in attacker.base_data.types:
		dmg = floor(dmg * 1.5)
		
	var type_mult = get_type_multiplier(m_type, defender.base_data.types)
	dmg = floor(dmg * type_mult)
	
	var variance = randf_range(0.85, 1.0)
	dmg = floor(dmg * variance)
	
	if dmg <= 0: dmg = 1
	
	EventBus.on_damage_calculated.emit(attacker, defender, int(dmg), m_type)
	defender.take_damage(int(dmg))
	EventBus.on_damage_dealt.emit(defender, int(dmg))
	health_changed.emit(!is_player, defender.get_health_percent())
	await get_tree().create_timer(1.0).timeout # wait for health bar animation roughly
	
	if type_mult > 1.0:
		log_message.emit("It's super effective!")
		await get_tree().create_timer(1.2).timeout
	elif type_mult > 0.0 and type_mult < 1.0:
		log_message.emit("It's not very effective...")
		await get_tree().create_timer(1.2).timeout
	elif type_mult == 0.0:
		log_message.emit("It had no effect on %s." % defender.base_data.name)
		await get_tree().create_timer(1.2).timeout
		return 0
		
	return int(dmg)

func _apply_status(target: CombatPokemon, status_type: String, is_player: bool):
	if status_type == "" or target.is_fainted(): return
	if target.apply_status(status_type):
		match status_type:
			"confusion":
				log_message.emit("%s became confused!" % target.base_data.name)
			"flinch":
				pass  # Flinch is silent on application, shows on the victim's turn
			_:
				log_message.emit("%s was afflicted with %s!" % [target.base_data.name, status_type.to_upper()])
		EventBus.on_status_applied.emit(target, status_type)
	else:
		if status_type in ["confusion", "flinch"]:
			pass  # Don't log failure for volatile statuses
		else:
			log_message.emit("%s is already affected by a status condition." % target.base_data.name)

func _normalize_stat_name(stat: String) -> String:
	# Map LLM-generated stat names to internal stat_stages keys
	match stat:
		"special_attack": return "sp_attack"
		"special_defense": return "sp_defense"
	return stat

func _modify_stat(target: CombatPokemon, stat: String, stages: int, is_player: bool):
	if target.is_fainted(): return
	stat = _normalize_stat_name(stat)
	var actual_change = target.modify_stat(stat, stages)
	if actual_change > 0:
		log_message.emit("%s's %s rose!" % [target.base_data.name, stat.capitalize()])
	elif actual_change < 0:
		log_message.emit("%s's %s fell!" % [target.base_data.name, stat.capitalize()])
	else:
		log_message.emit("%s's %s won't go any %s!" % [target.base_data.name, stat.capitalize(), "higher" if stages > 0 else "lower"])

func _process_end_of_turn(mon: CombatPokemon, is_player: bool):
	if mon.is_fainted(): return
	
	if mon.status_effect == "burn" or mon.status_effect == "poison":
		var dmg = max(1, floor(mon.max_hp / 8.0))
		log_message.emit("%s is hurt by its %s!" % [mon.base_data.name, mon.status_effect.to_upper()])
		await get_tree().create_timer(1.0).timeout
		mon.take_damage(dmg)
		EventBus.on_damage_dealt.emit(mon, int(dmg))
		health_changed.emit(is_player, mon.get_health_percent())
		await get_tree().create_timer(1.0).timeout
		await _check_faint_states()

func _check_faint_states():
	var p_act = get_active_player()
	if p_act and p_act.is_fainted():
		print("> DEBUG: Player's %s fainted!" % p_act.base_data.name)
		log_message.emit("%s fainted!" % p_act.base_data.name)
		pokemon_fainted.emit(true)
		await get_tree().create_timer(1.5).timeout
		
		active_player_idx += 1
		var next_p = get_active_player()
		if not next_p:
			combat_ended.emit(false)
		else:
			log_message.emit("Go! %s!" % next_p.base_data.name)
			await get_tree().create_timer(1.2).timeout
			
	var e_act = get_active_enemy()
	if e_act and e_act.is_fainted():
		print("> DEBUG: Enemy's %s fainted!" % e_act.base_data.name)
		log_message.emit("Foe's %s fainted!" % e_act.base_data.name)
		pokemon_fainted.emit(false)
		await get_tree().create_timer(1.5).timeout
		
		active_enemy_idx += 1
		var next_e = get_active_enemy()
		if not next_e:
			combat_ended.emit(true)
		else:
			log_message.emit("Enemy Trainer sent out %s!" % next_e.base_data.name)
			await get_tree().create_timer(1.2).timeout

class_name CombatPokemon
extends RefCounted

var base_data: PokemonData
var level: int = 50

# Dynamic Combat Stats
var current_hp: int
var max_hp: int
var attack: int
var defense: int
var sp_attack: int
var sp_defense: int
var speed: int

var status_effect: String = ""  # Primary status: burn, poison, paralysis, sleep, freeze
var volatile_statuses: Array[String] = []  # Volatile: confusion, flinch (can stack with primary)
var stat_stages: Dictionary = {
	"attack": 0,
	"defense": 0,
	"sp_attack": 0,
	"sp_defense": 0,
	"speed": 0,
	"accuracy": 0,
	"evasion": 0
}

# Array of Dictionary moves (resolved from GameWorldData) limit 4
var known_moves: Array = []

func _init(p_pokemon: PokemonData, p_level: int = 50):
	base_data = p_pokemon
	level = p_level
	
	# Retro Pokemon formula roughly: HP = Floor(Base * 2 * Level / 100) + Level + 10
	var hp_base = base_data.hp
	max_hp = floor(hp_base * 2.0 * level / 100.0) + level + 10
	current_hp = max_hp
	
	# Other Stats = Floor(Base * 2 * Level / 100) + 5
	attack = floor(base_data.attack * 2.0 * level / 100.0) + 5
	defense = floor(base_data.defense * 2.0 * level / 100.0) + 5
	sp_attack = floor(base_data.special_attack * 2.0 * level / 100.0) + 5
	sp_defense = floor(base_data.special_defense * 2.0 * level / 100.0) + 5
	speed = floor(base_data.speed * 2.0 * level / 100.0) + 5

func assign_moves_from_world(world: GameWorldData):
	known_moves.clear()
	var available = []
	
	# Get all moves they can learn at this level or lower
	for mp in base_data.movepool:
		if typeof(mp) == TYPE_DICTIONARY and mp.get("level", 1) <= level:
			# Find full move definition
			var move_id = mp.get("move_id", "")
			for m in world.moves:
				if m.get("id", "") == move_id:
					available.append(m)
					break
					
	# Take the 4 most recently learned moves
	available.reverse()
	for i in range(min(4, available.size())):
		known_moves.append(available[i])

func take_damage(amount: int):
	current_hp = max(0, current_hp - amount)
	
func heal(amount: int):
	current_hp = min(max_hp, current_hp + amount)
	
func is_fainted() -> bool:
	return current_hp <= 0

func get_health_percent() -> float:
	return float(current_hp) / float(max_hp)

func get_effective_stat(stat_name: String) -> int:
	var base_val = 0
	match stat_name:
		"attack": base_val = attack
		"defense": base_val = defense
		"sp_attack": base_val = sp_attack
		"sp_defense": base_val = sp_defense
		"speed": base_val = speed
		
	var stage = stat_stages[stat_name]
	var multiplier = 1.0
	if stage > 0:
		multiplier = (2.0 + stage) / 2.0
	elif stage < 0:
		multiplier = 2.0 / (2.0 - float(stage))
		
	var val = floor(base_val * multiplier)
	if status_effect == "burn" and stat_name == "attack":
		val = floor(val / 2.0)
	if status_effect == "paralysis" and stat_name == "speed":
		val = floor(val / 2.0)
	return int(max(1, val))

func apply_status(new_status: String) -> bool:
	var volatile = ["confusion", "flinch"]
	if new_status in volatile:
		if new_status in volatile_statuses:
			return false  # Already has this volatile status
		volatile_statuses.append(new_status)
		return true
	# Primary statuses — only one at a time
	if status_effect != "": return false
	var valid_statuses = ["burn", "poison", "paralysis", "sleep", "freeze"]
	if new_status in valid_statuses:
		status_effect = new_status
		return true
	return false

func modify_stat(stat: String, stages: int) -> int:
	if stat_stages.has(stat):
		var old = stat_stages[stat]
		stat_stages[stat] = clamp(old + stages, -6, 6)
		return stat_stages[stat] - old
	return 0

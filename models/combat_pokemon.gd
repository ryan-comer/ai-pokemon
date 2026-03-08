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
	
func is_fainted() -> bool:
	return current_hp <= 0

func get_health_percent() -> float:
	return float(current_hp) / float(max_hp)

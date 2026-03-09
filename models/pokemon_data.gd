class_name PokemonData
extends Resource

@export var id: String = ""
@export var name: String = ""
@export var types: Array[String] = [] # Array of Type IDs or Names
@export var description: String = ""

# Base stats
@export var hp: int = 50
@export var attack: int = 50
@export var defense: int = 50
@export var special_attack: int = 50
@export var special_defense: int = 50
@export var speed: int = 50

@export var movepool: Array = [] # Array of Dicts: {"level": int, "move_id": "..."}
@export var machine_moves: Array[String] = [] # Array of Move IDs compatible via TMs/items

@export var evolution_requirements: String = ""
@export var evolves_to: String = ""

@export var found_in_zones: Array[String] = [] # Array of Zone IDs

@export var is_starter: bool = false

@export var image_prompt: String = ""

@export var image_texture: ImageTexture

func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": name,
		"types": types,
		"description": description,
		"hp": hp,
		"attack": attack,
		"defense": defense,
		"special_attack": special_attack,
		"special_defense": special_defense,
		"speed": speed,
		"movepool": movepool,
		"machine_moves": machine_moves,
		"evolution_requirements": evolution_requirements,
		"evolves_to": evolves_to,
		"found_in_zones": found_in_zones,
		"is_starter": is_starter,
		"image_prompt": image_prompt
	}

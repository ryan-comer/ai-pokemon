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

@export var abilities: Array[String] = []
@export var moves: Array[String] = []

@export var evolution_requirements: String = ""
@export var evolves_to: String = ""

@export var found_in_zones: Array[String] = [] # Array of Zone IDs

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
		"abilities": abilities,
		"moves": moves,
		"evolution_requirements": evolution_requirements,
		"evolves_to": evolves_to,
		"found_in_zones": found_in_zones,
		"image_prompt": image_prompt
	}

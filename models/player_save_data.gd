class_name PlayerSaveData
extends Resource

@export var save_id: String = ""
@export var world_id: String = ""
@export var player_name: String = "Red"
@export var current_region_id: String = ""
@export var party_pokemon_ids: Array[String] = []
@export var seen_pokemon_ids: Array[String] = []

func to_dict() -> Dictionary:
	return {
		"save_id": save_id,
		"world_id": world_id,
		"player_name": player_name,
		"current_region_id": current_region_id,
		"party_pokemon_ids": party_pokemon_ids,
		"seen_pokemon_ids": seen_pokemon_ids
	}

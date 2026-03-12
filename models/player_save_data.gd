class_name PlayerSaveData
extends Resource

@export var save_id: String = ""
@export var world_id: String = ""
@export var player_name: String = "Red"
@export var current_region_id: String = ""
@export var previous_region_id: String = ""
@export var active_quests: Array = []
@export var completed_quests: Array = []
@export var last_pos_x: float = 0.0
@export var last_pos_y: float = 0.0
@export var party_pokemon_ids: Array[String] = []
@export var seen_pokemon_ids: Array[String] = []
@export var dynamic_state: Dictionary = {}
@export var inventory: Array = [] # Array of dicts: {"id": "...", "name": "...", "quantity": 1}
@export var image_texture: ImageTexture

func to_dict() -> Dictionary:
	return {
		"save_id": save_id,
		"world_id": world_id,
		"player_name": player_name,
		"current_region_id": current_region_id,
		"previous_region_id": previous_region_id,
		"active_quests": active_quests,
		"completed_quests": completed_quests,
		"last_pos_x": last_pos_x,
		"last_pos_y": last_pos_y,
		"party_pokemon_ids": party_pokemon_ids,
		"seen_pokemon_ids": seen_pokemon_ids,
		"dynamic_state": dynamic_state,
		"inventory": inventory
	}

class_name RegionData
extends Resource

enum ZoneType { TOWN, ROUTE, DUNGEON }

@export var id: String = ""
@export var name: String = ""
@export var description: String = ""
@export var narrative_purpose: String = ""
@export var landmarks: Array[String] = []
@export var gate_obstacle: String = ""
@export var zone_type: ZoneType = ZoneType.ROUTE
@export var connected_regions: Array[String] = [] # Node graph edges
@export var base_level: int = 1
@export var max_level: int = 100
@export var possible_encounters: Array[String] = [] # Array of Pokemon IDs
@export var background_texture: ImageTexture

func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": name,
		"description": description,
		"narrative_purpose": narrative_purpose,
		"landmarks": landmarks,
		"gate_obstacle": gate_obstacle,
		"zone_type": zone_type,
		"connected_regions": connected_regions,
		"base_level": base_level,
		"max_level": max_level,
		"possible_encounters": possible_encounters
	}

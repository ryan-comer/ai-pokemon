class_name RegionData
extends Resource

enum ZoneType { TOWN, ROUTE, DUNGEON }

@export var id: String = ""
@export var name: String = ""
@export var description: String = ""
@export var narrative_purpose: String = ""
@export var landmarks: Array[String] = []
@export var apex_objective: String = ""
@export var validation_token: String = ""
@export var hard_gates: Array[String] = []
@export var soft_gates: Array[String] = []
@export var quest_unit_introduction: String = ""
@export var quest_unit_barrier: String = ""
@export var quest_unit_diversion: String = ""
@export var quest_unit_conflict: String = ""
@export var quest_unit_resolution: String = ""
@export var narrative_block: String = "" # Story plot points that happen in this zone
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
		"apex_objective": apex_objective,
		"validation_token": validation_token,
		"hard_gates": hard_gates,
		"soft_gates": soft_gates,
		"quest_unit_introduction": quest_unit_introduction,
		"quest_unit_barrier": quest_unit_barrier,
		"quest_unit_diversion": quest_unit_diversion,
		"quest_unit_conflict": quest_unit_conflict,
		"quest_unit_resolution": quest_unit_resolution,
		"narrative_block": narrative_block,
		"zone_type": zone_type,
		"connected_regions": connected_regions,
		"base_level": base_level,
		"max_level": max_level,
		"possible_encounters": possible_encounters
	}

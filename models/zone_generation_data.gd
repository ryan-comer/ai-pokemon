class_name ZoneGenerationData
extends Resource

@export var zone_id: String = ""
@export var tile_dictionary: Dictionary = {} # e.g. "0": {"name": "grass", "image_prompt": "..."}
@export var grid: Array = [] # 2D array of ints
@export var npc_placements: Array = [] # Array of dicts: {"id": "...", "x": 0, "y": 0}

@export var atlas_texture: ImageTexture

func to_dict() -> Dictionary:
	return {
		"zone_id": zone_id,
		"tile_dictionary": tile_dictionary,
		"grid": grid,
		"npc_placements": npc_placements
	}

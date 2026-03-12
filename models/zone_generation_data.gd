class_name ZoneGenerationData
extends Resource

@export var zone_id: String = ""
@export var tile_dictionary: Dictionary = {} # e.g. "0": {"name": "grass", "image_prompt": "..."}
@export var grid: Array = [] # 2D array of ints
@export var npcs: Array[NpcData] = []
@export var transitions: Array = [] # Array of dicts: {"x": 0, "y": 0, "target_zone_id": "..."}

@export var atlas_texture: ImageTexture
@export var buildings: Array[BuildingData] = []
@export var objects: Array[ObjectData] = []

func to_dict() -> Dictionary:
	var b_dicts = []
	for b in buildings:
		b_dicts.append(b.to_dict())
		
	var n_dicts = []
	for n in npcs:
		n_dicts.append(n.to_dict())
	
	var o_dicts = []
	for o in objects:
		o_dicts.append(o.to_dict())
		
	return {
		"zone_id": zone_id,
		"tile_dictionary": tile_dictionary,
		"grid": grid,
		"npcs": n_dicts,
		"transitions": transitions,
		"buildings": b_dicts,
		"objects": o_dicts
	}

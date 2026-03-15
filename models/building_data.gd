class_name BuildingData
extends Resource

@export var id: String = ""
@export var name: String = ""
@export var width_tiles: int = 3
@export var height_tiles: int = 3
@export var grid_x: int = 0
@export var grid_y: int = 0
@export var entrance_dir: String = "bottom"
@export var image_prompt: String = ""
@export var interior_zone_id: String = ""
@export var image_texture: ImageTexture
@export var npcs: Array[NpcData] = []
@export var objects: Array[ObjectData] = []

func to_dict() -> Dictionary:
	var n_dicts = []
	for n in npcs:
		n_dicts.append(n.to_dict())

	var o_dicts = []
	for o in objects:
		o_dicts.append(o.to_dict())

	return {
		"id": id,
		"name": name,
		"width_tiles": width_tiles,
		"height_tiles": height_tiles,
		"grid_x": grid_x,
		"grid_y": grid_y,
		"entrance_dir": entrance_dir,
		"image_prompt": image_prompt,
		"interior_zone_id": interior_zone_id,
		"npcs": n_dicts,
		"objects": o_dicts
	}

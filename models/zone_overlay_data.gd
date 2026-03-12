class_name ZoneOverlayData
extends Resource

## Per-save overlay for a zone. Stores entities added at runtime
## that are specific to a particular save file and not the base world data.

@export var zone_id: String = ""
@export var added_npcs: Array[NpcData] = []
@export var added_objects: Array[ObjectData] = []
@export var added_buildings: Array[BuildingData] = []

func to_dict() -> Dictionary:
	var n_dicts = []
	for n in added_npcs:
		n_dicts.append(n.to_dict())
	
	var o_dicts = []
	for o in added_objects:
		o_dicts.append(o.to_dict())
	
	var b_dicts = []
	for b in added_buildings:
		b_dicts.append(b.to_dict())
	
	return {
		"zone_id": zone_id,
		"added_npcs": n_dicts,
		"added_objects": o_dicts,
		"added_buildings": b_dicts
	}

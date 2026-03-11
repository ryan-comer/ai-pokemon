class_name NpcData
extends Resource

@export var id: String = ""
@export var name: String = ""
@export var description: String = ""
@export var dialog: String = ""
@export var movement_type: String = "static" # e.g. static, wander, spin
@export var wander_radius: int = 0
@export var x: int = 0
@export var y: int = 0
@export var image_prompt: String = ""
@export var image_texture: ImageTexture

@export var goals: String = ""
@export var relationships: String = ""
@export var story_relevance: String = ""

func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": name,
		"description": description,
		"dialog": dialog,
		"goals": goals,
		"relationships": relationships,
		"story_relevance": story_relevance,
		"movement_type": movement_type,
		"wander_radius": wander_radius,
		"x": x,
		"y": y,
		"image_prompt": image_prompt
	}

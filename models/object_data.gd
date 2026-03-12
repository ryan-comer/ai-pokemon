class_name ObjectData
extends Resource

@export var id: String = ""
@export var name: String = ""
@export var description: String = ""
@export var interaction_prompt: String = "" # Hint text shown to the player (e.g. "A dusty old terminal")
@export var x: int = 0
@export var y: int = 0
@export var image_prompt: String = ""
@export var image_texture: ImageTexture

func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": name,
		"description": description,
		"interaction_prompt": interaction_prompt,
		"x": x,
		"y": y,
		"image_prompt": image_prompt
	}

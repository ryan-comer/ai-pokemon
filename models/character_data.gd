class_name CharacterData
extends Resource

@export var id: String = ""
@export var name: String = ""
@export var role: String = "NPC" # Player, Rival, Gym Leader, NPC
@export var motivation: String = ""
@export var flaw: String = ""
@export var dialog_tree: Dictionary = {} # Simple key-value for dialogs
@export var pokemon_team: Array[String] = [] # Array of Pokemon IDs
@export var location_id: String = ""
@export var image_texture: ImageTexture

func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": name,
		"role": role,
		"motivation": motivation,
		"flaw": flaw,
		"dialog_tree": dialog_tree,
		"pokemon_team": pokemon_team,
		"location_id": location_id
	}

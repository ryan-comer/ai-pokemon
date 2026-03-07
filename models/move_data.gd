class_name MoveData
extends Resource

@export var id: String = ""
@export var name: String = ""
@export var type: String = ""
@export var category: String = "Physical" # Physical, Special, Status
@export var power: int = 40
@export var accuracy: int = 100
@export var pp: int = 35
@export var description: String = ""
@export var effect: String = ""

func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": name,
		"type": type,
		"category": category,
		"power": power,
		"accuracy": accuracy,
		"pp": pp,
		"description": description,
		"effect": effect
	}

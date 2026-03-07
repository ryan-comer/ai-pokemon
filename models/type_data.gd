class_name TypeData
extends Resource

@export var id: String = ""
@export var name: String = ""
@export var weaknesses: Array[String] = []
@export var resistances: Array[String] = []
@export var immunities: Array[String] = []

func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": name,
		"weaknesses": weaknesses,
		"resistances": resistances,
		"immunities": immunities
	}

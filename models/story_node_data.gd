class_name StoryNodeData
extends Resource

@export var id: String = ""
@export var title: String = ""
@export var content: String = ""
@export var choices: Array[Dictionary] = [] # Array of {"text": String, "next_node_id": String}
@export var required_items: Array[String] = []
@export var rewards: Array[String] = []
@export var unlocks_region: String = ""

func to_dict() -> Dictionary:
	return {
		"id": id,
		"title": title,
		"content": content,
		"choices": choices,
		"required_items": required_items,
		"rewards": rewards,
		"unlocks_region": unlocks_region
	}

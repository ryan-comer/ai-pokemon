class_name GameWorldData
extends Resource

@export var id: String = ""
@export var name: String = ""
@export var theme_prompt: String = "" # The original prompt used to generate this world (e.g. "Cyberpunk")
@export var description: String = ""
@export var plot_summary: String = ""
@export var track_a_personal_quest: String = ""
@export var track_b_disruptor: String = ""
@export var intersection_events: Array[String] = []
@export var convergence_point: String = ""
@export var resolution: String = ""

# Keep track of what has been generated for this world
@export var zones: Array[RegionData] = [] # Node graph of zones
@export var major_characters: Array[CharacterData] = []
@export var moves: Array = [] # Array of Dicts: {"id": "...", "name": "...", "type": "...", "category": "...", "description": "..."}
@export var pokedex: Array[PokemonData] = []

func to_dict() -> Dictionary:
	var zones_dict = []
	for z in zones:
		zones_dict.append(z.to_dict())
		
	var chars_dict = []
	for c in major_characters:
		chars_dict.append(c.to_dict())
		
	var pokedex_dict = []
	for p in pokedex:
		pokedex_dict.append(p.to_dict())
		
	return {
		"id": id,
		"name": name,
		"theme_prompt": theme_prompt,
		"description": description,
		"plot_summary": plot_summary,
		"track_a_personal_quest": track_a_personal_quest,
		"track_b_disruptor": track_b_disruptor,
		"intersection_events": intersection_events,
		"convergence_point": convergence_point,
		"resolution": resolution,
		"zones": zones_dict,
		"major_characters": chars_dict,
		"moves": moves,
		"pokedex": pokedex_dict
	}

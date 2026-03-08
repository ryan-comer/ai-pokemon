class_name GeneratorOrchestrator
extends Node

signal generation_progress(message: String)
signal pokemon_generated(pokemon: PokemonData)
signal world_generated(world: GameWorldData)
signal error_occurred(message: String)

var llm_client: LLMClient
var image_client: ImageClient

# Keeping a reference to currently generating data
var current_pokemon_data: PokemonData
var current_world_data: GameWorldData

var _pending_pokedex_images: Array[PokemonData] = []
var _total_pokedex_images: int = 0

enum GenerationStage { NONE, WORLD_NARRATIVE, WORLD_ZONES, WORLD_MOVES, WORLD_POKEDEX }
var current_stage: GenerationStage = GenerationStage.NONE

signal generation_stage_changed(stage: GenerationStage)

func _ready():
	_setup_clients()

func _setup_clients():
	llm_client = LLMClient.new()
	llm_client.name = "LLMClient"
	add_child(llm_client)
	
	image_client = ImageClient.new()
	image_client.name = "ImageClient"
	add_child(image_client)
	
	llm_client.generation_completed.connect(_on_llm_completed)
	llm_client.generation_failed.connect(_on_llm_error)
	
	image_client.image_generated.connect(_on_image_completed)
	image_client.generation_failed.connect(_on_image_error)

func generate_pokemon(prompt: String):
	generation_progress.emit("Starting generation for prompt: " + prompt)
	
	current_pokemon_data = PokemonData.new()
	
	var schema = {
		"type": "OBJECT",
		"properties": {
			"id": {"type": "STRING"},
			"name": {"type": "STRING"},
			"types": {
				"type": "ARRAY",
				"items": {"type": "STRING"}
			},
			"description": {"type": "STRING"},
			"hp": {"type": "INTEGER"},
			"attack": {"type": "INTEGER"},
			"defense": {"type": "INTEGER"},
			"special_attack": {"type": "INTEGER"},
			"special_defense": {"type": "INTEGER"},
			"speed": {"type": "INTEGER"},
			"imagePrompt": {"type": "STRING", "description": "A highly detailed, visually descriptive prompt for an image AI generator (like Flux) to create this Pokemon's sprite/artwork."}
		},
		"required": ["id", "name", "types", "description", "hp", "attack", "defense", "special_attack", "special_defense", "speed", "imagePrompt"]
	}
	
	var system_prompt = "You are an expert Pokemon game designer. Parse the user's request and return a JSON structure defining a new Pokemon. Ensure the 'imagePrompt' is a very detailed, visually descriptive prompt for an image AI."
	var full_prompt = system_prompt + "\n\nUser Request: " + prompt
	
	generation_progress.emit("Requesting LLM data...")
	llm_client.generate_json(full_prompt, schema)

# --- Stage 1: Narrative & Characters ---
func generate_game_world(prompt: String):
	print("\n\n>>> BEGINNING PIPELINE: GAME WORLD GENERATION <<<")
	print(">>> Stage 1: Narrative & Characters\n")
	
	generation_progress.emit("Starting world generation for: " + prompt)
	current_stage = GenerationStage.WORLD_NARRATIVE
	generation_stage_changed.emit(current_stage)
	
	current_world_data = GameWorldData.new()
	current_world_data.theme_prompt = prompt
	
	var schema = {
		"type": "OBJECT",
		"properties": {
			"name": {"type": "STRING"},
			"description": {"type": "STRING"},
			"plot_summary": {"type": "STRING", "description": "The overall narrative arc and plot of this game world."},
			"major_characters": {
				"type": "ARRAY",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING"},
						"name": {"type": "STRING"},
						"role": {"type": "STRING", "description": "e.g. Player, Rival, Gym Leader, Evil Team Boss"},
						"description": {"type": "STRING"}
					},
					"required": ["id", "name", "role", "description"]
				}
			}
		},
		"required": ["name", "description", "plot_summary", "major_characters"]
	}
	
	var system_prompt = """You are an expert Pokemon game designer. Parse the user's requested theme and return a JSON structure defining the narrative foundation of a new overarching game world. 
Be creative with the name, description, plot, and characters."""
	
	var full_prompt = system_prompt + "\n\nTheme: " + prompt
	
	generation_progress.emit("Stage 1/3: Requesting Narrative Data...")
	llm_client.generate_json(full_prompt, schema)

# --- Stage 2: Zones & Node Graph ---
func _start_stage_2_zones():
	print("\n>>> Stage 2: Zones Node Graph\n")
	
	current_stage = GenerationStage.WORLD_ZONES
	generation_stage_changed.emit(current_stage)
	
	var context = "Theme: %s\nPlot: %s\n" % [current_world_data.theme_prompt, current_world_data.plot_summary]
	context += "Major Characters:\n"
	for c in current_world_data.major_characters:
		context += "- %s (%s): %s\n" % [c.name, c.role, c.dialog_tree.get("description", "")]
		
	var schema = {
		"type": "OBJECT",
		"properties": {
			"zones": {
				"type": "ARRAY",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING"},
						"name": {"type": "STRING"},
						"description": {"type": "STRING"},
						"zone_type": {"type": "INTEGER", "description": "0 for TOWN, 1 for ROUTE, 2 for DUNGEON"},
						"connected_regions": {
							"type": "ARRAY",
							"description": "Array of connected zone IDs to form a node graph.",
							"items": {"type": "STRING"}
						}
					},
					"required": ["id", "name", "description", "zone_type", "connected_regions"]
				}
			}
		},
		"required": ["zones"]
	}
	
	var system_prompt = """You are an expert Pokemon game designer. Based on the provided theme, plot, and characters, generate a JSON structure defining the regions (zones) of the game world.
The 'zones' array must form a cohesive node graph of interconnected areas.
Towns and Cities (Zone 0) are safe zones for narrative, healing, and Gyms.
Routes (Zone 1) connect towns and dungeons, and feature wild encounters.
Dungeons (Zone 2) are for puzzles, high-tier loot, and story climaxes."""
	
	var full_prompt = system_prompt + "\n\n" + context
	
	generation_progress.emit("Stage 2/4: Requesting World Zones...")
	llm_client.generate_json(full_prompt, schema)

# --- Stage 3: Moves ---
func _start_stage_3_moves():
	print("\n>>> Stage 3: Moves\n")
	
	current_stage = GenerationStage.WORLD_MOVES
	generation_stage_changed.emit(current_stage)
	
	var context = "Theme: %s\nPlot: %s\n" % [current_world_data.theme_prompt, current_world_data.plot_summary]
	var schema = {
		"type": "OBJECT",
		"properties": {
			"moves": {
				"type": "ARRAY",
				"description": "A comprehensive master list of 40 to 50 unique, balanced, thematic moves for Pokemon in this world. In retro games, Physical or Special category depends purely on the Type.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING", "description": "e.g. 'scratch', 'cyber_beam'"},
						"name": {"type": "STRING"},
						"type": {"type": "STRING", "description": "The elemental type of the move e.g. 'Normal', 'Electric'"},
						"power": {"type": "INTEGER", "description": "Base power from 0 to 150. 0 for status moves."},
						"accuracy": {"type": "INTEGER", "description": "1 to 100 accuracy."},
						"description": {"type": "STRING", "description": "In-game mechanical description of the move."}
					},
					"required": ["id", "name", "type", "power", "accuracy", "description"]
				}
			}
		},
		"required": ["moves"]
	}
	
	var system_prompt = "You are an expert Pokemon game designer. Based on the theme and plot, invent a large master list of retro-style Pokemon moves. Include classics and new themed ones."
	var full_prompt = system_prompt + "\n\n" + context
	
	generation_progress.emit("Stage 3/4: Requesting Moves Data...")
	llm_client.generate_json(full_prompt, schema)

# --- Stage 4: Pokedex ---
func _start_stage_4_pokedex():
	print("\n>>> Stage 4: Pokedex\n")
	
	current_stage = GenerationStage.WORLD_POKEDEX
	generation_stage_changed.emit(current_stage)
	
	var context = "Theme: %s\nPlot: %s\n" % [current_world_data.theme_prompt, current_world_data.plot_summary]
	context += "Zones:\n"
	for z in current_world_data.zones:
		var type_str = ["Town", "Route", "Dungeon"][z.zone_type]
		context += "- %s (%s, Type: %s): %s\n" % [z.name, z.id, type_str, z.description]
		
	context += "Available Moves:\n"
	for a in current_world_data.moves:
		context += "- %s (%s): Type: %s, Pow: %s, Acc: %s - %s\n" % [a.get("name", ""), a.get("id", ""), a.get("type", ""), str(a.get("power", "")), str(a.get("accuracy", "")), a.get("description", "")]
		
	var numPokemon = 21;
	
	var schema = {
		"type": "OBJECT",
		"properties": {
			"pokedex": {
				"type": "ARRAY",
				"description": "The complete list of exactly {numPokemon} new Pokemon native to this world.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING"},
						"name": {"type": "STRING"},
						"types": {
							"type": "ARRAY",
							"items": {"type": "STRING"}
						},
						"description": {"type": "STRING"},
						"hp": {"type": "INTEGER"},
						"attack": {"type": "INTEGER"},
						"defense": {"type": "INTEGER"},
						"special_attack": {"type": "INTEGER"},
						"special_defense": {"type": "INTEGER"},
						"speed": {"type": "INTEGER"},
						"evolves_to": {"type": "STRING", "description": "ID of the pokemon this evolves into, or empty if it doesn't."},
						"evolution_requirements": {"type": "STRING", "description": "e.g. Level 16, Fire Stone, etc."},
						"movepool": {
							"type": "ARRAY",
							"description": "The specific Level-Up Movepool for this Pokemon. Select 5 to 10 logical move IDs from the 'Available Moves' list, spread out across levels 1 to 50. Must always include 1 or 2 moves at Level 1.",
							"items": {
								"type": "OBJECT",
								"properties": {
									"level": {"type": "INTEGER"},
									"move_id": {"type": "STRING"}
								},
								"required": ["level", "move_id"]
							}
						},
						"found_in_zones": {
							"type": "ARRAY",
							"description": "Array of Zone IDs where this Pokemon can be encountered in the wild. Can be empty for Starters/Legendaries.",
							"items": {"type": "STRING"}
						},
						"imagePrompt": {"type": "STRING", "description": "A highly detailed, visually descriptive prompt for an image AI generator (like Flux) to create this Pokemon's sprite/artwork."}
					},
					"required": ["id", "name", "types", "description", "hp", "attack", "defense", "special_attack", "special_defense", "speed", "movepool", "found_in_zones", "imagePrompt"]
				}
			}
		},
		"required": ["pokedex"]
	}
	
	var system_prompt = """You are an expert Pokemon game designer. Based on the provided theme, plot, and zones, generate a JSON structure defining the complete Pokedex of this world.
There MUST be exactly {numPokemon} Pokemon total.
Distribution of evolutions across the {numPokemon} Pokemon:
- Most Pokemon should be part of a 3-stage evolution line (Base -> Stage 1 -> Stage 2).
- Some Pokemon should be part of a 2-stage evolution line.
- A few Pokemon should have no evolutions (1 form only).
Ensure that each Pokemon defines its own Level-Up Movepool by carefully selecting logical moves corresponding to its type from the exact Available Moves list provided in the context."""
	
	var full_prompt = system_prompt + "\n\n" + context
	
	generation_progress.emit("Stage 4/4: Requesting Pokedex Data...")
	llm_client.generate_json(full_prompt, schema)

func _on_llm_completed(data: Dictionary):
	if current_pokemon_data:
		_process_pokemon_data(data)
	elif current_world_data:
		match current_stage:
			GenerationStage.WORLD_NARRATIVE:
				_process_stage_1(data)
			GenerationStage.WORLD_ZONES:
				_process_stage_2(data)
			GenerationStage.WORLD_MOVES:
				_process_stage_3(data)
			GenerationStage.WORLD_POKEDEX:
				_process_stage_4(data)

func _process_pokemon_data(data: Dictionary):
	generation_progress.emit("Received LLM data. Populating Pokemon...")
	
	current_pokemon_data.id = data.get("id", str(randi()))
	current_pokemon_data.name = data.get("name", "Unknown")
	current_pokemon_data.types = dict_get_string_array(data, "types")
	current_pokemon_data.description = data.get("description", "")
	
	current_pokemon_data.hp = data.get("hp", 50)
	current_pokemon_data.attack = data.get("attack", 50)
	current_pokemon_data.defense = data.get("defense", 50)
	current_pokemon_data.special_attack = data.get("special_attack", 50)
	current_pokemon_data.special_defense = data.get("special_defense", 50)
	current_pokemon_data.speed = data.get("speed", 50)
	current_pokemon_data.image_prompt = data.get("imagePrompt", "")
	
	var image_prompt_text = data.get("imagePrompt", "A cute monster.")
	
	generation_progress.emit("Requesting Image Generation from Flux...")
	image_client.generate_image(image_prompt_text)

func _process_stage_1(data: Dictionary):
	generation_progress.emit("Parsing Stage 1 Narrative...")
	current_world_data.id = str(randi())
	current_world_data.name = data.get("name", "Unknown Region")
	current_world_data.description = data.get("description", "")
	current_world_data.plot_summary = data.get("plot_summary", "")
	
	var characters_data = data.get("major_characters", [])
	for char_dict in characters_data:
		var c = CharacterData.new()
		c.id = char_dict.get("id", str(randi()))
		c.name = char_dict.get("name", "")
		c.role = char_dict.get("role", "NPC")
		c.dialog_tree = {"description": dict_get(char_dict, "description", "")}
		current_world_data.major_characters.append(c)
		
	_start_stage_2_zones()

func _process_stage_2(data: Dictionary):
	generation_progress.emit("Parsing Stage 2 Zones...")
	var zones_data = data.get("zones", [])
	for zone_dict in zones_data:
		var z = RegionData.new()
		z.id = zone_dict.get("id", str(randi()))
		z.name = zone_dict.get("name", "")
		z.description = zone_dict.get("description", "")
		z.zone_type = zone_dict.get("zone_type", RegionData.ZoneType.ROUTE) as RegionData.ZoneType
		z.connected_regions = dict_get_string_array(zone_dict, "connected_regions")
		current_world_data.zones.append(z)
		
	_start_stage_3_moves()

func _process_stage_3(data: Dictionary):
	generation_progress.emit("Parsing Stage 3 Moves...")
	current_world_data.moves = data.get("moves", [])
	_start_stage_4_pokedex()

func _process_stage_4(data: Dictionary):
	generation_progress.emit("Parsing Stage 4 Pokedex...")
	var pokedex_data = data.get("pokedex", [])
	for pd in pokedex_data:
		var p = PokemonData.new()
		p.id = pd.get("id", str(randi()))
		p.name = pd.get("name", "Unknown")
		p.types = dict_get_string_array(pd, "types")
		p.description = pd.get("description", "")
		p.hp = pd.get("hp", 50)
		p.attack = pd.get("attack", 50)
		p.defense = pd.get("defense", 50)
		p.special_attack = pd.get("special_attack", 50)
		p.special_defense = pd.get("special_defense", 50)
		p.speed = pd.get("speed", 50)
		p.evolves_to = pd.get("evolves_to", "")
		p.evolution_requirements = pd.get("evolution_requirements", "")
		p.movepool = pd.get("movepool", [])
		p.found_in_zones = dict_get_string_array(pd, "found_in_zones")
		p.image_prompt = pd.get("imagePrompt", "")
		current_world_data.pokedex.append(p)
		_pending_pokedex_images.append(p)
	
	_total_pokedex_images = _pending_pokedex_images.size()
	if _total_pokedex_images > 0:
		_process_next_image()
	else:
		_finish_world_generation()

func _process_next_image():
	if _pending_pokedex_images.is_empty():
		_finish_world_generation()
		return
		
	current_pokemon_data = _pending_pokedex_images.pop_front()
	var current = _total_pokedex_images - _pending_pokedex_images.size()
	generation_progress.emit("Generating Image %d of %d: %s..." % [current, _total_pokedex_images, current_pokemon_data.name])
	image_client.generate_image(current_pokemon_data.image_prompt)

func _finish_world_generation():
	generation_progress.emit("World Generation Complete!")
	current_stage = GenerationStage.NONE
	world_generated.emit(current_world_data)
	current_world_data = null
	current_pokemon_data = null

func dict_get(d: Dictionary, k: String, def: Variant) -> Variant:
	if d.has(k): return d[k]
	return def

func dict_get_string_array(d: Dictionary, k: String) -> Array[String]:
	var arr: Array[String] = []
	if d.has(k) and typeof(d[k]) == TYPE_ARRAY:
		for item in d[k]:
			arr.append(str(item))
	return arr

func _on_llm_error(msg: String):
	error_occurred.emit("LLM Error: " + msg)
	current_pokemon_data = null
	current_world_data = null
	current_stage = GenerationStage.NONE

func _on_image_completed(texture: ImageTexture):
	if current_pokemon_data:
		current_pokemon_data.image_texture = texture
		pokemon_generated.emit(current_pokemon_data)
		
		if current_world_data != null and current_stage == GenerationStage.WORLD_POKEDEX:
			_process_next_image()
		else:
			generation_progress.emit("Image generation complete!")
			current_pokemon_data = null

func _on_image_error(msg: String):
	error_occurred.emit("Image Error: " + msg)
	if current_pokemon_data:
		pokemon_generated.emit(current_pokemon_data)
		
		if current_world_data != null and current_stage == GenerationStage.WORLD_POKEDEX:
			_process_next_image()
		else:
			current_pokemon_data = null

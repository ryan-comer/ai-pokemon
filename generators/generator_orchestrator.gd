class_name GeneratorOrchestrator
extends Node

signal generation_progress(message: String)
signal pokemon_generated(pokemon: PokemonData)
signal world_generated(world: GameWorldData)
signal error_occurred(message: String)
signal generation_paused()
signal generation_resumed()

var llm_client: LLMClient
var image_client: ImageClient

# Keeping a reference to currently generating data
var current_pokemon_data: PokemonData
var current_world_data: GameWorldData

var _pending_pokedex_images: Array[PokemonData] = []
var _total_pokedex_images: int = 0

enum GenerationStage { NONE, WORLD_NARRATIVE, WORLD_ZONES, WORLD_ZONE_NARRATIVES, WORLD_POKEDEX, WORLD_ZONE_ENCOUNTERS, WORLD_MOVES_BASE, WORLD_MOVES_ASSIGNMENTS, WORLD_MOVES_EFFECTS, WORLD_ZONES_ASSETS }
var current_stage: GenerationStage = GenerationStage.NONE

signal generation_stage_changed(stage: GenerationStage)

var _pending_zones: Array[RegionData] = []
var _total_zones: int = 0
var _current_zone_generator: Node = null

var _pending_narrative_zones: Array[RegionData] = []
var _total_narrative_zones: int = 0
var _current_narrative_zone_index: int = -1

var _pending_effect_moves: Array = []
var _total_effect_moves: int = 0
var _current_effect_move_index: int = -1

var _is_paused: bool = false

# --- Parallel execution state ---
# Parallel pokedex + narratives after Stage 2
var _pokedex_llm_client: LLMClient = null
var _narratives_complete: bool = false
var _pokedex_complete: bool = false

# Parallel zone encounters (3b) + moves base (4a) after pokedex
var _encounters_llm_client: LLMClient = null
var _encounters_complete: bool = false
var _moves_base_complete: bool = false

# Parallel move effects (Stage 4c)
var _parallel_effect_clients: Array = []  # Array of LLMClient
var _parallel_effects_completed: int = 0
var _parallel_effects_total: int = 0

# Parallel zone generation (Stage 5)
var _active_zone_generators: Array = []  # Array of ZoneGenerator nodes
var _parallel_zones_completed: int = 0
var _parallel_zones_total: int = 0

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
	llm_client.generation_cancelled.connect(_on_llm_cancelled)

	image_client.image_generated.connect(_on_image_completed)
	image_client.generation_failed.connect(_on_image_error)

func stop_generation() -> void:
	if current_stage == GenerationStage.NONE:
		return
	_is_paused = true
	llm_client.cancel_request()
	# Cancel parallel pokedex client
	if _pokedex_llm_client and _pokedex_llm_client.is_inside_tree():
		_pokedex_llm_client.cancel_request()
	# Cancel parallel encounters client
	if _encounters_llm_client and _encounters_llm_client.is_inside_tree():
		_encounters_llm_client.cancel_request()
	# Cancel all parallel move effect clients
	for client in _parallel_effect_clients:
		if client and client.is_inside_tree():
			client.cancel_request()
	# Cancel all parallel zone generators
	for gen in _active_zone_generators:
		if gen and gen.is_inside_tree():
			gen.llm_client.cancel_request()
	if _current_zone_generator and _current_zone_generator.is_inside_tree():
		_current_zone_generator.llm_client.cancel_request()
	generation_progress.emit(">> Generation STOPPED at stage: " + _stage_name(current_stage))
	generation_paused.emit()

func resume_generation() -> void:
	if not _is_paused:
		return
	_is_paused = false
	generation_progress.emit(">> RESUMING generation at stage: " + _stage_name(current_stage))
	generation_resumed.emit()
	if current_stage == GenerationStage.WORLD_ZONES_ASSETS:
		_restart_parallel_zones()
	elif current_stage == GenerationStage.WORLD_MOVES_EFFECTS:
		_restart_parallel_effects()
	elif current_stage == GenerationStage.WORLD_ZONE_NARRATIVES and not _pokedex_complete:
		# Narratives were running in parallel with pokedex — restart both
		_generate_next_zone_narrative()
		_start_stage_3_pokedex_parallel()
	elif current_stage == GenerationStage.WORLD_ZONE_ENCOUNTERS and not _moves_base_complete:
		# Encounters were running in parallel with moves base — restart both
		_start_stage_3b_zone_encounters()
		_start_stage_4a_moves_base_parallel()
	elif current_stage == GenerationStage.WORLD_MOVES_BASE and not _encounters_complete:
		_start_stage_3b_zone_encounters()
		_start_stage_4a_moves_base_parallel()
	else:
		# All other stages use the main llm_client — re-send the exact same request
		llm_client.resume_last_request()

func is_paused() -> bool:
	return _is_paused

func is_generating() -> bool:
	return current_stage != GenerationStage.NONE

func _stage_name(stage: GenerationStage) -> String:
	match stage:
		GenerationStage.NONE: return "None"
		GenerationStage.WORLD_NARRATIVE: return "World Narrative"
		GenerationStage.WORLD_ZONES: return "World Zones"
		GenerationStage.WORLD_ZONE_NARRATIVES: return "Zone Narratives"
		GenerationStage.WORLD_POKEDEX: return "Pokedex"
		GenerationStage.WORLD_ZONE_ENCOUNTERS: return "Zone Encounters"
		GenerationStage.WORLD_MOVES_BASE: return "Moves (Base)"
		GenerationStage.WORLD_MOVES_ASSIGNMENTS: return "Move Assignments"
		GenerationStage.WORLD_MOVES_EFFECTS: return "Move Effects"
		GenerationStage.WORLD_ZONES_ASSETS: return "Zone Assets"
		_: return "Unknown"

func _on_llm_cancelled() -> void:
	generation_progress.emit(">> Request cancelled. Partial output saved to debug file.")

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
			"description": {"type": "STRING", "description": "The Hook: Establish the overarching theme and setting. Is it a classic tournament or a gritty survival scenario?"},
			"plot_summary": {"type": "STRING", "description": "The overall narrative arc and plot of this game world."},
			"track_a_personal_quest": {"type": "STRING", "description": "The player's primary motivation (The Climb), e.g., 'Win the Tournament', 'Find my Father'."},
			"track_b_disruptor": {"type": "STRING", "description": "An external threat (The Disruptor) that actively changes the world state, seizing gates or blocking paths."},
			"intersection_events": {
				"type": "ARRAY",
				"description": "2-3 specific events where Track B interferes with Track A, forcing the player to engage with the threat to regain access to their personal goal.",
				"items": {"type": "STRING"}
			},
			"convergence_point": {"type": "STRING", "description": "The final area where the player's personal quest and the disruptor's plot converge, testing all learned mechanics."},
			"resolution": {"type": "STRING", "description": "What does the world look like after the player succeeds?"}
		},
		"required": ["name", "description", "plot_summary", "track_a_personal_quest", "track_b_disruptor", "intersection_events", "convergence_point", "resolution"]
	}
	
	var system_prompt = """You are a Lead Narrative Designer and World Builder for a retro 2D monster-taming game. Your task is to generate a comprehensive, interconnected story bible. The output must be highly detailed, tying narrative progression directly to gameplay zones.
Parse the user's requested theme and return a complete 3-act narrative structure."""
	
	var full_prompt = system_prompt + "\n\nTheme: " + prompt
	
	generation_progress.emit("Stage 1/3: Requesting Narrative Data...")
	llm_client.generate_json(full_prompt, schema)

# --- Stage 2: Zones & Node Graph ---
func _start_stage_2_zones():
	print("\n>>> Stage 2: Zones Node Graph\n")
	
	current_stage = GenerationStage.WORLD_ZONES
	generation_stage_changed.emit(current_stage)
	
	var numZones = 5

	var context = "Theme: %s\n" % current_world_data.theme_prompt
	context += "World Name: %s\n" % current_world_data.name
	context += "World Description: %s\n" % current_world_data.description
	context += "Plot Summary: %s\n" % current_world_data.plot_summary
	context += "Track A (Player's Personal Quest): %s\n" % current_world_data.track_a_personal_quest
	context += "Track B (External Threat/Disruptor): %s\n" % current_world_data.track_b_disruptor
	context += "Convergence Point: %s\n" % current_world_data.convergence_point
	context += "Resolution: %s\n" % current_world_data.resolution

	var schema = {
		"type": "OBJECT",
		"properties": {
			"zones": {
				"type": "ARRAY",
				"description": "Create exactly %d distinct biomes/zones that the player will traverse in order. Each zone must serve a unique narrative purpose in the story." % numZones,
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING"},
						"name": {"type": "STRING"},
						"description": {"type": "STRING", "description": "The zone's aesthetic, atmosphere, and what makes it unique. Paint a picture of what the player sees and feels here."},
						"narrative_purpose": {"type": "STRING", "description": "How does this zone advance the plot? What happens here that could not happen anywhere else? What does the player learn or gain?"},
						"landmarks": {
							"type": "ARRAY",
							"description": "Describe 2-3 key landmarks in this zone.",
							"items": {"type": "STRING"}
						},
						"apex_objective": {"type": "STRING", "description": "The main challenge to clear this zone. Towns: a gym leader battle or key NPC event. Routes: surviving the journey or a trainer gauntlet. Dungeons: a boss fight, puzzle, or story climax."},
						"validation_token": {"type": "STRING", "description": "The item or ability granted after completing the Apex Objective (e.g. 'Volcano Badge', 'Level 2 Clearance')."},
						"hard_gates": {
							"type": "ARRAY",
							"description": "Physical barriers early in the zone requiring a specific item/ability to bypass.",
							"items": {"type": "STRING"}
						},
						"soft_gates": {
							"type": "ARRAY",
							"description": "Skill checks like high-level enemies or hazards that make progress difficult without the right checkpoint reward.",
							"items": {"type": "STRING"}
						},
						"quest_unit": {
							"type": "OBJECT",
							"description": "The Objective Loop structure for this zone.",
							"properties": {
								"introduction": {"type": "STRING", "description": "The Hook: Player arrives and identifies the Apex Objective."},
								"barrier": {"type": "STRING", "description": "The Lock: The path is blocked by a physical or narrative gate."},
								"diversion": {"type": "STRING", "description": "The Sub-Quest: Player must find an NPC/Location to acquire the key."},
								"conflict": {"type": "STRING", "description": "The Friction: Antagonist Force interferes with the search."},
								"resolution": {"type": "STRING", "description": "The Checkpoint: Player gains the key and unlocks the next area."}
							},
							"required": ["introduction", "barrier", "diversion", "conflict", "resolution"]
						},
						"zone_type": {"type": "INTEGER", "description": "0=TOWN (safe hub with buildings/shops/healing — the ONLY type that contains service buildings), 1=ROUTE (outdoor path connecting locations, wild encounters), 2=DUNGEON (dangerous enclosed area with boss/climax). Choose based on narrative role, not aesthetics."},
						"base_level": {"type": "INTEGER", "description": "The minimum wild encounter level in this zone. Use a Regional Tier System: first zone ~2-7, second ~8-14, third ~15-22, scaling upward as the player progresses."},
						"max_level": {"type": "INTEGER", "description": "The maximum wild encounter level in this zone. Should be a few levels above base_level."},
						"connected_regions": {
							"type": "ARRAY",
							"description": "Array of connected zone IDs to form a node graph.",
							"items": {"type": "STRING"}
						}
					},
					"required": ["id", "name", "description", "narrative_purpose", "landmarks", "apex_objective", "validation_token", "hard_gates", "soft_gates", "quest_unit", "zone_type", "base_level", "max_level", "connected_regions"]
				}
			}
		},
		"required": ["zones"]
	}
	
	var system_prompt = """You are an expert game designer. Based on the provided theme, plot, and characters, generate a JSON structure defining the regions (zones) of the game world.
There MUST be exactly %d zones total.
The 'zones' array must form a cohesive node graph of interconnected areas utilizing a "Lock and Key" Geography (Metroidvania style) progression.

=== ZONE TYPE DEFINITIONS ===
Each zone MUST be one of three types. Choose the type that fits the zone's NARRATIVE ROLE, not its name or aesthetic.

TOWN (zone_type = 0):
- The player's safe hub. A settlement, village, city, outpost, camp, or station.
- Contains buildings the player can enter: healing facilities, shops, quest givers, gyms/arenas.
- This is the ONLY zone type that generates buildings like healing centers, shops, and markets. These are interior locations within the town, NOT separate zones.
- No wild encounters inside town limits.
- Narrative role: exposition, rest, preparation, NPC conversations, receiving quests.

ROUTE (zone_type = 1):
- The connective tissue between towns and dungeons. A road, trail, forest path, mountain pass, river crossing, desert stretch, or any outdoor traversal area.
- Features wild encounters, trainer battles, and environmental obstacles.
- Narrative role: journey, discovery, ambush points, world-building through environmental storytelling.

DUNGEON (zone_type = 2):
- A dangerous, enclosed location the player must explore and conquer. A cave, tower, factory, sunken ship, haunted mansion, laboratory, or any hostile interior/exterior with a clear objective.
- Features high encounter rates, puzzles, and a boss or climactic event at the end.
- Narrative role: challenge, climax, confrontation. The apex objective lives here.

=== ZONE COMPOSITION RULES ===
1. NARRATIVE FLOW: Zones must tell the story in order. Each zone should advance the plot from the previous one. The first zone introduces the world, middle zones escalate tension, and the final zone resolves the story.
2. STRUCTURAL PATTERN: A well-designed world alternates zone types. A typical flow is: Town → Route → Town → Route → Dungeon → Town. Never place two dungeons back-to-back. Routes should separate major locations.
3. STARTING ZONE: The very first zone MUST be a Town (zone_type = 0). This is where the player begins, meets their first NPCs, and receives their starter.
4. UNIQUE IDENTITY: Each zone must have a distinct theme, aesthetic, and narrative purpose. No two zones should feel like the same place. Vary biomes, architecture, and atmosphere.
5. SERVICES BELONG IN TOWNS: Healing facilities, shops, markets, and other player services are buildings INSIDE towns. They should never be standalone zones. If the player needs to heal or buy items, they visit a town.
6. DUNGEON PURPOSE: Every dungeon must serve a clear narrative purpose — it's where a major conflict, discovery, or boss encounter happens. Don't create a dungeon just to have one.
7. GRAPH CONNECTIVITY: Every zone must connect to at least one other zone. The graph should be roughly linear for the main story path, with optional branches for side content.
8. ESCALATION: Each successive zone should feel more dangerous and narratively intense than the last. Stakes rise as the player progresses.

REGIONAL TIER SYSTEM (Level Scaling):
Each zone MUST have a base_level and max_level that define the wild encounter level range.
Zones scale progressively outward from the starting area:
- Zone 1 (Starter Area): base_level ~2, max_level ~7
- Zone 2 (First Trek): base_level ~8, max_level ~14
- Zone 3 (Mid Game): base_level ~15, max_level ~22
- Zone 4 (Late Game): base_level ~23, max_level ~32
- Zone 5+ (Endgame): base_level ~33, max_level ~45
Towns should use the same level range as the routes/dungeons near them.""" % numZones
	
	var full_prompt = system_prompt + "\n\n" + context
	
	generation_progress.emit("Stage 2/4: Requesting World Zones...")
	llm_client.generate_json(full_prompt, schema)

# --- Stage 2b: Zone Narrative Blocks (one LLM call per zone) ---
func _start_zone_narratives():
	print("\n>>> Stage 2b: Zone Narrative Blocks\n")

	current_stage = GenerationStage.WORLD_ZONE_NARRATIVES
	generation_stage_changed.emit(current_stage)

	_pending_narrative_zones = []
	_pending_narrative_zones.append_array(current_world_data.zones)
	_total_narrative_zones = _pending_narrative_zones.size()
	_current_narrative_zone_index = -1

	_generate_next_zone_narrative()

func _generate_next_zone_narrative():
	if _pending_narrative_zones.is_empty():
		print("[Orchestrator] All zone narrative blocks generated.")
		_narratives_complete = true
		_check_parallel_stage_2b_3_complete()
		return

	var zone = _pending_narrative_zones[0]
	var current_num = _current_narrative_zone_index + 2

	generation_progress.emit("Stage 2b: Generating narrative block %d/%d: %s..." % [current_num, _total_narrative_zones, zone.name])

	# Build context: world narrative
	var context = "=== WORLD NARRATIVE ===\n"
	context += "Theme: %s\n" % current_world_data.theme_prompt
	context += "Plot: %s\n" % current_world_data.plot_summary
	context += "Track A (Personal Quest): %s\n" % current_world_data.track_a_personal_quest
	context += "Track B (Disruptor): %s\n" % current_world_data.track_b_disruptor
	context += "Intersection Events: %s\n" % ", ".join(current_world_data.intersection_events)
	context += "Convergence Point: %s\n" % current_world_data.convergence_point
	context += "Resolution: %s\n" % current_world_data.resolution

	# List all zones for awareness of the full world
	context += "\n=== ALL ZONES (in order) ===\n"
	for z in current_world_data.zones:
		var type_str = ["Town", "Route", "Dungeon"][z.zone_type]
		context += "- %s (ID: %s, Type: %s): %s\n" % [z.name, z.id, type_str, z.description]

	# Include narrative blocks from previously generated zones
	var previous_zones_with_narratives: Array[RegionData] = []
	for i in range(_current_narrative_zone_index + 1):
		previous_zones_with_narratives.append(current_world_data.zones[i])

	if not previous_zones_with_narratives.is_empty():
		context += "\n=== PREVIOUSLY GENERATED NARRATIVE BLOCKS ===\n"
		for pz in previous_zones_with_narratives:
			context += "\n--- %s (%s) ---\n%s\n" % [pz.name, pz.id, pz.narrative_block]

	# Current zone details
	context += "\n=== CURRENT ZONE TO GENERATE NARRATIVE FOR ===\n"
	context += "Name: %s\n" % zone.name
	context += "ID: %s\n" % zone.id
	context += "Type: %s\n" % ["Town", "Route", "Dungeon"][zone.zone_type]
	context += "Description: %s\n" % zone.description
	context += "Narrative Purpose: %s\n" % zone.narrative_purpose
	context += "Apex Objective: %s\n" % zone.apex_objective
	context += "Validation Token: %s\n" % zone.validation_token
	context += "Landmarks: %s\n" % ", ".join(zone.landmarks)
	context += "Quest Unit: Introduction: %s | Barrier: %s | Diversion: %s | Conflict: %s | Resolution: %s\n" % [zone.quest_unit_introduction, zone.quest_unit_barrier, zone.quest_unit_diversion, zone.quest_unit_conflict, zone.quest_unit_resolution]

	var schema = {
		"type": "OBJECT",
		"properties": {
			"zone_id": {"type": "STRING", "description": "The exact ID of the zone."},
			"narrative_block": {"type": "STRING", "description": "A detailed narrative block describing all the plot points, story beats, character interactions, and events that take place in this zone. This should flow naturally from previous zones and set up subsequent ones."}
		},
		"required": ["zone_id", "narrative_block"]
	}

	var system_prompt = """You are a Lead Narrative Designer for a retro 2D monster-taming game. Your task is to write a detailed narrative block for a single zone.

This narrative block should describe:
- What specific plot points happen in this zone
- How the story progresses here (both Track A and Track B)
- Key character moments, revelations, or turning points
- How this zone's events connect to previous zones and set up what comes next
- Any intersection events between the two narrative tracks that occur here

The narrative should feel like a natural continuation of the story from previous zones. Do not repeat plot points already covered in earlier zones. Advance the story forward."""

	var full_prompt = system_prompt + "\n\n" + context

	llm_client.generate_json(full_prompt, schema)

func _process_zone_narrative(data: Dictionary):
	var zid = data.get("zone_id", "")
	var narrative = data.get("narrative_block", "")

	if zid != "":
		for z in current_world_data.zones:
			if z.id == zid:
				z.narrative_block = narrative
				print("[Orchestrator] Narrative block set for zone: %s" % z.name)
				break

	# Pop the successfully processed zone and advance index
	_pending_narrative_zones.pop_front()
	_current_narrative_zone_index += 1

	if _pending_narrative_zones.is_empty():
		print("[Orchestrator] All zone narrative blocks generated.")
		_narratives_complete = true
		_check_parallel_stage_2b_3_complete()
	else:
		_generate_next_zone_narrative()

func _check_parallel_stage_2b_3_complete():
	# Both zone narratives AND pokedex must complete before we proceed
	if _narratives_complete and _pokedex_complete:
		print("[Orchestrator] Both narratives + pokedex complete. Starting parallel encounters + moves.")
		# Now launch encounters (3b) and moves base (4a) in PARALLEL
		_encounters_complete = false
		_moves_base_complete = false
		_start_stage_3b_zone_encounters()
		_start_stage_4a_moves_base_parallel()
	elif _narratives_complete:
		generation_progress.emit("Zone narratives done, waiting for Pokedex to finish...")
	elif _pokedex_complete:
		generation_progress.emit("Pokedex done, waiting for zone narratives to finish...")

# --- Stage 3: Pokedex (parallel version using dedicated LLM client) ---
func _start_stage_3_pokedex_parallel():
	print("\n>>> Stage 3: Pokedex (running in parallel with zone narratives)\n")

	# Create a dedicated LLM client for pokedex so it runs in parallel with narratives
	if _pokedex_llm_client and _pokedex_llm_client.is_inside_tree():
		_pokedex_llm_client.queue_free()
	_pokedex_llm_client = LLMClient.new()
	_pokedex_llm_client.name = "PokedexLLMClient"
	add_child(_pokedex_llm_client)
	_pokedex_llm_client.generation_completed.connect(_on_pokedex_completed)
	_pokedex_llm_client.generation_failed.connect(_on_llm_error)

	var context = "Theme: %s\nPlot: %s\n" % [current_world_data.theme_prompt, current_world_data.plot_summary]
	context += "Zones:\n"
	for z in current_world_data.zones:
		var type_str = ["Town", "Route", "Dungeon"][z.zone_type]
		context += "- %s (%s, Type: %s): %s\n" % [z.name, z.id, type_str, z.description]

	var numPokemon = 21

	var schema = {
		"type": "OBJECT",
		"properties": {
			"pokedex": {
				"type": "ARRAY",
				"description": "The complete list of exactly %d new Pokemon native to this world." % numPokemon,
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
						"imagePrompt": {"type": "STRING", "description": "A highly detailed, visually descriptive prompt for an image AI generator to create this Pokemon's sprite."}
					},
					"required": ["id", "name", "types", "description", "hp", "attack", "defense", "special_attack", "special_defense", "speed", "imagePrompt"]
				}
			}
		},
		"required": ["pokedex"]
	}

	var system_prompt = """You are an expert Pokemon game designer. Based on the provided theme, plot, and zones, generate a JSON structure defining the complete Pokedex of this world.
There MUST be exactly %d Pokemon total.
IMPORTANT RULES FOR GENERATING THE POKEDEX ARRAY:
1. Most Pokemon should be part of a 3-stage evolution line (Base -> Stage 1 -> Stage 2).
2. Some Pokemon should be part of a 2-stage evolution line.
3. A few Pokemon should have no evolutions (1 form only).
4. Include 3 distinct starter evolution lines (Base -> Stage 1 -> Stage 2) suitable for the beginning of the game. These should be thematically diverse.""" % numPokemon

	var full_prompt = system_prompt + "\n\n" + context

	generation_progress.emit("Stage 3: Requesting Pokedex Data (parallel with narratives)...")
	_pokedex_llm_client.generate_json(full_prompt, schema)

func _on_pokedex_completed(data: Dictionary):
	generation_progress.emit("Parsing Pokedex Data...")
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
		p.movepool = []
		p.image_prompt = pd.get("imagePrompt", "")
		current_world_data.pokedex.append(p)
		_pending_pokedex_images.append(p)

	print("[Orchestrator] Pokedex generated: %d Pokemon" % current_world_data.pokedex.size())
	_pokedex_complete = true
	_check_parallel_stage_2b_3_complete()

func _on_llm_completed(data: Dictionary):
	if current_pokemon_data:
		_process_pokemon_data(data)
	elif current_world_data:
		match current_stage:
			GenerationStage.WORLD_NARRATIVE:
				_process_stage_1(data)
			GenerationStage.WORLD_ZONES:
				_process_stage_2(data)
			GenerationStage.WORLD_ZONE_NARRATIVES:
				_process_zone_narrative(data)
			# WORLD_POKEDEX handled by _pokedex_llm_client -> _on_pokedex_completed
			GenerationStage.WORLD_ZONE_ENCOUNTERS:
				_process_stage_3b(data)
			# WORLD_MOVES_BASE handled by _encounters_llm_client -> _on_moves_base_completed
			GenerationStage.WORLD_MOVES_ASSIGNMENTS:
				_process_stage_4b(data)
			# WORLD_MOVES_EFFECTS is handled by parallel clients
			# WORLD_ZONES_ASSETS is handled by parallel zone generators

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
	
	image_prompt_text += " 2D game asset, isolated on a pure flat bright green background (#00FF00). Flat lighting, zero cast shadows, no ground plane, no floor. The character has a thick, solid black outline. Clean die-cut concept art style. floating in the center of the frame"
	
	generation_progress.emit("Requesting Image Generation from Flux...")
	image_client.generate_image(image_prompt_text)

func _process_stage_1(data: Dictionary):
	generation_progress.emit("Parsing Stage 1 Narrative...")
	current_world_data.id = str(randi())
	current_world_data.name = data.get("name", "Unknown Region")
	current_world_data.description = data.get("description", "")
	current_world_data.plot_summary = data.get("plot_summary", "")
	current_world_data.track_a_personal_quest = data.get("track_a_personal_quest", "")
	current_world_data.track_b_disruptor = data.get("track_b_disruptor", "")
	current_world_data.intersection_events = dict_get_string_array(data, "intersection_events")
	current_world_data.convergence_point = data.get("convergence_point", "")
	current_world_data.resolution = data.get("resolution", "")
		
	_start_stage_2_zones()

func _process_stage_2(data: Dictionary):
	generation_progress.emit("Parsing Stage 2 Zones...")
	var zones_data = data.get("zones", [])
	for zone_dict in zones_data:
		var z = RegionData.new()
		z.id = zone_dict.get("id", str(randi()))
		z.name = zone_dict.get("name", "")
		z.description = zone_dict.get("description", "")
		z.narrative_purpose = zone_dict.get("narrative_purpose", "")
		z.landmarks = dict_get_string_array(zone_dict, "landmarks")
		z.apex_objective = zone_dict.get("apex_objective", "")
		z.validation_token = zone_dict.get("validation_token", "")
		z.hard_gates = dict_get_string_array(zone_dict, "hard_gates")
		z.soft_gates = dict_get_string_array(zone_dict, "soft_gates")
		
		var quest_unit = zone_dict.get("quest_unit", {})
		z.quest_unit_introduction = quest_unit.get("introduction", "")
		z.quest_unit_barrier = quest_unit.get("barrier", "")
		z.quest_unit_diversion = quest_unit.get("diversion", "")
		z.quest_unit_conflict = quest_unit.get("conflict", "")
		z.quest_unit_resolution = quest_unit.get("resolution", "")
		
		z.zone_type = zone_dict.get("zone_type", RegionData.ZoneType.ROUTE) as RegionData.ZoneType
		z.base_level = zone_dict.get("base_level", 1)
		z.max_level = zone_dict.get("max_level", 10)
		z.connected_regions = dict_get_string_array(zone_dict, "connected_regions")
		current_world_data.zones.append(z)

	# Launch zone narratives AND pokedex generation in PARALLEL
	_narratives_complete = false
	_pokedex_complete = false
	_start_zone_narratives()
	_start_stage_3_pokedex_parallel()

# --- Stage 3b: Zone Encounter Assignment ---
func _start_stage_3b_zone_encounters():
	print("\n>>> Stage 3b: Zone Encounter Assignment\n")

	current_stage = GenerationStage.WORLD_ZONE_ENCOUNTERS
	generation_stage_changed.emit(current_stage)

	var context = "=== ZONES (with level tiers) ===\n"
	for z in current_world_data.zones:
		var type_str = ["Town", "Route", "Dungeon"][z.zone_type]
		context += "- %s (ID: %s, Type: %s, Levels %d-%d): %s\n" % [z.name, z.id, type_str, z.base_level, z.max_level, z.description]

	context += "\n=== POKEMON ===\n"
	for p in current_world_data.pokedex:
		var bst = p.hp + p.attack + p.defense + p.special_attack + p.special_defense + p.speed
		var evo_info = ""
		if p.evolves_to != "" and not p.evolves_to.is_empty():
			evo_info = " -> evolves to %s (%s)" % [p.evolves_to, p.evolution_requirements]
		context += "- %s (ID: %s, Types: %s, BST: %d%s): %s\n" % [p.name, p.id, ", ".join(p.types), bst, evo_info, p.description]

	var schema = {
		"type": "OBJECT",
		"properties": {
			"starter_pokemon_ids": {
				"type": "ARRAY",
				"description": "Exactly 3 Pokemon IDs that serve as the starter choices. These MUST be unevolved base-stage Pokemon from 3 different evolution lines.",
				"items": {"type": "STRING"}
			},
			"zone_assignments": {
				"type": "ARRAY",
				"description": "One entry per zone. Assigns wild encounter Pokemon to each zone based on the zone's level tier.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"zone_id": {"type": "STRING", "description": "The exact zone ID."},
						"encounter_pokemon_ids": {
							"type": "ARRAY",
							"description": "Array of Pokemon IDs that can be encountered as wild Pokemon in this zone.",
							"items": {"type": "STRING"}
						}
					},
					"required": ["zone_id", "encounter_pokemon_ids"]
				}
			}
		},
		"required": ["starter_pokemon_ids", "zone_assignments"]
	}

	var system_prompt = """You are an expert Pokemon game designer assigning wild encounters to zones based on a Regional Tier System.

RULES:
1. Pick exactly 3 unevolved base-stage Pokemon as starters. They should be thematically diverse.
2. For each zone, assign Pokemon whose power level matches the zone's level range:
   - Low-level zones (Levels 2-14): Unevolved base-stage Pokemon with lower base stat totals (BST).
   - Mid-level zones (Levels 15-25): Mix of base-stage and mid-evolution Pokemon.
   - High-level zones (Levels 26-40+): Mid and final evolutions, plus any legendaries or rare Pokemon.
3. A Pokemon can appear in multiple zones if its power level fits.
4. Every non-starter, non-legendary Pokemon should appear in at least one zone.
5. Towns (Type: Town) should have few or no wild encounters. Routes and Dungeons should have the most.
6. Consider thematic fit — water-themed Pokemon in coastal/aquatic zones, fire-themed in volcanic zones, etc.
7. Starter Pokemon should NOT appear as wild encounters."""

	var full_prompt = system_prompt + "\n\n" + context

	generation_progress.emit("Stage 3b: Assigning Pokemon to Zones...")
	llm_client.generate_json(full_prompt, schema)

func _process_stage_3b(data: Dictionary):
	generation_progress.emit("Parsing Stage 3b Zone Encounters...")

	# Set starters
	var starter_ids = data.get("starter_pokemon_ids", [])
	for p in current_world_data.pokedex:
		p.is_starter = p.id in starter_ids

	# Process zone assignments
	var assignments = data.get("zone_assignments", [])
	for assignment in assignments:
		var zid = str(assignment.get("zone_id", ""))
		var pokemon_ids = assignment.get("encounter_pokemon_ids", [])

		# Populate zone's possible_encounters
		for z in current_world_data.zones:
			if z.id == zid:
				for pid in pokemon_ids:
					var pid_str = str(pid)
					if not z.possible_encounters.has(pid_str):
						z.possible_encounters.append(pid_str)
				break

		# Populate each pokemon's found_in_zones
		for pid in pokemon_ids:
			var pid_str = str(pid)
			for p in current_world_data.pokedex:
				if p.id == pid_str:
					if not p.found_in_zones.has(zid):
						p.found_in_zones.append(zid)
					break

	_encounters_complete = true
	_check_parallel_stage_3b_4a_complete()

# --- Stage 4a: Base Moves (parallel version using dedicated LLM client) ---
func _start_stage_4a_moves_base_parallel():
	print("\n>>> Stage 4a: Base Moves Generation (parallel with encounters)\n")

	# Create a dedicated LLM client for moves base
	if _encounters_llm_client and _encounters_llm_client.is_inside_tree():
		_encounters_llm_client.queue_free()
	_encounters_llm_client = LLMClient.new()
	_encounters_llm_client.name = "MovesBaseLLMClient"
	add_child(_encounters_llm_client)
	_encounters_llm_client.generation_completed.connect(_on_moves_base_completed)
	_encounters_llm_client.generation_failed.connect(_on_llm_error)

	var context = "Theme: %s\nPlot: %s\n" % [current_world_data.theme_prompt, current_world_data.plot_summary]
	context += "Pokemon List:\n"
	for p in current_world_data.pokedex:
		context += "- %s (ID: %s, Types: %s): %s\n" % [p.name, p.id, ", ".join(p.types), p.description]

	var numMoves: int = floor(current_world_data.pokedex.size() * 1.5)

	var schema = {
		"type": "OBJECT",
		"properties": {
			"moves": {
				"type": "ARRAY",
				"description": "A comprehensive master list of unique, balanced, thematic moves. Generate exactly %d shared moves that cover all elemental types and mechanics." % numMoves,
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING", "description": "e.g. 'scratch', 'cyber_beam'"},
						"name": {"type": "STRING"},
						"type": {"type": "STRING", "description": "The elemental type of the move e.g. 'Normal', 'Electric'"},
						"tier": {"type": "INTEGER", "description": "Power Tier 1-4 based on the Core Scaling Rules."},
						"power": {"type": "INTEGER", "description": "Base power from 0 to 150. 0 for status moves."},
						"accuracy": {"type": "INTEGER", "description": "1 to 100 accuracy."},
						"description": {"type": "STRING", "description": "In-game mechanical description of the move."}
					},
					"required": ["id", "name", "type", "power", "accuracy", "description", "tier"]
				}
			}
		},
		"required": ["moves"]
	}

	var system_prompt = """You are an expert Pokemon game designer. Based on the theme, plot, and the generated Pokemon list, invent a list of retro-style Pokemon moves.
Generate EXACTLY %d moves that form the master move pool for this world.

CORE SCALING RULES & MOVE GENERATION GUIDELINES:
You must strictly adhere to the following power curve based on the "tier" of the move:
- Tier 1 (Levels 1–10, "The Early Game"): Max Base Power (BP): 20–40. Utility moves, weak STAB moves, or basic attacks. High Accuracy (95-100%%), High PP.
- Tier 2 (Levels 11–25, "The Mid Game"): Max Base Power (BP): 45–65. Reliable elemental attacks or moves with minor secondary effects. Medium PP.
- Tier 3 (Levels 26–45, "The Late Game"): Max Base Power (BP): 70–90. Strong staple attacks or powerful setup moves. Lower PP.
- Tier 4 (Levels 46+, "Ultimate Moves"): Max Base Power (BP): 95–120+. Massive damage with drawbacks. Low PP.

Variety: Include a mix of Status (0 power), Physical, and Special moves.
Thematic Consistency: Ensure the moves logically match the creatures and environment you created.
(Note: You do not need to specify the 'effects' logic for these moves yet, just the base info.)""" % numMoves
	var full_prompt = system_prompt + "\n\n" + context

	generation_progress.emit("Stage 4a: Generating Master Move List (parallel with encounters)...")
	_encounters_llm_client.generate_json(full_prompt, schema)

func _on_moves_base_completed(data: Dictionary):
	generation_progress.emit("Parsed Moves Base Data...")
	current_world_data.moves = data.get("moves", [])
	print("[Orchestrator] Moves base generated: %d moves" % current_world_data.moves.size())
	_moves_base_complete = true
	_check_parallel_stage_3b_4a_complete()

func _check_parallel_stage_3b_4a_complete():
	if _encounters_complete and _moves_base_complete:
		print("[Orchestrator] Both encounters + moves base complete. Starting move assignments.")
		_start_stage_4b_assignments()
	elif _encounters_complete:
		generation_progress.emit("Encounters done, waiting for moves base to finish...")
	elif _moves_base_complete:
		generation_progress.emit("Moves base done, waiting for encounters to finish...")

# --- Stage 4b: Move Assignments ---
func _start_stage_4b_assignments():
	print("\n>>> Stage 4b: Move Assignments\n")
	
	current_stage = GenerationStage.WORLD_MOVES_ASSIGNMENTS
	generation_stage_changed.emit(current_stage)
	
	var context = "Moves List:\n"
	for m in current_world_data.moves:
		context += "- %s (ID: %s, Tier: %s, Type: %s): %s\n" % [m.get("name", ""), m.get("id", ""), m.get("tier", 1), m.get("type", ""), m.get("description", "")]
		
	context += "\nPokemon List:\n"
	for p in current_world_data.pokedex:
		context += "- %s (ID: %s, Types: %s): %s\n" % [p.name, p.id, ", ".join(p.types), p.description]
		
	var schema = {
		"type": "OBJECT",
		"properties": {
			"pokemon_move_assignments": {
				"type": "ARRAY",
				"description": "Assignments mapping each generated Pokemon to their learnset and compatible TM/item moves.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"pokemon_id": {"type": "STRING", "description": "The exact ID of the Pokemon."},
						"level_up_moves": {
							"type": "ARRAY",
							"description": "10 to 15 moves learned by leveling up. Pull exclusively from the 'moves' array IDs, matching the move's Tier to the appropriate level range. Do not grant a move every level, space them every 3-5 levels.",
							"items": {
								"type": "OBJECT",
								"properties": {
									"level": {"type": "INTEGER", "description": "Level the move is learned."},
									"move_id": {"type": "STRING", "description": "The EXACT ID of the move learned from the Moves List."}
								},
								"required": ["level", "move_id"]
							}
						},
						"item_moves": {
							"type": "ARRAY",
							"description": "List of compatible move IDs from the shared 'moves' array that this Pokemon can learn via items/TMs.",
							"items": {"type": "STRING"}
						}
					},
					"required": ["pokemon_id", "level_up_moves", "item_moves"]
				}
			}
		},
		"required": ["pokemon_move_assignments"]
	}
	
	var system_prompt = "You are assigning move learnsets for Pokemon. Based on the provided Moves List and Pokemon List, assign each Pokemon its specific level-up learnset and item compatible moves strictly drawing from the generated master move pool. Do NOT invent move IDs that are not present in the master list."
	var full_prompt = system_prompt + "\n\n" + context
	
	generation_progress.emit("Stage 4b/4c: Requesting Pokemon Move Assignments...")
	llm_client.generate_json(full_prompt, schema)

func _process_stage_4b(data: Dictionary):
	generation_progress.emit("Parsing Stage 4b Assignments...")
	var assignments = data.get("pokemon_move_assignments", [])
	
	# Assign the specific learnsets and machine moves
	for assignment in assignments:
		var pid = assignment.get("pokemon_id", "")
		if pid != "":
			for p in current_world_data.pokedex:
				if p.id == pid:
					p.movepool = assignment.get("level_up_moves", [])
					p.machine_moves = dict_get_string_array(assignment, "item_moves")
					break
	
	# Fallback logic to give a basic move if the LLM hallucinated the assignment or left it empty
	for p in current_world_data.pokedex:
		if p.movepool.is_empty() and current_world_data.moves.size() > 0:
			var rand_move = current_world_data.moves[randi() % current_world_data.moves.size()]
			p.movepool.append({"level": 1, "move_id": rand_move.get("id", "")})
			
	_start_stage_4c_effects()

# --- Stage 4c: Move Effects (ALL fired in parallel) ---
func _start_stage_4c_effects():
	print("\n>>> Stage 4c: Move Effects Generation (ALL %d in parallel)\n" % current_world_data.moves.size())

	current_stage = GenerationStage.WORLD_MOVES_EFFECTS
	generation_stage_changed.emit(current_stage)

	_pending_effect_moves = current_world_data.moves.duplicate()
	_total_effect_moves = _pending_effect_moves.size()
	_parallel_effects_completed = 0
	_parallel_effects_total = _total_effect_moves

	# Clean up any old clients
	for c in _parallel_effect_clients:
		if c and c.is_inside_tree():
			c.queue_free()
	_parallel_effect_clients.clear()

	generation_progress.emit("Stage 4c: Firing %d move effect requests in parallel..." % _parallel_effects_total)

	# Fire ALL move effect requests at once, each with its own LLM client
	for i in range(_pending_effect_moves.size()):
		var move = _pending_effect_moves[i]
		_fire_single_move_effect(move, i)

func _fire_single_move_effect(move: Dictionary, index: int):
	var client = LLMClient.new()
	client.name = "MoveEffectClient_%d" % index
	add_child(client)
	_parallel_effect_clients.append(client)
	client.generation_completed.connect(_on_parallel_effect_completed)
	client.generation_failed.connect(_on_llm_error)

	var schema = {
		"type": "OBJECT",
		"properties": {
			"move_id": {"type": "STRING", "description": "The exact ID of the move."},
			"effects": {
				"type": "ARRAY",
				"description": "List of effects triggered by this move.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"trigger": {"type": "STRING", "description": "Allowed: 'on_hit', 'on_use', 'on_miss'"},
						"condition": {
							"type": "OBJECT",
							"description": "Conditions for this effect. e.g. {'chance': 0.1} for 10% chance.",
							"properties": {"chance": {"type": "NUMBER"}}
						},
						"action": {"type": "STRING", "description": "Allowed: 'deal_damage', 'apply_status', 'modify_stat', 'heal', 'recoil', 'lifesteal'"},
						"target": {"type": "STRING", "description": "Allowed: 'enemy', 'self', 'all_enemies'"},
						"status_type": {"type": "STRING", "description": "If action=apply_status. Allowed: 'burn', 'freeze', 'paralysis', 'poison', 'sleep', 'confusion', 'flinch'"},
						"stat": {"type": "STRING", "description": "If action=modify_stat. Allowed: 'attack', 'defense', 'special_attack', 'special_defense', 'speed', 'accuracy', 'evasion'"},
						"stages": {"type": "INTEGER", "description": "If action=modify_stat. e.g. 1, -1"},
						"percent": {"type": "NUMBER", "description": "If action is heal, recoil, or lifesteal. A float between 0.0 and 1.0 representing percentage."}
					},
					"required": ["trigger", "action", "target"]
				}
			}
		},
		"required": ["move_id", "effects"]
	}

	var prompt = """You are an expert Pokemon game programmer. Generate the mechanical effects array for this single move.
You MUST construct the "effects" array using ONLY the exact values described below. Do NOT invent new actions, targets, stats, or status types.

TRIGGERS: 'on_hit', 'on_use', 'on_miss'
ACTIONS: 'deal_damage', 'apply_status', 'modify_stat', 'heal', 'recoil', 'lifesteal'
TARGETS: 'enemy', 'self', 'all_enemies'
STATUS TYPES: 'burn', 'freeze', 'paralysis', 'poison', 'sleep', 'confusion', 'flinch'
STATS: 'attack', 'defense', 'special_attack', 'special_defense', 'speed', 'accuracy', 'evasion'
CONDITION: {'chance': 0.0-1.0} for probabilistic effects.

Attacking moves (power > 0) should have 'deal_damage' as first effect. Status moves (power = 0) should NOT have 'deal_damage'.

--- MOVE TO GENERATE EFFECTS FOR ---
Name: %s
ID: %s
Type: %s
Power: %s
Accuracy: %s
Description: %s
""" % [move.get("name", ""), move.get("id", ""), move.get("type", ""), move.get("power", 0), move.get("accuracy", 100), move.get("description", "")]

	client.generate_json(prompt, schema)

func _on_parallel_effect_completed(data: Dictionary):
	var mid = data.get("move_id", "")
	var efs = data.get("effects", [])

	if mid != "":
		for i in range(current_world_data.moves.size()):
			if current_world_data.moves[i].get("id", "") == mid:
				current_world_data.moves[i]["effects"] = efs
				break

	_parallel_effects_completed += 1
	generation_progress.emit("Stage 4c: Move effects %d/%d complete..." % [_parallel_effects_completed, _parallel_effects_total])

	if _parallel_effects_completed >= _parallel_effects_total:
		print("[Orchestrator] All %d move effects generated in parallel!" % _parallel_effects_total)
		# Clean up parallel clients
		for c in _parallel_effect_clients:
			if c and c.is_inside_tree():
				c.queue_free()
		_parallel_effect_clients.clear()
		_pending_effect_moves.clear()
		_finish_stage_4c()

func _restart_parallel_effects():
	# For resume after pause — re-fire any moves that don't have effects yet
	var remaining: Array = []
	for move in current_world_data.moves:
		if not move.has("effects") or move.get("effects", []).is_empty():
			remaining.append(move)
	if remaining.is_empty():
		_finish_stage_4c()
		return
	_parallel_effects_completed = _parallel_effects_total - remaining.size()
	for c in _parallel_effect_clients:
		if c and c.is_inside_tree():
			c.queue_free()
	_parallel_effect_clients.clear()
	generation_progress.emit("Resuming %d remaining move effects in parallel..." % remaining.size())
	for i in range(remaining.size()):
		_fire_single_move_effect(remaining[i], i)

func _finish_stage_4c():
	generation_progress.emit("All move effects generated!")
	_total_pokedex_images = _pending_pokedex_images.size()
	if _total_pokedex_images > 0:
		_process_next_image()
	else:
		_start_stage_5_zones()

func _process_next_image():
	if _pending_pokedex_images.is_empty():
		_start_stage_5_zones()
		return
		
	current_pokemon_data = _pending_pokedex_images.pop_front()
	var current = _total_pokedex_images - _pending_pokedex_images.size()
	generation_progress.emit("Generating Image %d of %d: %s..." % [current, _total_pokedex_images, current_pokemon_data.name])
	var final_prompt = current_pokemon_data.image_prompt + " 2D game asset, isolated on a pure flat bright green background (#00FF00). Flat lighting, zero cast shadows, no ground plane, no floor. The character has a thick, solid black outline. Clean die-cut concept art style. floating in the center of the frame"
	image_client.generate_image(final_prompt)

func _start_stage_5_zones():
	print(">>> Stage 5: Zone Map and NPCs Assets (ALL in parallel)\n")
	current_stage = GenerationStage.WORLD_ZONES_ASSETS
	generation_stage_changed.emit(current_stage)

	_pending_zones.clear()
	_pending_zones.append_array(current_world_data.zones)
	_total_zones = _pending_zones.size()
	_parallel_zones_completed = 0
	_parallel_zones_total = _total_zones

	# Clean up old generators
	for gen in _active_zone_generators:
		if gen and gen.is_inside_tree():
			gen.queue_free()
	_active_zone_generators.clear()
	if _current_zone_generator:
		_current_zone_generator.queue_free()
		_current_zone_generator = null

	generation_progress.emit("Stage 5: Launching %d zone generators in parallel..." % _parallel_zones_total)

	# Fire ALL zone generators at once
	for i in range(_pending_zones.size()):
		var region = _pending_zones[i]
		_launch_zone_generator(region, i + 1)

func _launch_zone_generator(region: RegionData, zone_num: int):
	var gen = load("res://generators/zone_generator.gd").new()
	add_child(gen)
	_active_zone_generators.append(gen)
	gen.progress_update.connect(func(msg): generation_progress.emit("[Zone %d] %s" % [zone_num, msg]))
	gen.error_occurred.connect(_on_llm_error)
	gen.generation_complete.connect(_on_parallel_zone_generated.bind(region))
	generation_progress.emit("Launching zone %d/%d: %s..." % [zone_num, _parallel_zones_total, region.name])
	gen.generate_zone(region, current_world_data)

func _on_parallel_zone_generated(zone_data: ZoneGenerationData, region: RegionData):
	_parallel_zones_completed += 1
	generation_progress.emit("Zone completed (%d/%d): %s" % [_parallel_zones_completed, _parallel_zones_total, region.name])

	# Remove completed zone from pending
	var idx = _pending_zones.find(region)
	if idx >= 0:
		_pending_zones.remove_at(idx)

	# Queue building interiors for generation
	var new_interiors: Array[RegionData] = []
	for b in zone_data.buildings:
		var interior = RegionData.new()
		interior.id = b.interior_zone_id
		interior.name = b.name + " Interior"
		interior.description = "The interior of " + b.name
		interior.zone_type = 2
		interior.connected_regions.append(zone_data.zone_id)
		current_world_data.zones.append(interior)
		new_interiors.append(interior)

	if new_interiors.size() > 0:
		# Launch interior zone generators in parallel too
		_parallel_zones_total += new_interiors.size()
		_total_zones += new_interiors.size()
		for interior_region in new_interiors:
			_pending_zones.append(interior_region)
			_launch_zone_generator(interior_region, _parallel_zones_total)

	# Check if ALL zones (including interiors) are done
	if _parallel_zones_completed >= _parallel_zones_total:
		print("[Orchestrator] All %d zones generated in parallel!" % _parallel_zones_total)
		# Clean up
		for gen in _active_zone_generators:
			if gen and gen.is_inside_tree():
				gen.queue_free()
		_active_zone_generators.clear()
		_finish_world_generation()

func _restart_parallel_zones():
	# For resume after pause — re-launch generators for any zones still pending
	for gen in _active_zone_generators:
		if gen and gen.is_inside_tree():
			gen.queue_free()
	_active_zone_generators.clear()

	if _pending_zones.is_empty():
		_finish_world_generation()
		return

	_parallel_zones_completed = _parallel_zones_total - _pending_zones.size()
	generation_progress.emit("Resuming %d remaining zones in parallel..." % _pending_zones.size())
	for i in range(_pending_zones.size()):
		var region = _pending_zones[i]
		_launch_zone_generator(region, _parallel_zones_completed + i + 1)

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
	if _is_paused:
		# Don't reset state when paused — user can resume
		return
	# Enter paused state instead of resetting — user can press Resume to retry
	print("[Orchestrator] LLM Error: %s — entering paused state so you can resume." % msg)
	_is_paused = true
	generation_progress.emit(">> Generation FAILED: %s — Press Resume to retry." % msg)
	generation_paused.emit()
	error_occurred.emit("LLM Error (paused, resumable): " + msg)

func _on_image_completed(texture: ImageTexture):
	if current_pokemon_data:
		current_pokemon_data.image_texture = texture
		pokemon_generated.emit(current_pokemon_data)
		
		if current_world_data != null and current_stage == GenerationStage.WORLD_MOVES_EFFECTS:
			_process_next_image()
		else:
			generation_progress.emit("Image generation complete!")
			current_pokemon_data = null

func _on_image_error(msg: String):
	error_occurred.emit("Image Error: " + msg)
	if current_pokemon_data:
		pokemon_generated.emit(current_pokemon_data)
		
		if current_world_data != null and current_stage == GenerationStage.WORLD_MOVES_EFFECTS:
			_process_next_image()
		else:
			current_pokemon_data = null

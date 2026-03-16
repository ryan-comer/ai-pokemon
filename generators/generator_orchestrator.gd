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
	# Also cancel the zone generator's LLM client if we're in that stage
	if current_stage == GenerationStage.WORLD_ZONES_ASSETS and _current_zone_generator:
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
		# Zone assets use a separate zone generator with its own LLM client
		_generate_next_zone()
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
		_start_stage_3_moves()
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
	_generate_next_zone_narrative()

# --- Stage 3: Pokedex ---
func _start_stage_3_moves():
	print("\n>>> Stage 3: Pokedex\n")
	
	current_stage = GenerationStage.WORLD_POKEDEX
	generation_stage_changed.emit(current_stage)
	
	var context = "Theme: %s\nPlot: %s\n" % [current_world_data.theme_prompt, current_world_data.plot_summary]
	context += "Zones:\n"
	for z in current_world_data.zones:
		var type_str = ["Town", "Route", "Dungeon"][z.zone_type]
		context += "- %s (%s, Type: %s): %s\n" % [z.name, z.id, type_str, z.description]
		
	var numPokemon = 21;
	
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
	
	generation_progress.emit("Stage 3/4: Requesting Pokedex Data...")
	llm_client.generate_json(full_prompt, schema)

# --- Stage 4a: Base Moves ---
func _start_stage_4a_moves_base():
	print("\n>>> Stage 4a: Base Moves Generation\n")
	
	current_stage = GenerationStage.WORLD_MOVES_BASE
	generation_stage_changed.emit(current_stage)
	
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
	
	generation_progress.emit("Stage 4a/4c: Generating Master Move List...")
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
			GenerationStage.WORLD_ZONE_NARRATIVES:
				_process_zone_narrative(data)
			GenerationStage.WORLD_POKEDEX:
				_process_stage_3(data)
			GenerationStage.WORLD_ZONE_ENCOUNTERS:
				_process_stage_3b(data)
			GenerationStage.WORLD_MOVES_BASE:
				_process_stage_4a(data)
			GenerationStage.WORLD_MOVES_ASSIGNMENTS:
				_process_stage_4b(data)
			GenerationStage.WORLD_MOVES_EFFECTS:
				_process_stage_4c(data)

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

	_start_zone_narratives()

func _process_stage_3(data: Dictionary):
	generation_progress.emit("Parsing Stage 3 Pokedex...")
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
		p.movepool = [] # Will be populated in Stage 4
		p.image_prompt = pd.get("imagePrompt", "")
		current_world_data.pokedex.append(p)
		_pending_pokedex_images.append(p)

	_start_stage_3b_zone_encounters()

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

	_start_stage_4a_moves_base()

func _process_stage_4a(data: Dictionary):
	generation_progress.emit("Parsed Stage 4a Moves...")
	current_world_data.moves = data.get("moves", [])
	
	# Pass execution to 4b
	_start_stage_4b_assignments()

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

# --- Stage 4c: Move Effects (one LLM call per move) ---
func _start_stage_4c_effects():
	print("\n>>> Stage 4c: Move Effects Generation (per-move)\n")

	current_stage = GenerationStage.WORLD_MOVES_EFFECTS
	generation_stage_changed.emit(current_stage)

	_pending_effect_moves = current_world_data.moves.duplicate()
	_total_effect_moves = _pending_effect_moves.size()
	_current_effect_move_index = -1

	_generate_next_move_effect()

func _generate_next_move_effect():
	if _pending_effect_moves.is_empty():
		_finish_stage_4c()
		return

	var move = _pending_effect_moves[0]
	var current_num = _current_effect_move_index + 2

	generation_progress.emit("Stage 4c: Generating effect %d/%d: %s..." % [current_num, _total_effect_moves, move.get("name", "?")])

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

TRIGGERS (when the effect activates):
- 'on_hit': Activates when the move successfully hits the target.
- 'on_use': Activates immediately when the move is used, regardless of hit or miss. Use for self-buffing or setup moves.
- 'on_miss': Activates only when the move fails to hit.

ACTIONS (what the effect does):
- 'deal_damage': Deals direct HP damage to the target based on the move's power stat. Most attacking moves have this.
- 'apply_status': Inflicts a status condition on the target. Requires 'status_type'. Often paired with a 'condition' chance.
- 'modify_stat': Raises or lowers a combat stat by a number of stages. Requires 'stat' and 'stages' (positive = buff, negative = debuff).
- 'heal': Restores HP to the target as a percentage of their max HP. Requires 'percent' (0.0 to 1.0).
- 'recoil': The user takes self-damage as a percentage of the damage they just dealt. Requires 'percent' (0.0 to 1.0). This is a drawback.
- 'lifesteal': The user heals for a percentage of the damage they just dealt. Requires 'percent' (0.0 to 1.0).

TARGETS (who the effect applies to):
- 'enemy': The opposing Pokemon being attacked.
- 'self': The Pokemon using the move.
- 'all_enemies': All opposing Pokemon (for multi-target moves).

STATUS TYPES (for 'apply_status' action):
- 'burn': Fire damage over time each turn. Also reduces the target's physical attack power.
- 'freeze': Target is completely frozen and cannot act. May thaw randomly.
- 'paralysis': Target's speed is drastically reduced. Has a chance to be fully paralyzed and skip their turn.
- 'poison': Poison damage over time each turn.
- 'sleep': Target falls asleep and cannot take any actions for several turns.
- 'confusion': Target may hurt itself instead of executing its move.
- 'flinch': Target flinches and loses their turn. Only works if the user moves first.

STATS (for 'modify_stat' action):
- 'attack': Physical attack power.
- 'defense': Physical damage resistance.
- 'special_attack': Special/magical attack power.
- 'special_defense': Special/magical damage resistance.
- 'speed': Determines turn order. Higher speed moves first.
- 'accuracy': Chance of moves hitting the target.
- 'evasion': Chance of dodging incoming moves.

CONDITION (optional, for probabilistic effects):
- 'chance': A float between 0.0 and 1.0 representing the probability this effect triggers (e.g. 0.3 = 30%% chance).

A move can have multiple effects. For example, an attack that also has a chance to burn would have a 'deal_damage' effect AND an 'apply_status' effect with a condition chance.
Status-only moves (power = 0) should NOT include 'deal_damage'.
Attacking moves (power > 0) should almost always include 'deal_damage' as their first effect.

--- MOVE TO GENERATE EFFECTS FOR ---
Name: %s
ID: %s
Type: %s
Power: %s
Accuracy: %s
Description: %s
""" % [move.get("name", ""), move.get("id", ""), move.get("type", ""), move.get("power", 0), move.get("accuracy", 100), move.get("description", "")]

	llm_client.generate_json(prompt, schema)

func _process_stage_4c(data: Dictionary):
	var mid = data.get("move_id", "")
	var efs = data.get("effects", [])

	if mid != "":
		for i in range(current_world_data.moves.size()):
			if current_world_data.moves[i].get("id", "") == mid:
				current_world_data.moves[i]["effects"] = efs
				break

	# Pop the successfully processed move and advance index
	_pending_effect_moves.pop_front()
	_current_effect_move_index += 1
	_generate_next_move_effect()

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
	print(">>> Stage 5: Zone Map and NPCs Assets\n")
	current_stage = GenerationStage.WORLD_ZONES_ASSETS
	generation_stage_changed.emit(current_stage)
	
	_pending_zones.clear()
	_pending_zones.append_array(current_world_data.zones)
	_total_zones = _pending_zones.size()
	
	_generate_next_zone()

func _generate_next_zone():
	if _current_zone_generator:
		_current_zone_generator.queue_free()
		_current_zone_generator = null
		
	if _pending_zones.is_empty():
		_finish_world_generation()
		return
		
	var region = _pending_zones[0]
	var current = _total_zones - _pending_zones.size() + 1
	generation_progress.emit("Generating Level %d of %d: %s..." % [current, _total_zones, region.name])
	
	_current_zone_generator = load("res://generators/zone_generator.gd").new()
	add_child(_current_zone_generator)
	_current_zone_generator.progress_update.connect(func(msg): generation_progress.emit(msg))
	_current_zone_generator.error_occurred.connect(_on_llm_error)
	_current_zone_generator.generation_complete.connect(_on_zone_generated)
	
	_current_zone_generator.generate_zone(region, current_world_data)

func _on_zone_generated(zone_data: ZoneGenerationData):
	# Pop the successfully completed zone
	_pending_zones.pop_front()

	for b in zone_data.buildings:
		var interior = RegionData.new()
		interior.id = b.interior_zone_id
		interior.name = b.name + " Interior"
		interior.description = "The interior of " + b.name
		interior.zone_type = 2 # Dungeon/POI type for smaller enclosed spaces
		interior.connected_regions.append(zone_data.zone_id) # Link back to parent town
		
		# Add this new interior region to the absolute world map
		current_world_data.zones.append(interior)
		
		# Immediately queue it up to be generated
		_pending_zones.append(interior)
		_total_zones += 1
		
	_generate_next_zone()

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

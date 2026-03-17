class_name ZoneGenerator
extends Node

signal progress_update(msg: String)
signal generation_complete(zone_data: ZoneGenerationData)
signal error_occurred(msg: String)

var llm_client: LLMClient
var image_client: ImageClient

var current_region: RegionData
var current_zone_data: ZoneGenerationData
var generation_world: GameWorldData

var pending_tiles: Array = []
var pending_buildings: Array = []
var pending_npcs: Array[NpcData] = []

var generated_images: Dictionary = {} # String ID -> Image
var current_tile_id: String = ""
var current_building_id: String = ""
var current_npc: NpcData = null

var _base_prompt: String = ""
var _metadata_result: Dictionary = {}
var _awaiting_grid: bool = false
var _awaiting_grid_reconcile: bool = false
var _awaiting_building_interiors: bool = false
var _pending_interior_buildings: Array[BuildingData] = []
var _total_interior_buildings: int = 0
var _current_interior_building: BuildingData = null
var pending_objects: Array[ObjectData] = []
var current_object: ObjectData = null

# Chunked grid generation state
var _grid_chunks: Array = []  # Array of row-string arrays, one per completed chunk
var _grid_chunk_index: int = 0
var _grid_total_chunks: int = 0
var _grid_w: int = 25
var _grid_h: int = 25
var _grid_rows_per_chunk: int = 10
var _grid_context_prompt: String = ""  # Shared context for all grid chunks
var _grid_reconcile_attempts: int = 0
const _MAX_GRID_RECONCILE_ATTEMPTS: int = 3

func _ready():
	_setup_clients()

func _setup_clients():
	llm_client = LLMClient.new()
	add_child(llm_client)
	llm_client.generation_completed.connect(_on_llm_completed)
	llm_client.generation_failed.connect(_on_error)
	
	image_client = ImageClient.new()
	add_child(image_client)
	image_client.image_generated.connect(_on_image_completed)
	image_client.generation_failed.connect(_on_error)

func generate_zone(region: RegionData, world: GameWorldData = null):
	current_region = region
	current_zone_data = ZoneGenerationData.new()
	current_zone_data.zone_id = region.id
	_awaiting_grid = false
	_awaiting_grid_reconcile = false
	_grid_chunks = []
	_grid_chunk_index = 0
	_grid_reconcile_attempts = 0

	progress_update.emit("Generating zone metadata via AI...")

	if world == null:
		world = GameManager.current_world
	generation_world = world

	_base_prompt = _build_zone_prompt(region, world)

	var metadata_schema = _build_metadata_schema()
	llm_client.generate_json(_base_prompt, metadata_schema)

func _build_zone_prompt(region: RegionData, world: GameWorldData) -> String:
	var system_prompt = "You are a level design data generator. You receive a zone spec and emit a single JSON object. You do not explain, plan, or comment. You do not say 'Here is', 'Sure', 'Certainly', or any preamble. You emit only the JSON object and nothing else."
	var full_prompt = system_prompt + "\n\nSPEC:\nZone Name: %s\nZone Type (0=Town,1=Route,2=Dungeon): %d\nDescription: %s\n" % [region.name, region.zone_type, region.description]

	if world:
		full_prompt += "\n--- WORLD CONTEXT ---\n"
		full_prompt += "User Prompt Theme: " + world.theme_prompt + "\n"
		full_prompt += "World Premise: " + world.description + "\n"
		full_prompt += "Plot Summary: " + world.plot_summary + "\n"
		full_prompt += "Track A (Personal Quest): " + world.track_a_personal_quest + "\n"
		full_prompt += "Track B (Disruptor): " + world.track_b_disruptor + "\n"
		full_prompt += "---------------------\n\n"

	full_prompt += "--- ZONE NARRATIVE ---\n"
	full_prompt += "Narrative Purpose: " + region.narrative_purpose + "\n"
	full_prompt += "Apex Objective: " + region.apex_objective + "\n"
	full_prompt += "Validation Token: " + region.validation_token + "\n"
	if not region.narrative_block.is_empty():
		full_prompt += "Narrative Block (what happens in this zone):\n" + region.narrative_block + "\n"
	full_prompt += "Quest Unit: Introduction: %s | Barrier: %s | Diversion: %s | Conflict: %s | Resolution: %s\n" % [region.quest_unit_introduction, region.quest_unit_barrier, region.quest_unit_diversion, region.quest_unit_conflict, region.quest_unit_resolution]
	full_prompt += "Landmarks: " + ", ".join(region.landmarks) + "\n"
	full_prompt += "---------------------\n\n"

	if region.connected_regions.size() > 0:
		# Determine grid dimensions for coordinate guidance
		var max_x: int = 24
		var max_y: int = 24
		match region.zone_type:
			0: max_x = 24; max_y = 24
			1: max_x = 15; max_y = 39
			2: max_x = 34; max_y = 34

		full_prompt += "CONNECTED ZONES — you MUST place one exit/transition for each:\n"
		var edge_index := 0
		var edges = ["left", "right", "top", "bottom"]
		for cid in region.connected_regions:
			var cname = cid
			if world:
				for z in world.zones:
					if z.id == cid:
						cname = "%s (%s)" % [z.name, cid]
						break
			var edge = edges[edge_index % edges.size()]
			var suggested_pos := ""
			match edge:
				"left": suggested_pos = "x=0, y=%d" % (max_y / 2)
				"right": suggested_pos = "x=%d, y=%d" % [max_x, max_y / 2]
				"top": suggested_pos = "x=%d, y=0" % (max_x / 2)
				"bottom": suggested_pos = "x=%d, y=%d" % [max_x / 2, max_y]
			full_prompt += "  - %s → place exit on the %s edge (suggested: %s). The tile at this position MUST be walkable '0' with a clear path inward.\n" % [cname, edge, suggested_pos]
			edge_index += 1
		full_prompt += "\n"

	full_prompt += "Make sure the walkable ground tile is '0'.\n"
	full_prompt += "GLOBAL RULE - Organic Tile Clustering: You MUST group similar tiles together. Water should form continuous ponds, trees should form thick groves, and tall grass should generate in large contiguous patches. Strictly avoid 'checkerboard' or noisy, randomized individual tile placements.\n"
	full_prompt += "GLOBAL RULE - Reachability: Every single walkable area, building entrance, NPC, and transition MUST be fully accessible to the player. Do NOT create solid walls (trees, rocks, etc.) that completely block off sections of the map, trap the player, or prevent them from reaching exits and points of interest. Furthermore, buildings MUST NEVER be placed on top of or clipping into solid tiles (like trees, mountains, or fences); their footprints and entrances must be completely sitting on walkable paths or clear ground.\n\n"

	if region.zone_type == 0:
		full_prompt += "TOWN DESIGN (Zone Type 0):\n"
		full_prompt += "- Grid Size: EXACTLY 25 columns x 25 rows. All coordinates must be within 0-24.\n"
		full_prompt += "- Boundaries: The entire outer perimeter must be walled off with a thick border of solid tiles (trees, mountains, or fences). Vary the border — mix tree types, add rock accents.\n"
		full_prompt += "- Paths First: Generate a clear, connected network of path tiles (brick/gravel) that lead from the zone transitions to the center of town. Paths should CURVE and BRANCH — never just straight lines.\n"
		full_prompt += "- Town Character: Add environmental details that make the town feel alive — flower beds along paths, small ponds or fountains, decorative fences, park areas with benches (use varied tiles). No two areas should look the same.\n"
		full_prompt += "- Building Placement: Cluster 3 to 5 'buildings' logically along these paths. You MUST include a PokeCenter and a PokeMart. Key buildings like the PokeCenter and PokeMart should be highly accessible near the center or entrance. Ensure building footprints fit logically. In their image_prompts, PokeCenters MUST have a distinct red roof and white walls. PokeMarts MUST have a distinct blue roof and white walls.\n"
		full_prompt += "- Safe Zones: Strictly forbid is_encounter_tile = true (tall grass/deep water) inside the main town area.\n"
	elif region.zone_type == 1:
		full_prompt += "ROUTE DESIGN (Zone Type 1):\n"
		full_prompt += "- Grid Size: EXACTLY 16 columns x 40 rows. All coordinates must be within x:0-15, y:0-39.\n"
		full_prompt += "- Guided Linearity: Create a winding main path connecting the entrance transition to the exit transition. The path should snake back and forth with S-curves, NOT run straight.\n"
		full_prompt += "- Terrain Variety: Break the route into distinct sections — a forested area with dense trees, an open meadow, a rocky section, a waterside stretch. Each section should feel different.\n"
		full_prompt += "- Choke Points: Use natural obstacles (clusters of trees, rock formations, or water) to create choke points where the player must navigate around them.\n"
		full_prompt += "- The Tall Grass Tax: Place large, organic-looking patches of is_encounter_tile = true (tall grass) that intentionally block the most direct path. Make them feel like natural meadows, not rectangles.\n"
		full_prompt += "- Side Areas: Include 1-2 small optional clearings off the main path — perfect spots for items, NPCs, or hidden areas. Reward exploration.\n"
	elif region.zone_type == 2:
		full_prompt += "DUNGEON DESIGN (Zone Type 2):\n"
		full_prompt += "- Grid Size: EXACTLY 35 columns x 35 rows. All coordinates must be within 0-34.\n"
		full_prompt += "- Structure: Create a maze-like layout using claustrophobic corridors and open chambers connected by narrow passages. Vary corridor widths — some tight (2 tiles), some wider (4-5 tiles).\n"
		full_prompt += "- Room Variety: Include at least 2-3 distinct rooms/chambers of different sizes. Each room should have a different shape and feel — don't just make squares.\n"
		full_prompt += "- Exploration: Build a main critical path that leads to the transitions, but include 2 to 3 deliberate dead-end branches designed for NPC placements or future loot.\n"
		full_prompt += "- Environmental Storytelling: Use different floor tiles in different areas — water puddles in some corridors, rougher terrain in deeper sections, unique tiles near points of interest.\n"
		full_prompt += "- Hostile Ground: The majority of the walkable floor should be flagged as is_encounter_tile = true.\n"

	full_prompt += "\nNPC GENERATION RULES:\n"
	full_prompt += "- Populate the zone's 'npcs' array with characters standing OUTSIDE in the zone. Building interiors are generated separately.\n"
	full_prompt += "- CACHING RULE: If an NPC is a recurring character (like Nurse Joy) or a Major Character explicitly listed in the World Context, you MUST use their EXACT identical 'name'. We use this to cache their sprite between zones. Do not invent new names for them.\n"
	full_prompt += "- Ensure each NPC's 'dialog' reflects the current narrative state, hints at the Apex Objective, or provides lore.\n"
	full_prompt += "- PLACEMENT: NPCs MUST be placed on walkable ground tiles (tile '0'). They must NOT be placed on solid tiles (trees, walls, rocks), inside building footprints, or on top of buildings. Leave at least 1 tile of clearance from building edges.\n"
	full_prompt += "- NPCs must NOT block critical paths. Do not place NPCs in narrow 1-tile-wide corridors or directly in doorways/exits.\n"

	full_prompt += "\nOBJECT GENERATION RULES:\n"
	full_prompt += "- Populate the zone's 'objects' array with interactable inanimate things in the zone.\n"
	full_prompt += "- Examples: signs with directions, notice boards, boulders blocking paths, treasure chests, terminals, switches, or lore items.\n"
	full_prompt += "- Each object has an 'interaction_prompt' which is the text shown when the player interacts with it.\n"
	full_prompt += "- PLACEMENT: Objects MUST be placed on walkable tiles (tile '0'). They must NOT be inside building footprints or on solid tiles.\n"
	full_prompt += "- Objects must NOT block the only path between two areas. Place them beside paths, not in the middle of narrow corridors.\n"

	full_prompt += "\nOUTPUT RULES (read carefully):\n"
	full_prompt += "- Output the JSON object immediately. Do not think step-by-step. Do not explain your choices.\n"
	full_prompt += "- Do not include any text before or after the JSON.\n"
	full_prompt += "- Do not use markdown code fences (no ```json).\n"
	full_prompt += "- Your response must start with the character { and end with the character }.\n"
	full_prompt += "\nBegin your response now with: {\"tile_types\": ["

	return full_prompt

func _build_metadata_schema() -> Dictionary:
	return {
		"type": "OBJECT",
		"properties": {
			"tile_types": {
				"type": "ARRAY",
				"description": "List of all unique tile types that will be used in the grid. Define these first so you can reference them by ID when building the grid later.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING", "description": "The integer ID string found in the grid (e.g. '0', '1', '2'). 0 MUST be the walkable ground."},
						"name": {"type": "STRING", "description": "e.g., grass_path, brick_wall, tree"},
						"is_solid": {"type": "BOOLEAN", "description": "True if the player cannot walk on this"},
						"is_encounter_tile": {"type": "BOOLEAN", "description": "True if stepping on this tile can trigger a wild Pokemon battle (e.g., tall grass, deep sand, water, or dark cave floors). Walkable paths in towns must be false."},
						"image_prompt": {"type": "STRING", "description": "Visual prompt for 2D top-down RPG pixel art tile. e.g. 'top-down 2D pixel art RPG tile of green grass'"}
					},
					"required": ["id", "name", "is_solid", "is_encounter_tile", "image_prompt"]
				}
			},
			"npcs": {
				"type": "ARRAY",
				"description": "List of NPCs standing outside in this zone.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING"},
						"name": {"type": "STRING"},
						"description": {"type": "STRING", "description": "Visual and narrative description of this NPC."},
						"dialog": {"type": "STRING", "description": "What they say when spoken to."},
						"goals": {"type": "STRING", "description": "What this NPC hopes to achieve or what their motivation is."},
						"relationships": {"type": "STRING", "description": "Their relationship to other characters, factions, or the world."},
						"story_relevance": {"type": "STRING", "description": "How they connect to the main plot or the current zone's narrative."},
						"x": {"type": "INTEGER", "description": "Grid X coordinate"},
						"y": {"type": "INTEGER", "description": "Grid Y coordinate"},
						"movement_type": {"type": "STRING", "description": "Allowed: 'static', 'wander', 'spin'"},
						"wander_radius": {"type": "INTEGER", "description": "How far they wander from start point if movement_type is wander"},
						"sprite_prompt": {"type": "STRING", "description": "Visual prompt for 2D top-down RPG pixel art trainer sprite. Ensure clear distinction between foreground character and background, character must have black outline."}
					},
					"required": ["id", "name", "description", "dialog", "goals", "relationships", "story_relevance", "x", "y", "movement_type", "wander_radius", "sprite_prompt"]
				}
			},
			"buildings": {
				"type": "ARRAY",
				"description": "List of distinct buildings placed on top of the grid. Towns MUST include a PokeCenter and PokeMart at minimum. Routes and Dungeons may have 0-1 buildings.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING", "description": "Unique id e.g. 'b_poke_center_1'"},
						"name": {"type": "STRING", "description": "Display name of building"},
						"width_tiles": {"type": "INTEGER", "description": "How wide is the building in tiles (e.g. 3)"},
						"height_tiles": {"type": "INTEGER", "description": "How tall is the building in tiles (e.g. 3)"},
						"grid_x": {"type": "INTEGER", "description": "Top-left X coordinate of the building's footprint on the grid"},
						"grid_y": {"type": "INTEGER", "description": "Top-left Y coordinate of the building's footprint on the grid"},
						"entrance_dir": {"type": "STRING", "description": "Which side is the door on? MUST be 'bottom' (south-facing) for all buildings."},
						"image_prompt": {"type": "STRING", "description": "Visual 2D top-down RPG pixel art prompt for the building facade. The building MUST be drawn from a front-facing perspective where the entrance is clearly visible on the south/bottom wall."}
					},
					"required": ["id", "name", "width_tiles", "height_tiles", "grid_x", "grid_y", "entrance_dir", "image_prompt"]
				}
			},
			"objects": {
				"type": "ARRAY",
				"description": "List of interactable objects placed in the zone. These are inanimate things the player can interact with (signs, terminals, boulders blocking a path, treasure chests, etc.).",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING", "description": "Unique id e.g. 'obj_sign_1'"},
						"name": {"type": "STRING", "description": "Display name of the object"},
						"description": {"type": "STRING", "description": "Visual and narrative description of this object."},
						"interaction_prompt": {"type": "STRING", "description": "Text shown when the player interacts with this object."},
						"x": {"type": "INTEGER", "description": "Grid X coordinate"},
						"y": {"type": "INTEGER", "description": "Grid Y coordinate"},
						"image_prompt": {"type": "STRING", "description": "Visual prompt for 2D top-down RPG pixel art object sprite. Object must have black outline."}
					},
					"required": ["id", "name", "description", "interaction_prompt", "x", "y", "image_prompt"]
				}
			},
			"transitions": {
				"type": "ARRAY",
				"description": "Locations on the grid (x, y) that transition to connected regions. You MUST provide at least one transition for every connected region.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"x": {"type": "INTEGER", "description": "Grid X coordinate"},
						"y": {"type": "INTEGER", "description": "Grid Y coordinate"},
						"target_zone_id": {"type": "STRING", "description": "The ID of the region this transitions to"}
					},
					"required": ["x", "y", "target_zone_id"]
				}
			}
		},
		"required": ["tile_types", "npcs", "buildings", "objects", "transitions"]
	}

func _build_grid_schema() -> Dictionary:
	return {
		"type": "OBJECT",
		"properties": {
			"grid": {
				"type": "ARRAY",
				"description": "Array of strings, one string per row. Each character is a single-digit tile ID (0-9). Example row: '000111020'. All rows MUST be the same length.",
				"items": {"type": "STRING"}
			}
		},
		"required": ["grid"]
	}

func _on_llm_completed(data: Dictionary):
	if _awaiting_building_interiors:
		_on_building_interior_completed(data)
	elif _awaiting_grid_reconcile:
		_on_grid_completed(data)
	elif _awaiting_grid:
		_on_grid_chunk_completed(data)
	else:
		_on_metadata_completed(data)

func _on_metadata_completed(data: Dictionary):
	progress_update.emit("Parsing zone metadata...")
	_metadata_result = data

	current_zone_data.tile_dictionary = {}
	var tile_types = data.get("tile_types", [])
	for t in tile_types:
		var t_id = t.get("id", "")
		if t_id != "":
			current_zone_data.tile_dictionary[t_id] = t

	var parsed_npcs = _parse_npcs(data.get("npcs", []))
	for n in parsed_npcs:
		current_zone_data.npcs.append(n)

	current_zone_data.transitions = data.get("transitions", [])

	# Parse objects
	var parsed_objects = _parse_objects(data.get("objects", []))
	for o in parsed_objects:
		current_zone_data.objects.append(o)

	var b_list: Array[BuildingData] = []
	for bd in data.get("buildings", []):
		var b = BuildingData.new()
		b.id = bd.get("id", "")
		b.name = bd.get("name", "")
		b.width_tiles = bd.get("width_tiles", 3)
		b.height_tiles = bd.get("height_tiles", 3)
		b.grid_x = bd.get("grid_x", 0)
		b.grid_y = bd.get("grid_y", 0)
		b.entrance_dir = bd.get("entrance_dir", "bottom")
		b.image_prompt = bd.get("image_prompt", "")
		b.interior_zone_id = "interior_" + current_zone_data.zone_id + "_" + b.id
		b_list.append(b)
	current_zone_data.buildings = b_list

	# Now request the grid in chunks, providing the metadata as context
	progress_update.emit("Generating tilemap grid via AI (chunked)...")
	_awaiting_grid = true

	# Determine grid dimensions from zone type
	match current_region.zone_type:
		0: _grid_w = 25; _grid_h = 25
		1: _grid_w = 16; _grid_h = 40
		2: _grid_w = 35; _grid_h = 35

	# Build the shared context prompt that all chunks will use
	_grid_context_prompt = ""
	_grid_context_prompt += "TILE LEGEND:\n"
	var solid_ids: Array = []
	var walkable_ids: Array = []
	var encounter_ids: Array = []
	for t in tile_types:
		var props = []
		if t.get("is_solid", false):
			props.append("SOLID/wall")
			solid_ids.append(t.get("id", ""))
		elif t.get("is_encounter_tile", false):
			props.append("walkable, ENCOUNTER")
			encounter_ids.append(t.get("id", ""))
		else:
			props.append("walkable")
			walkable_ids.append(t.get("id", ""))
		_grid_context_prompt += "  %s = %s [%s]\n" % [t.get("id", "?"), t.get("name", "?"), ", ".join(props)]

	_grid_context_prompt += "\nFIXED POSITIONS (column x, row y — these tiles MUST be walkable '0'):\n"
	for bd in data.get("buildings", []):
		_grid_context_prompt += "  Building '%s': top-left col %d row %d, size %dx%d — clear walkable ground at entrance (row %d)\n" % [bd.get("name", "?"), bd.get("grid_x", 0), bd.get("grid_y", 0), bd.get("width_tiles", 3), bd.get("height_tiles", 3), bd.get("grid_y", 0) + bd.get("height_tiles", 3)]
	for n in data.get("npcs", []):
		_grid_context_prompt += "  NPC '%s': col %d row %d\n" % [n.get("name", "?"), n.get("x", 0), n.get("y", 0)]
	for o in data.get("objects", []):
		_grid_context_prompt += "  Object '%s': col %d row %d\n" % [o.get("name", "?"), o.get("x", 0), o.get("y", 0)]

	_grid_context_prompt += "\nZONE EXITS (the player walks off the edge here — these MUST be walkable '0' with a path leading inward):\n"
	for tr in data.get("transitions", []):
		var target_name = str(tr.get("target_zone_id", "?"))
		if generation_world:
			for z in generation_world.zones:
				if z.id == target_name:
					target_name = "%s (%s)" % [z.name, z.id]
					break
		var tx: int = tr.get("x", 0)
		var ty: int = tr.get("y", 0)
		var edge_desc = ""
		if tx == 0:
			edge_desc = "LEFT edge"
		elif tx >= _grid_w - 1:
			edge_desc = "RIGHT edge"
		elif ty == 0:
			edge_desc = "TOP edge"
		elif ty >= _grid_h - 1:
			edge_desc = "BOTTOM edge"
		else:
			edge_desc = "at edge"
		_grid_context_prompt += "  Exit to %s: col %d row %d (%s) — leave a gap in the border here!\n" % [target_name, tx, ty, edge_desc]

	_grid_context_prompt += "\nZone: %s (%s)\nDescription: %s\n" % [current_region.name, ["Town", "Route", "Dungeon"][current_region.zone_type], current_region.description]

	_grid_context_prompt += "\nDESIGN RULES:\n"
	_grid_context_prompt += "- You MUST use EVERY tile type from the legend above. Do not just fill the map with one or two tile IDs.\n"
	_grid_context_prompt += "- Create visual variety: mix terrain features like water ponds, flower patches, rock clusters, tree groves, paths, and open clearings.\n"
	_grid_context_prompt += "- Avoid large monotonous fills. No more than 5-6 consecutive rows should be dominated by the same tile.\n"
	_grid_context_prompt += "- Create points of interest: small clearings surrounded by trees, winding paths through varied terrain, decorative tile borders along walkways.\n"
	if solid_ids.size() > 0:
		_grid_context_prompt += "- Border the outer edge with solid tiles (%s), but vary which solid tile you use (e.g., mix trees and rocks along borders).\n" % ", ".join(solid_ids)
	if encounter_ids.size() > 0:
		_grid_context_prompt += "- Place encounter tiles (%s) in large organic patches that block shortcuts, forcing players through them.\n" % ", ".join(encounter_ids)
	_grid_context_prompt += "- Connect all fixed positions with clear walkable paths. Group similar tiles in natural-looking clusters (not checkerboard).\n"
	_grid_context_prompt += "- PATH TRAVERSABILITY: All walkable paths must be at least 2 tiles wide where NPCs or objects are nearby, so the player can always walk around them. Never create 1-tile-wide chokepoints that an NPC or object would block.\n"
	_grid_context_prompt += "- NPC/OBJECT POSITIONS: Every NPC and object coordinate listed in FIXED POSITIONS must be on a walkable tile '0'. They must NOT overlap with building footprints. The tiles around NPC/object positions must have enough open walkable space that the player can walk past them.\n"
	_grid_context_prompt += "- Think like a level designer: create a map that is FUN to explore, with nooks, bends, and visual landmarks.\n"
	_grid_context_prompt += "FULL GRID DIMENSIONS: %d columns x %d rows total.\n" % [_grid_w, _grid_h]

	# Set up chunked generation
	_grid_rows_per_chunk = 10
	_grid_total_chunks = int(ceil(float(_grid_h) / _grid_rows_per_chunk))
	_grid_chunks = []
	_grid_chunk_index = 0
	_awaiting_grid_reconcile = false

	_generate_next_grid_chunk()

func _generate_next_grid_chunk():
	if _grid_chunk_index >= _grid_total_chunks:
		# All chunks done — run reconciliation pass
		_start_grid_reconciliation()
		return

	var start_row = _grid_chunk_index * _grid_rows_per_chunk
	var end_row = mini(start_row + _grid_rows_per_chunk, _grid_h)
	var num_rows = end_row - start_row

	progress_update.emit("Generating grid chunk %d/%d (rows %d-%d)..." % [_grid_chunk_index + 1, _grid_total_chunks, start_row, end_row - 1])

	var chunk_prompt = "You are a tilemap generator function. You take a spec and emit a JSON object containing grid rows. You do not explain, plan, or comment. You emit only the JSON object and nothing else.\n\n"
	chunk_prompt += _grid_context_prompt + "\n"

	# Tell the LLM which rows this chunk covers
	chunk_prompt += "\n--- CHUNK TASK ---\n"
	chunk_prompt += "You are generating ROWS %d through %d (inclusive) of the full %d-row grid.\n" % [start_row, end_row - 1, _grid_h]
	chunk_prompt += "Each row is a string of exactly %d single-digit tile IDs.\n" % _grid_w
	chunk_prompt += "You must output exactly %d rows in the \"grid\" array.\n" % num_rows
	chunk_prompt += "VARIETY: Use a MIX of tile types in this chunk. Do NOT fill rows with a single tile ID. Create terrain features, path bends, and visual landmarks. Every few rows should introduce something different.\n\n"

	# ALWAYS show all zone connections so every chunk knows the full map layout
	chunk_prompt += "--- ZONE CONNECTIONS (all exits for the full map) ---\n"
	chunk_prompt += "This zone connects to other zones via transitions. The ENTIRE map must have clear walkable paths leading to/from each exit. Even if an exit is not in this chunk's row range, paths toward it must be present.\n"
	for tr in _metadata_result.get("transitions", []):
		var target_name = str(tr.get("target_zone_id", "?"))
		if generation_world:
			for z in generation_world.zones:
				if z.id == target_name:
					target_name = "%s (%s)" % [z.name, z.id]
					break
		var tx: int = tr.get("x", 0)
		var ty_val: int = tr.get("y", 0)
		var edge_desc = ""
		if tx == 0:
			edge_desc = "LEFT edge"
		elif tx >= _grid_w - 1:
			edge_desc = "RIGHT edge"
		elif ty_val == 0:
			edge_desc = "TOP edge"
		elif ty_val >= _grid_h - 1:
			edge_desc = "BOTTOM edge"
		else:
			edge_desc = "at edge"
		var in_chunk = ty_val >= start_row and ty_val < end_row
		if in_chunk:
			chunk_prompt += "  ★ EXIT TO %s: col %d, row %d (%s) — THIS EXIT IS IN THIS CHUNK! The tile at this position MUST be walkable '0' with a gap in the border and a clear path leading inward.\n" % [target_name, tx, ty_val, edge_desc]
		else:
			var direction = "above" if ty_val < start_row else "below"
			chunk_prompt += "  → EXIT TO %s: col %d, row %d (%s) — this exit is %s this chunk. Ensure paths in this chunk lead TOWARD column %d so they connect to this exit.\n" % [target_name, tx, ty_val, edge_desc, direction, tx]
	chunk_prompt += "\n"

	# Tell it about edges
	if start_row == 0:
		chunk_prompt += "This is the TOP of the map. Row 0 should be the top border (with gaps at any top-edge exits).\n"
	if end_row >= _grid_h:
		chunk_prompt += "This is the BOTTOM of the map. The last row should be the bottom border (with gaps at any bottom-edge exits).\n"

	# Include relevant fixed positions for this chunk range
	chunk_prompt += "\nFIXED POSITIONS IN THIS ROW RANGE (rows %d-%d):\n" % [start_row, end_row - 1]
	var has_positions = false
	for bd in _metadata_result.get("buildings", []):
		var by = bd.get("grid_y", 0)
		var bh = bd.get("height_tiles", 3)
		if by + bh > start_row and by < end_row:
			chunk_prompt += "  Building '%s': top-left col %d row %d, size %dx%d\n" % [bd.get("name", "?"), bd.get("grid_x", 0), by, bd.get("width_tiles", 3), bh]
			has_positions = true
	for n in _metadata_result.get("npcs", []):
		var ny = n.get("y", 0)
		if ny >= start_row and ny < end_row:
			chunk_prompt += "  NPC '%s': col %d row %d\n" % [n.get("name", "?"), n.get("x", 0), ny]
			has_positions = true
	for o in _metadata_result.get("objects", []):
		var oy = o.get("y", 0)
		if oy >= start_row and oy < end_row:
			chunk_prompt += "  Object '%s': col %d row %d\n" % [o.get("name", "?"), o.get("x", 0), oy]
			has_positions = true
	if not has_positions:
		chunk_prompt += "  (No buildings/NPCs/objects in this row range, but remember to build paths toward the exits listed above)\n"

	# Include ALL previous chunks so the LLM can see the full map so far
	if _grid_chunks.size() > 0:
		chunk_prompt += "\n--- ALL PREVIOUSLY GENERATED ROWS (the map so far) ---\n"
		var prev_row_num = 0
		for chunk_idx in range(_grid_chunks.size()):
			for row in _grid_chunks[chunk_idx]:
				chunk_prompt += "  Row %d: %s\n" % [prev_row_num, row]
				prev_row_num += 1
		chunk_prompt += "\nYour first row (row %d) MUST connect naturally with the rows above. Continue paths, extend terrain clusters, and maintain visual flow.\n" % start_row
		chunk_prompt += "IMPORTANT: Look at what tile types have been used so far. If any tile types from the legend are MISSING from the map, prioritize using them in this chunk to ensure variety.\n"

	chunk_prompt += "\nBegin your response now with: {\"grid\": [\""

	var grid_schema = _build_grid_schema()
	llm_client.generate_json(chunk_prompt, grid_schema)

func _on_grid_chunk_completed(data: Dictionary):
	var chunk_rows = data.get("grid", [])
	# Normalize to string array
	var string_rows: Array = []
	for row in chunk_rows:
		if typeof(row) == TYPE_STRING:
			string_rows.append(row)
		elif typeof(row) == TYPE_ARRAY:
			# Convert int array to string
			var s = ""
			for c in row:
				s += str(c)
			string_rows.append(s)

	_grid_chunks.append(string_rows)
	_grid_chunk_index += 1
	print("[ZoneGenerator] Grid chunk %d/%d done (%d rows)" % [_grid_chunk_index, _grid_total_chunks, string_rows.size()])
	_generate_next_grid_chunk()

func _start_grid_reconciliation():
	progress_update.emit("Reconciling grid chunks...")
	_awaiting_grid_reconcile = true

	# Assemble the full grid from chunks
	var full_rows: Array = []
	for chunk in _grid_chunks:
		full_rows.append_array(chunk)

	var reconcile_prompt = "You are a tilemap editor. You have been given a tile grid that was generated in separate chunks. Your job is to review the FULL assembled grid and fix any seams, discontinuities, or issues where the chunks meet.\n\n"
	reconcile_prompt += _grid_context_prompt + "\n"
	reconcile_prompt += "\n--- ASSEMBLED GRID (%d rows x %d columns) ---\n" % [full_rows.size(), _grid_w]
	for i in range(full_rows.size()):
		reconcile_prompt += "Row %d: %s\n" % [i, full_rows[i]]

	# Add zone connections prominently to reconciliation
	reconcile_prompt += "\n--- ZONE CONNECTIONS (critical exits) ---\n"
	reconcile_prompt += "This zone connects to other zones. Each exit MUST have walkable tile '0' at its position AND a clear connected path from the exit to the center of the map.\n"
	for tr in _metadata_result.get("transitions", []):
		var target_name = str(tr.get("target_zone_id", "?"))
		if generation_world:
			for z in generation_world.zones:
				if z.id == target_name:
					target_name = "%s (%s)" % [z.name, z.id]
					break
		var tx: int = tr.get("x", 0)
		var ty_val: int = tr.get("y", 0)
		var edge_desc = ""
		if tx == 0:
			edge_desc = "LEFT edge"
		elif tx >= _grid_w - 1:
			edge_desc = "RIGHT edge"
		elif ty_val == 0:
			edge_desc = "TOP edge"
		elif ty_val >= _grid_h - 1:
			edge_desc = "BOTTOM edge"
		else:
			edge_desc = "at edge"
		reconcile_prompt += "  EXIT TO %s: col %d, row %d (%s) — must be walkable '0' with gap in border and path inward\n" % [target_name, tx, ty_val, edge_desc]

	reconcile_prompt += "\n--- RECONCILIATION TASK ---\n"
	reconcile_prompt += "Review the grid above and output a corrected version. Fix:\n"
	reconcile_prompt += "1. ZONE CONNECTIONS: Verify EVERY exit listed above has walkable '0' at its exact position, a gap in the border wall, and a clear walkable path connecting it to the main walkable area. This is the HIGHEST priority.\n"
	reconcile_prompt += "2. SEAMS: Paths that dead-end or clusters awkwardly cut off at chunk boundaries. Smooth them out.\n"
	reconcile_prompt += "3. REACHABILITY: Every walkable area, building entrance, NPC, object, and exit must be reachable from every other one via walkable tiles. No trapped or isolated areas. Trace a mental path from each exit to every other exit — if blocked, fix it.\n"
	reconcile_prompt += "4. PATH WIDTH: Paths near NPCs or objects must be at least 2 tiles wide so the player can walk around them. No 1-tile-wide chokepoints where an NPC/object would completely block passage.\n"
	reconcile_prompt += "5. ROW WIDTH: Every row must be exactly %d characters.\n" % _grid_w
	reconcile_prompt += "6. FIXED POSITIONS: All NPCs, objects, and transitions must sit on walkable tile '0'. NPCs and objects must NOT be inside building footprints. Building entrances must have clear walkable ground in front of them.\n"
	reconcile_prompt += "7. VARIETY: If the map looks bland or repetitive (large areas of just one tile type), add more terrain features. Every tile type in the legend should appear somewhere on the map. Break up large monotone fills with terrain variation — add small ponds, flower patches, rock outcroppings, tree clusters, or path decorations.\n"
	reconcile_prompt += "8. INTEREST: Add a few small environmental details — a clearing, a bend in the path, decorative tiles along walkways. The map should look hand-crafted, not auto-filled.\n"
	reconcile_prompt += "The output must have exactly %d rows, each exactly %d characters.\n" % [_grid_h, _grid_w]
	reconcile_prompt += "Output the improved grid even if only small changes are needed.\n\n"
	reconcile_prompt += "Begin your response now with: {\"grid\": [\""

	var grid_schema = _build_grid_schema()
	llm_client.generate_json(reconcile_prompt, grid_schema)

func _on_grid_completed(data: Dictionary):
	progress_update.emit("Parsing final tilemap grid...")

	# Parse string rows into integer arrays: "00112" -> [0, 0, 1, 1, 2]
	var raw_grid = data.get("grid", [])
	var parsed_grid: Array = []
	for row in raw_grid:
		if typeof(row) == TYPE_STRING:
			var int_row: Array = []
			for i in range(row.length()):
				var ch = row.substr(i, 1)
				int_row.append(int(ch))
			parsed_grid.append(int_row)
		elif typeof(row) == TYPE_ARRAY:
			# Fallback: LLM returned integer arrays anyway
			parsed_grid.append(row)

	# Validate grid dimensions — if wrong, re-request reconciliation
	var grid_valid = true
	var invalid_reason = ""

	if parsed_grid.size() != _grid_h:
		grid_valid = false
		invalid_reason = "Expected %d rows, got %d" % [_grid_h, parsed_grid.size()]
	else:
		for ri in range(parsed_grid.size()):
			if parsed_grid[ri].size() != _grid_w:
				grid_valid = false
				invalid_reason = "Row %d has %d columns, expected %d" % [ri, parsed_grid[ri].size(), _grid_w]
				break

	if not grid_valid:
		_grid_reconcile_attempts += 1
		print("[ZoneGenerator] Grid dimensions invalid: %s (attempt %d/%d)" % [invalid_reason, _grid_reconcile_attempts, _MAX_GRID_RECONCILE_ATTEMPTS])
		if _grid_reconcile_attempts < _MAX_GRID_RECONCILE_ATTEMPTS:
			progress_update.emit("Grid dimensions wrong (%s), re-requesting..." % invalid_reason)
			# Feed the broken grid back through reconciliation so the LLM can fix it
			_grid_chunks.clear()
			var string_rows: Array = []
			for row in raw_grid:
				if typeof(row) == TYPE_STRING:
					string_rows.append(row)
				elif typeof(row) == TYPE_ARRAY:
					var s = ""
					for c in row:
						s += str(c)
					string_rows.append(s)
			_grid_chunks.append(string_rows)
			_start_grid_reconciliation()
			return
		else:
			# Max retries hit — force-fix dimensions so the game can continue
			print("[ZoneGenerator] Max grid retries reached, force-fixing dimensions.")
			# Fix row count
			while parsed_grid.size() < _grid_h:
				var fill_row: Array = []
				fill_row.resize(_grid_w)
				fill_row.fill(0)
				parsed_grid.append(fill_row)
			if parsed_grid.size() > _grid_h:
				parsed_grid.resize(_grid_h)
			# Fix column count per row
			for ri in range(parsed_grid.size()):
				if parsed_grid[ri].size() < _grid_w:
					while parsed_grid[ri].size() < _grid_w:
						parsed_grid[ri].append(0)
				elif parsed_grid[ri].size() > _grid_w:
					parsed_grid[ri] = parsed_grid[ri].slice(0, _grid_w)

	_awaiting_grid = false
	_awaiting_grid_reconcile = false
	_grid_reconcile_attempts = 0

	current_zone_data.grid = parsed_grid

	# Validate and fix NPC/object/transition positions against the actual grid
	_validate_and_fix_positions()

	# Generate interior NPCs and objects for each building
	_pending_interior_buildings.clear()
	_pending_interior_buildings.append_array(current_zone_data.buildings)
	_total_interior_buildings = _pending_interior_buildings.size()
	_current_interior_building = null

	_generate_next_building_interior()

# --- Post-grid validation and fix-up ---
func _validate_and_fix_positions():
	progress_update.emit("Validating NPC/object/transition positions...")
	var grid = current_zone_data.grid
	if grid.is_empty():
		print("[ZoneGenerator] WARNING: Grid is empty, skipping validation.")
		return

	var grid_h = grid.size()
	var grid_w = grid[0].size() if grid_h > 0 else 0

	# Build a set of solid tile IDs
	var solid_ids: Array = []
	for t_id in current_zone_data.tile_dictionary.keys():
		var t = current_zone_data.tile_dictionary[t_id]
		if t.get("is_solid", false):
			solid_ids.append(int(t_id))

	# Build a set of tiles occupied by building footprints
	var building_tiles: Dictionary = {} # "x,y" -> true
	for b in current_zone_data.buildings:
		for bx in range(b.grid_x, b.grid_x + b.width_tiles):
			for by in range(b.grid_y, b.grid_y + b.height_tiles):
				building_tiles["%d,%d" % [bx, by]] = true
		# Also block the row just above and to the sides for clearance
		# (but not the entrance row below)

	# Helper: check if a tile is walkable and not inside a building
	var _is_valid_placement = func(x: int, y: int) -> bool:
		if x < 0 or y < 0 or y >= grid_h or x >= grid_w:
			return false
		if x >= grid[y].size():
			return false
		var tile_id = grid[y][x]
		if tile_id in solid_ids:
			return false
		if building_tiles.has("%d,%d" % [x, y]):
			return false
		return true

	# Helper: find the nearest valid walkable tile using BFS
	var _find_nearest_walkable = func(start_x: int, start_y: int) -> Vector2i:
		var visited: Dictionary = {}
		var queue: Array = [Vector2i(start_x, start_y)]
		visited["%d,%d" % [start_x, start_y]] = true
		while queue.size() > 0:
			var pos = queue.pop_front()
			if _is_valid_placement.call(pos.x, pos.y):
				return pos
			for dir in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1),
						Vector2i(1,1), Vector2i(-1,1), Vector2i(1,-1), Vector2i(-1,-1)]:
				var nx = pos.x + dir.x
				var ny = pos.y + dir.y
				var key = "%d,%d" % [nx, ny]
				if not visited.has(key) and nx >= 0 and ny >= 0 and nx < grid_w and ny < grid_h:
					visited[key] = true
					queue.append(Vector2i(nx, ny))
		return Vector2i(start_x, start_y) # Fallback — couldn't find any

	# 1. Fix transition tiles — these MUST be walkable, force-fix the grid
	for tr in current_zone_data.transitions:
		var tx: int = tr.get("x", 0)
		var ty: int = tr.get("y", 0)
		if tx >= 0 and ty >= 0 and ty < grid_h and tx < grid_w:
			var tile_id = grid[ty][tx]
			if tile_id in solid_ids:
				print("[ZoneGenerator] FIX: Transition at (%d,%d) was on solid tile %d — forcing to walkable '0'" % [tx, ty, tile_id])
				grid[ty][tx] = 0
			# Also clear a small path inward (2 tiles) so the player can actually walk in
			for i in range(1, 3):
				var nx = tx
				var ny = ty
				if tx == 0: nx = tx + i
				elif tx >= grid_w - 1: nx = tx - i
				elif ty == 0: ny = ty + i
				elif ty >= grid_h - 1: ny = ty - i
				if nx >= 0 and ny >= 0 and ny < grid_h and nx < grid_w:
					if grid[ny][nx] in solid_ids:
						print("[ZoneGenerator] FIX: Clearing path tile at (%d,%d) near transition" % [nx, ny])
						grid[ny][nx] = 0

	# 2. Validate and relocate NPCs
	for npc in current_zone_data.npcs:
		if not _is_valid_placement.call(npc.x, npc.y):
			var old_pos = Vector2i(npc.x, npc.y)
			var new_pos = _find_nearest_walkable.call(npc.x, npc.y)
			npc.x = new_pos.x
			npc.y = new_pos.y
			print("[ZoneGenerator] FIX: NPC '%s' relocated from (%d,%d) to (%d,%d) — was on invalid tile" % [npc.name, old_pos.x, old_pos.y, new_pos.x, new_pos.y])

	# 3. Validate and relocate objects
	for obj in current_zone_data.objects:
		if not _is_valid_placement.call(obj.x, obj.y):
			var old_pos = Vector2i(obj.x, obj.y)
			var new_pos = _find_nearest_walkable.call(obj.x, obj.y)
			obj.x = new_pos.x
			obj.y = new_pos.y
			print("[ZoneGenerator] FIX: Object '%s' relocated from (%d,%d) to (%d,%d) — was on invalid tile" % [obj.name, old_pos.x, old_pos.y, new_pos.x, new_pos.y])

	# 4. Check that NPCs/objects don't overlap each other or block narrow paths
	var occupied: Dictionary = {} # "x,y" -> entity name
	for b in current_zone_data.buildings:
		for bx in range(b.grid_x, b.grid_x + b.width_tiles):
			for by in range(b.grid_y, b.grid_y + b.height_tiles):
				occupied["%d,%d" % [bx, by]] = "building:" + b.name

	for npc in current_zone_data.npcs:
		var key = "%d,%d" % [npc.x, npc.y]
		if occupied.has(key):
			# Overlapping with something — find a different spot
			var new_pos = _find_nearest_walkable.call(npc.x, npc.y)
			# Make sure the new spot isn't also occupied
			var new_key = "%d,%d" % [new_pos.x, new_pos.y]
			var attempts = 0
			while occupied.has(new_key) and attempts < 20:
				# Try neighbors
				for dir in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)]:
					var test = Vector2i(new_pos.x + dir.x, new_pos.y + dir.y)
					var test_key = "%d,%d" % [test.x, test.y]
					if _is_valid_placement.call(test.x, test.y) and not occupied.has(test_key):
						new_pos = test
						new_key = test_key
						break
				attempts += 1
			print("[ZoneGenerator] FIX: NPC '%s' moved from (%d,%d) to (%d,%d) — was overlapping '%s'" % [npc.name, npc.x, npc.y, new_pos.x, new_pos.y, occupied.get(key, "?")])
			npc.x = new_pos.x
			npc.y = new_pos.y
		occupied["%d,%d" % [npc.x, npc.y]] = "npc:" + npc.name

	for obj in current_zone_data.objects:
		var key = "%d,%d" % [obj.x, obj.y]
		if occupied.has(key):
			var new_pos = _find_nearest_walkable.call(obj.x, obj.y)
			var new_key = "%d,%d" % [new_pos.x, new_pos.y]
			var attempts = 0
			while occupied.has(new_key) and attempts < 20:
				for dir in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)]:
					var test = Vector2i(new_pos.x + dir.x, new_pos.y + dir.y)
					var test_key = "%d,%d" % [test.x, test.y]
					if _is_valid_placement.call(test.x, test.y) and not occupied.has(test_key):
						new_pos = test
						new_key = test_key
						break
				attempts += 1
			print("[ZoneGenerator] FIX: Object '%s' moved from (%d,%d) to (%d,%d) — was overlapping '%s'" % [obj.name, obj.x, obj.y, new_pos.x, new_pos.y, occupied.get(key, "?")])
			obj.x = new_pos.x
			obj.y = new_pos.y
		occupied["%d,%d" % [obj.x, obj.y]] = "obj:" + obj.name

	# 5. Flood-fill reachability check — ensure all key points connect
	_validate_reachability(grid, grid_w, grid_h, solid_ids)

	print("[ZoneGenerator] Position validation complete.")

func _validate_reachability(grid: Array, grid_w: int, grid_h: int, solid_ids: Array):
	# Collect all key positions that must be reachable from each other
	var key_points: Array = []

	for tr in current_zone_data.transitions:
		key_points.append(Vector2i(tr.get("x", 0), tr.get("y", 0)))
	for npc in current_zone_data.npcs:
		key_points.append(Vector2i(npc.x, npc.y))
	for obj in current_zone_data.objects:
		key_points.append(Vector2i(obj.x, obj.y))
	for b in current_zone_data.buildings:
		# Building entrance (one tile below the building)
		var entrance_y = b.grid_y + b.height_tiles
		var entrance_x = b.grid_x + b.width_tiles / 2
		if entrance_y < grid_h:
			key_points.append(Vector2i(entrance_x, entrance_y))

	if key_points.is_empty():
		return

	# Flood-fill from the first key point
	var start = key_points[0]
	var reachable: Dictionary = {}
	var queue: Array = [start]
	reachable["%d,%d" % [start.x, start.y]] = true

	while queue.size() > 0:
		var pos = queue.pop_front()
		for dir in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)]:
			var nx = pos.x + dir.x
			var ny = pos.y + dir.y
			var key = "%d,%d" % [nx, ny]
			if nx >= 0 and ny >= 0 and nx < grid_w and ny < grid_h and not reachable.has(key):
				if nx < grid[ny].size() and not (grid[ny][nx] in solid_ids):
					reachable[key] = true
					queue.append(Vector2i(nx, ny))

	# Check which key points are NOT reachable
	var unreachable_points: Array = []
	for pt in key_points:
		if not reachable.has("%d,%d" % [pt.x, pt.y]):
			unreachable_points.append(pt)

	if unreachable_points.is_empty():
		print("[ZoneGenerator] Reachability check PASSED — all key points connected.")
		return

	print("[ZoneGenerator] WARNING: %d key points are unreachable! Attempting to carve paths..." % unreachable_points.size())

	# For each unreachable point, carve a straight-line path toward the start point
	for pt in unreachable_points:
		_carve_path_toward(grid, grid_w, grid_h, pt, start, solid_ids)

func _carve_path_toward(grid: Array, grid_w: int, grid_h: int, from: Vector2i, to: Vector2i, solid_ids: Array):
	# Simple approach: walk from 'from' toward 'to', clearing solid tiles along the way
	var current = from
	var max_steps = grid_w + grid_h # Safety limit
	var steps = 0

	while current != to and steps < max_steps:
		# Clear the current tile if it's solid
		if current.x >= 0 and current.y >= 0 and current.x < grid_w and current.y < grid_h and current.x < grid[current.y].size():
			if grid[current.y][current.x] in solid_ids:
				grid[current.y][current.x] = 0
				print("[ZoneGenerator] CARVE: Cleared solid tile at (%d,%d) to create path" % [current.x, current.y])

		# Move toward the target — prefer the axis with larger distance
		var dx = to.x - current.x
		var dy = to.y - current.y

		if abs(dx) > abs(dy):
			current.x += 1 if dx > 0 else -1
		elif dy != 0:
			current.y += 1 if dy > 0 else -1
		else:
			break # Arrived

		steps += 1

		# If we hit a walkable tile that's already reachable, we've connected
		if current.x >= 0 and current.y >= 0 and current.x < grid_w and current.y < grid_h:
			if not (grid[current.y][current.x] in solid_ids):
				# Check if this connects to the main reachable area by stopping here
				break

func _parse_npcs(raw_array: Array) -> Array[NpcData]:
	var result: Array[NpcData] = []
	for n_dict in raw_array:
		var npc = NpcData.new()
		npc.id = n_dict.get("id", str(randi()))
		npc.name = n_dict.get("name", "Unknown NPC")
		npc.description = n_dict.get("description", "")
		npc.dialog = n_dict.get("dialog", "Hello.")
		npc.goals = n_dict.get("goals", "")
		npc.relationships = n_dict.get("relationships", "")
		npc.story_relevance = n_dict.get("story_relevance", "")
		npc.x = n_dict.get("x", 0)
		npc.y = n_dict.get("y", 0)
		npc.movement_type = n_dict.get("movement_type", "static")
		npc.wander_radius = n_dict.get("wander_radius", 0)
		npc.image_prompt = n_dict.get("sprite_prompt", "pixel art character")
		result.append(npc)
	return result

func _parse_objects(raw_array: Array) -> Array[ObjectData]:
	var result: Array[ObjectData] = []
	for o_dict in raw_array:
		var obj = ObjectData.new()
		obj.id = o_dict.get("id", str(randi()))
		obj.name = o_dict.get("name", "Unknown Object")
		obj.description = o_dict.get("description", "")
		obj.interaction_prompt = o_dict.get("interaction_prompt", "")
		obj.x = o_dict.get("x", 0)
		obj.y = o_dict.get("y", 0)
		obj.image_prompt = o_dict.get("image_prompt", "pixel art object")
		result.append(obj)
	return result

# --- Building Interior Generation (NPCs + Objects per building) ---
func _generate_next_building_interior():
	if _pending_interior_buildings.is_empty():
		print("[ZoneGenerator] All building interiors generated. Starting image pipeline...")
		_start_image_pipeline()
		return

	_current_interior_building = _pending_interior_buildings.pop_front()
	var current_num = _total_interior_buildings - _pending_interior_buildings.size()

	progress_update.emit("Generating interior for building %d/%d: %s..." % [current_num, _total_interior_buildings, _current_interior_building.name])
	_awaiting_building_interiors = true

	var context = "=== WORLD CONTEXT ===\n"
	if generation_world:
		context += "World Theme: %s\n" % generation_world.theme_prompt
		context += "World Premise: %s\n" % generation_world.description
		context += "Plot Summary: %s\n" % generation_world.plot_summary
		context += "Track A (Personal Quest): %s\n" % generation_world.track_a_personal_quest
		context += "Track B (Disruptor): %s\n" % generation_world.track_b_disruptor

	context += "\n=== ZONE CONTEXT ===\n"
	context += "Zone: %s\n" % current_region.name
	context += "Zone Type: %s\n" % ["Town", "Route", "Dungeon"][current_region.zone_type]
	context += "Description: %s\n" % current_region.description
	context += "Narrative Purpose: %s\n" % current_region.narrative_purpose
	context += "Apex Objective: %s\n" % current_region.apex_objective
	if not current_region.narrative_block.is_empty():
		context += "Narrative Block (what happens in this zone):\n%s\n" % current_region.narrative_block

	context += "\n=== BUILDING ===\n"
	context += "Name: %s\n" % _current_interior_building.name
	context += "ID: %s\n" % _current_interior_building.id
	context += "Size: %dx%d tiles\n" % [_current_interior_building.width_tiles, _current_interior_building.height_tiles]

	var schema = {
		"type": "OBJECT",
		"properties": {
			"npcs": {
				"type": "ARRAY",
				"description": "List of NPCs inside this building (e.g., receptionists, shopkeepers, healers, residents).",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING"},
						"name": {"type": "STRING"},
						"description": {"type": "STRING", "description": "Visual and narrative description of this NPC."},
						"dialog": {"type": "STRING", "description": "What they say when spoken to."},
						"goals": {"type": "STRING", "description": "What this NPC hopes to achieve or what their motivation is."},
						"relationships": {"type": "STRING", "description": "Their relationship to other characters, factions, or the world."},
						"story_relevance": {"type": "STRING", "description": "How they connect to the main plot or the current zone's narrative."},
						"x": {"type": "INTEGER", "description": "Relative interior X coordinate (rough estimate)"},
						"y": {"type": "INTEGER", "description": "Relative interior Y coordinate (rough estimate)"},
						"movement_type": {"type": "STRING", "description": "Allowed: 'static', 'wander', 'spin'"},
						"wander_radius": {"type": "INTEGER", "description": "How far they wander if movement_type is wander"},
						"sprite_prompt": {"type": "STRING", "description": "Visual prompt for 2D top-down RPG pixel art trainer sprite. Character must have black outline."}
					},
					"required": ["id", "name", "description", "dialog", "goals", "relationships", "story_relevance", "x", "y", "movement_type", "wander_radius", "sprite_prompt"]
				}
			},
			"objects": {
				"type": "ARRAY",
				"description": "List of interactable objects inside this building (e.g., healing machines, shop counters, bookshelves, computers).",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING", "description": "Unique id e.g. 'obj_healing_machine'"},
						"name": {"type": "STRING", "description": "Display name of the object"},
						"description": {"type": "STRING", "description": "Visual and narrative description of this object."},
						"interaction_prompt": {"type": "STRING", "description": "Text shown when the player interacts with this object."},
						"x": {"type": "INTEGER", "description": "Relative interior X coordinate"},
						"y": {"type": "INTEGER", "description": "Relative interior Y coordinate"},
						"image_prompt": {"type": "STRING", "description": "Visual prompt for 2D top-down RPG pixel art object sprite. Object must have black outline."}
					},
					"required": ["id", "name", "description", "interaction_prompt", "x", "y", "image_prompt"]
				}
			}
		},
		"required": ["npcs", "objects"]
	}

	var system_prompt = """You are a level design data generator for building interiors in a 2D monster-taming RPG.
Generate the NPCs and interactable objects that belong inside this building.

NPC RULES:
- PokeCenters MUST have a Nurse Joy (healer) NPC.
- PokeMarts MUST have a Shopkeeper NPC.
- CACHING RULE: Recurring characters (like Nurse Joy) MUST use their EXACT identical 'name' across all zones.
- Each NPC's dialog should reflect the building's purpose and the zone's narrative.

OBJECT RULES:
- Include interactable objects appropriate for the building type (healing machines, shop displays, bookshelves, computers, etc.).
- Each object has an 'interaction_prompt' — the text shown when the player interacts with it.
- Objects should enhance the atmosphere and provide lore or gameplay functionality."""

	var full_prompt = system_prompt + "\n\n" + context

	llm_client.generate_json(full_prompt, schema)

func _on_building_interior_completed(data: Dictionary):
	_awaiting_building_interiors = false

	if _current_interior_building:
		var b_npcs = _parse_npcs(data.get("npcs", []))
		for n in b_npcs:
			_current_interior_building.npcs.append(n)

		var b_objects = _parse_objects(data.get("objects", []))
		for o in b_objects:
			_current_interior_building.objects.append(o)

		print("[ZoneGenerator] Building '%s': %d NPCs, %d objects" % [_current_interior_building.name, _current_interior_building.npcs.size(), _current_interior_building.objects.size()])

	_generate_next_building_interior()

func _start_image_pipeline():
	pending_tiles = current_zone_data.tile_dictionary.keys()

	pending_buildings.clear()
	for b in current_zone_data.buildings:
		pending_buildings.append(b.id)

	pending_npcs.clear()
	pending_npcs.append_array(current_zone_data.npcs)
	for b in current_zone_data.buildings:
		pending_npcs.append_array(b.npcs)

	pending_objects.clear()
	pending_objects.append_array(current_zone_data.objects)
	for b in current_zone_data.buildings:
		pending_objects.append_array(b.objects)

	generated_images.clear()

	if pending_tiles.size() > 0:
		_process_next_tile()
	elif pending_buildings.size() > 0:
		_process_next_building()
	elif pending_npcs.size() > 0:
		_process_next_npc()
	elif pending_objects.size() > 0:
		_process_next_object()
	else:
		_stitch_atlas()

func _process_next_tile():
	if pending_tiles.is_empty():
		_process_next_building()
		return
		
	current_tile_id = pending_tiles.pop_front()
	var tile_info = current_zone_data.tile_dictionary.get(current_tile_id, {})
	var prompt = tile_info.get("image_prompt", "pixel art grass tile")
	progress_update.emit("Generating tile art: " + prompt)
	
	# Pass to Comfy UI Image Client for standard 64x64 grid (generating at 1024)
	image_client.generate_image(prompt, 1024, 1024)

func _process_next_building():
	if pending_buildings.is_empty():
		_process_next_npc()
		return
		
	current_building_id = pending_buildings.pop_front()
	var b_target: BuildingData = null
	for b in current_zone_data.buildings:
		if b.id == current_building_id:
			b_target = b
			break
			
	if b_target:
		var prompt = b_target.image_prompt + " 2D game asset, isolated on a pure flat bright green background (#00FF00). Flat lighting, zero cast shadows, no ground plane, no floor. The building has a thick, solid black outline. Clean die-cut concept art style. floating in the center of the frame"
		progress_update.emit("Generating building facade: " + b_target.name)
		
		# Generate based on aspect ratio of the grid footprint. 1 tile = 512px to keep it huge but manageable.
		# A 3x3 building generates a 1536x1536 image. A 4x2 generates 2048x1024.
		var gen_w = b_target.width_tiles * 512
		var gen_h = b_target.height_tiles * 512
		
		# Clamp to avoid VRAM explosion on massive buildings
		if gen_w > 2048: gen_w = 2048
		if gen_w < 512: gen_w = 512
		if gen_h > 2048: gen_h = 2048
		if gen_h < 512: gen_h = 512
		
		# Flux models typically like dimensions divisible by 16 or 32, which 512 intervals already are.
		image_client.generate_image(prompt, gen_w, gen_h)
	else:
		current_building_id = ""
		_process_next_building()

func _process_next_npc():
	if pending_npcs.is_empty():
		_process_next_object()
		return
		
	current_npc = pending_npcs.pop_front()
	
	# Check if we already generated a sprite for this character in this world
	var target_world_id = GameManager.current_world.id if GameManager.current_world else ""
	if target_world_id != "":
		if AssetManager.has_npc_image(target_world_id, current_npc.name):
			progress_update.emit("Found cached sprite for: " + current_npc.name)
			current_npc.image_texture = AssetManager.load_npc_image(target_world_id, current_npc.name)
			current_npc = null
			_process_next_npc()
			return
	
	var prompt = current_npc.image_prompt + " 2D game asset, isolated on a pure flat bright green background (#00FF00). Flat lighting, zero cast shadows, no ground plane, no floor. The character has a thick, solid black outline. Clean die-cut concept art style. floating in the center of the frame"
	progress_update.emit("Generating NPC sprite: " + current_npc.name)
	
	image_client.generate_image(prompt, 512, 512)

func _process_next_object():
	if pending_objects.is_empty():
		_stitch_atlas()
		return

	current_object = pending_objects.pop_front()

	var prompt = current_object.image_prompt + " 2D game asset, isolated on a pure flat bright green background (#00FF00). Flat lighting, zero cast shadows, no ground plane, no floor. The object has a thick, solid black outline. Clean die-cut concept art style. floating in the center of the frame"
	progress_update.emit("Generating object sprite: " + current_object.name)

	image_client.generate_image(prompt, 512, 512)

func _on_image_completed(texture: ImageTexture):
	if current_tile_id != "":
		generated_images[current_tile_id] = texture.get_image()
		current_tile_id = ""
		_process_next_tile()
	elif current_building_id != "":
		for b in current_zone_data.buildings:
			if b.id == current_building_id:
				b.image_texture = texture
				break
		current_building_id = ""
		_process_next_building()
	elif current_npc != null:
		current_npc.image_texture = texture
		current_npc = null
		_process_next_npc()
	elif current_object != null:
		current_object.image_texture = texture
		current_object = null
		_process_next_object()

func _stitch_atlas():
	progress_update.emit("Stitching tile atlas...")
	
	var tile_size = 64
	var num_tiles = generated_images.size()
	
	if num_tiles == 0:
		_finish_generation()
		return
		
	var cols = ceil(sqrt(num_tiles))
	var rows = ceil(float(num_tiles) / cols)
	
	var atlas_w = cols * tile_size
	var atlas_h = rows * tile_size
	
	var atlas_img = Image.create(atlas_w, atlas_h, false, Image.FORMAT_RGBA8)
	
	var index = 0
	for t_id in generated_images.keys():
		var img: Image = generated_images[t_id]
		
		# Crop to the actual drawn pixels (removes transparent padding)
		var used_rect = img.get_used_rect()
		if used_rect.has_area() and used_rect != Rect2i(0, 0, img.get_width(), img.get_height()):
			var cropped = Image.create(used_rect.size.x, used_rect.size.y, false, img.get_format())
			cropped.blit_rect(img, used_rect, Vector2i.ZERO)
			img = cropped
			
		# Resize the tightly cropped tile to exactly fill 64x64
		img.resize(tile_size, tile_size, Image.INTERPOLATE_LANCZOS)
		
		var grid_x = index % int(cols)
		var grid_y = index / int(cols)
		
		var dest = Vector2i(grid_x * tile_size, grid_y * tile_size)
		atlas_img.blit_rect(img, Rect2i(0, 0, img.get_width(), img.get_height()), dest)
		
		# Store where this tile was placed in the atlas
		current_zone_data.tile_dictionary[t_id]["atlas_coords"] = [grid_x, grid_y]
		index += 1
		
	current_zone_data.atlas_texture = ImageTexture.create_from_image(atlas_img)
	_finish_generation()

func _finish_generation(world: GameWorldData = null):
	var target_world = world if world != null else generation_world
	var target_world_id = target_world.id if target_world != null else GameManager.current_world.id
	AssetManager.save_zone_data(current_zone_data, target_world_id)
	progress_update.emit("Zone Generation Finished!")
	generation_complete.emit(current_zone_data)

func _on_error(msg: String):
	progress_update.emit("Error: " + msg)
	error_occurred.emit(msg)

class_name ZoneGenerator
extends Node

signal progress_update(msg: String)
signal generation_complete(zone_data: ZoneGenerationData)
signal error_occurred(msg: String)

var llm_client: LLMClient
var image_client: ImageClient

var current_region: RegionData
var current_zone_data: ZoneGenerationData

var pending_tiles: Array = []
var pending_buildings: Array = []

var generated_images: Dictionary = {} # String ID -> Image
var current_tile_id: String = ""
var current_building_id: String = ""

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

func generate_zone(region: RegionData):
	current_region = region
	current_zone_data = ZoneGenerationData.new()
	current_zone_data.zone_id = region.id
	
	progress_update.emit("Structuring zone layout via AI...")
	
	var schema = {
		"type": "OBJECT",
		"properties": {
			"grid": {
				"type": "ARRAY",
				"description": "2D array (list of lists) of integers representing the map grid.",
				"items": {
					"type": "ARRAY",
					"items": {"type": "INTEGER"}
				}
			},
			"tile_types": {
				"type": "ARRAY",
				"description": "List of all unique tiles found in the grid.",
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
			"npc_placements": {
				"type": "ARRAY",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING"},
						"x": {"type": "INTEGER"},
						"y": {"type": "INTEGER"},
						"sprite_prompt": {"type": "STRING", "description": "Visual prompt for 2D top-down RPG pixel art trainer sprite. There must be a clear distinction between the foreground character and the background, and the foreground character must have a black outline."}
					},
					"required": ["id", "x", "y", "sprite_prompt"]
				}
			},
			"buildings": {
				"type": "ARRAY",
				"description": "Optional list of distinct buildings placed on top of the grid.",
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
		"required": ["grid", "tile_types", "npc_placements", "transitions"]
	}
	
	var system_prompt = "You are a level designer algorithm. Generate the JSON blueprint for a 2D RPG zone."
	var full_prompt = system_prompt + "\n\nZone Name: %s\nZone Type (0=Town,1=Route,2=Dungeon): %d\nDescription: %s\n" % [region.name, region.zone_type, region.description]
	
	if region.connected_regions.size() > 0:
		full_prompt += "This zone connects to the following region IDs: " + ", ".join(region.connected_regions) + ".\n"
		full_prompt += "You MUST place at least one exit/transition in the 'transitions' array pointing to each of these connected region IDs, placed logically at the edges of the map or at paths.\n"
		
	full_prompt += "Make sure the walkable ground tile is '0'.\n"
	full_prompt += "GLOBAL RULE - Organic Tile Clustering: You MUST group similar tiles together. Water should form continuous ponds, trees should form thick groves, and tall grass should generate in large contiguous patches. Strictly avoid 'checkerboard' or noisy, randomized individual tile placements.\n\n"
	
	if region.zone_type == 0:
		full_prompt += "TOWN DESIGN (Zone Type 0):\n"
		full_prompt += "- Grid Size: MUST be roughly 25x25 to 30x30.\n"
		full_prompt += "- Boundaries: The entire outer perimeter must be walled off with a thick border of solid tiles (trees, mountains, or fences).\n"
		full_prompt += "- Paths First: Generate a clear, connected network of path tiles (brick/gravel) that lead from the zone transitions to the center of town.\n"
		full_prompt += "- Building Placement: Cluster 3 to 5 'buildings' logically along these paths. You MUST include a PokeCenter and a PokeMart. Key buildings like the PokeCenter and PokeMart should be highly accessible near the center or entrance. Ensure building footprints fit logically. In their image_prompts, PokeCenters MUST have a distinct red roof and white walls. PokeMarts MUST have a distinct blue roof and white walls.\n"
		full_prompt += "- Safe Zones: Strictly forbid is_encounter_tile = true (tall grass/deep water) inside the main town area.\n"
	elif region.zone_type == 1:
		full_prompt += "ROUTE DESIGN (Zone Type 1):\n"
		full_prompt += "- Grid Size: MUST be rectangular, e.g., 16x40 or 40x16, to emphasize travel.\n"
		full_prompt += "- Guided Linearity: Create a winding main path connecting the entrance transition to the exit transition. Do not make it a straight line.\n"
		full_prompt += "- Choke Points: Use natural obstacles (clusters of trees, rock formations, or water) to break up the space and create choke points.\n"
		full_prompt += "- The Tall Grass Tax: Place large, organic-looking blocks of is_encounter_tile = true (tall grass) that intentionally block the most direct path, forcing the player to walk through them to progress. Avoid scattering single, isolated grass tiles.\n"
	elif region.zone_type == 2:
		full_prompt += "DUNGEON DESIGN (Zone Type 2):\n"
		full_prompt += "- Grid Size: MUST be roughly 35x35 to 40x40.\n"
		full_prompt += "- Structure: Create a maze-like layout using claustrophobic borders (cave walls or dense thickets).\n"
		full_prompt += "- Exploration: Build a main critical path that leads to the transitions, but include 2 to 3 deliberate dead-end branches designed for NPC placements or future loot.\n"
		full_prompt += "- Hostile Ground: The majority of the walkable floor should be flagged as is_encounter_tile = true.\n"
	
	llm_client.generate_json(full_prompt, schema)

func _on_llm_completed(data: Dictionary):
	progress_update.emit("Parsing zone layout...")
	current_zone_data.grid = data.get("grid", [])
	
	current_zone_data.tile_dictionary = {}
	var tile_types = data.get("tile_types", [])
	for t in tile_types:
		var t_id = t.get("id", "")
		if t_id != "":
			current_zone_data.tile_dictionary[t_id] = t
			
	current_zone_data.npc_placements = data.get("npc_placements", [])
	current_zone_data.transitions = data.get("transitions", [])
	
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
	
	pending_tiles = current_zone_data.tile_dictionary.keys()
	
	pending_buildings.clear()
	for b in current_zone_data.buildings:
		pending_buildings.append(b.id)
		
	generated_images.clear()
	
	if pending_tiles.size() > 0:
		_process_next_tile()
	elif pending_buildings.size() > 0:
		_process_next_building()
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
		_stitch_atlas()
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

func _finish_generation():
	AssetManager.save_zone_data(current_zone_data, GameManager.current_world.id)
	progress_update.emit("Zone Generation Finished!")
	generation_complete.emit(current_zone_data)

func _on_error(msg: String):
	progress_update.emit("Error: " + msg)
	error_occurred.emit(msg)

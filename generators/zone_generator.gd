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
var generated_images: Dictionary = {} # String ID -> Image
var current_tile_id: String = ""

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
						"image_prompt": {"type": "STRING", "description": "Visual prompt for 2D top-down RPG pixel art tile. e.g. 'top-down 2D pixel art RPG tile of green grass'"}
					},
					"required": ["id", "name", "is_solid", "image_prompt"]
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
						"sprite_prompt": {"type": "STRING"}
					},
					"required": ["id", "x", "y", "sprite_prompt"]
				}
			}
		},
		"required": ["grid", "tile_types", "npc_placements"]
	}
	
	var system_prompt = "You are a level designer algorithm. Generate the JSON blueprint for a 2D RPG zone."
	var full_prompt = system_prompt + "\n\nZone Name: %s\nZone Type (0=Town,1=Route,2=Dungeon): %d\nDescription: %s\n" % [region.name, region.zone_type, region.description]
	full_prompt += "Generate a grid size of roughly 15x15. Make sure the ground tile is '0'. Border the map with thick solid walls/trees."
	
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
	
	pending_tiles = current_zone_data.tile_dictionary.keys()
	generated_images.clear()
	
	if pending_tiles.size() > 0:
		_process_next_tile()
	else:
		_stitch_atlas()

func _process_next_tile():
	if pending_tiles.is_empty():
		_stitch_atlas()
		return
		
	current_tile_id = pending_tiles.pop_front()
	var tile_info = current_zone_data.tile_dictionary.get(current_tile_id, {})
	var prompt = tile_info.get("image_prompt", "pixel art grass tile")
	progress_update.emit("Generating tile art: " + prompt)
	
	# Pass to Comfy UI Image Client
	image_client.generate_image(prompt)

func _on_image_completed(texture: ImageTexture):
	if current_tile_id != "":
		generated_images[current_tile_id] = texture.get_image()
		current_tile_id = ""
		_process_next_tile()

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
		# Assume Comfy output is large, resize to 64x64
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
	AssetManager.save_zone_data(current_zone_data)
	progress_update.emit("Zone Generation Finished!")
	generation_complete.emit(current_zone_data)

func _on_error(msg: String):
	progress_update.emit("Error: " + msg)
	error_occurred.emit(msg)

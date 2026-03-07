extends Node2D

@onready var tile_map = $TileMap
@onready var player = $Player
@onready var loading_ui = $CanvasLayer/PanelContainer
@onready var status_label = $CanvasLayer/PanelContainer/VBoxContainer/MarginContainer/StatusLabel

var image_client: ImageClient
var generator: ZoneGenerator

func _ready():
	_check_player_sprite()

func _check_player_sprite():
	if GameManager.current_save and GameManager.current_save.image_texture == null:
		loading_ui.show()
		status_label.text = "Generating Player Sprite..."
		image_client = ImageClient.new()
		add_child(image_client)
		image_client.image_generated.connect(_on_player_image_generated)
		image_client.generation_failed.connect(_on_player_image_failed)
		image_client.generate_image("A cool 2D top down RPG pixel art trainer character sprite, pokemon style")
	else:
		_check_and_load_zone()

func _on_player_image_generated(texture: ImageTexture):
	if image_client: image_client.queue_free()
	GameManager.current_save.image_texture = texture
	AssetManager.save_player_data(GameManager.current_save)
	_check_and_load_zone()

func _on_player_image_failed(msg: String):
	if image_client: image_client.queue_free()
	status_label.text = "Failed to gen player: " + msg
	_check_and_load_zone()

func _check_and_load_zone():
	if GameManager.current_world == null or GameManager.current_save == null:
		status_label.text = "Error: Missing world or save state!"
		return
		
	var region_id = GameManager.current_save.current_region_id
	var current_region: RegionData = null
	
	for z in GameManager.current_world.zones:
		if z.id == region_id:
			current_region = z
			break
			
	var zone_data = AssetManager.load_zone_data(region_id)
	
	if zone_data != null and zone_data.atlas_texture != null:
		# Zone already exists! Load it up
		loading_ui.hide()
		_build_scene(zone_data)
	else:
		if current_region == null:
			# Needs a region to generate anything
			status_label.text = "Error: No region data found to generate zone from!"
			return
			
		loading_ui.show()
		status_label.text = "Initializing zone generation..."
		
		# Generate on the fly
		generator = ZoneGenerator.new()
		add_child(generator)
		generator.progress_update.connect(_on_generation_progress)
		generator.generation_complete.connect(_on_generation_complete)
		generator.error_occurred.connect(_on_generation_error)
		
		generator.generate_zone(current_region)

func _on_generation_progress(msg: String):
	status_label.text = msg

func _on_generation_error(msg: String):
	status_label.text = "Error: " + msg

func _on_generation_complete(zone_data: ZoneGenerationData):
	generator.queue_free()
	loading_ui.hide()
	_build_scene(zone_data)

func _build_scene(data: ZoneGenerationData):
	print("Building Tilemap for Zone ", data.zone_id)
	
	var ts = TileSet.new()
	ts.tile_size = Vector2i(64, 64)
	ts.add_physics_layer(0)
	ts.set_physics_layer_collision_layer(0, 1)
	ts.set_physics_layer_collision_mask(0, 1)
	
	var t_source = TileSetAtlasSource.new()
	t_source.texture = data.atlas_texture
	t_source.texture_region_size = Vector2i(64, 64)
	ts.add_source(t_source, 0)
	
	for key in data.tile_dictionary.keys():
		var tile_info = data.tile_dictionary[key]
		var coords_array = tile_info.get("atlas_coords", [0, 0])
		var a_coord = Vector2i(int(coords_array[0]), int(coords_array[1]))
		
		t_source.create_tile(a_coord)
		
		var is_solid_val = tile_info.get("is_solid", false)
		if typeof(is_solid_val) == TYPE_STRING:
			is_solid_val = (is_solid_val.to_lower() == "true")
			
		if is_solid_val:
			print("Marking tile solid: ", tile_info.get("name", key))
			var tile_data = t_source.get_tile_data(a_coord, 0)
			if tile_data:
				tile_data.add_collision_polygon(0)
				# 64x64 box around center (0,0) -> -32 to 32
				var poly = PackedVector2Array([
					Vector2(-32, -32),
					Vector2(32, -32),
					Vector2(32, 32),
					Vector2(-32, 32)
				])
				tile_data.set_collision_polygon_points(0, 0, poly)
				
	tile_map.tile_set = ts
	
	# Paint cells
	tile_map.clear()
	var grid = data.grid
	var spawn_pos = Vector2i(1, 1) # Default
	
	for y in range(grid.size()):
		var row = grid[y]
		for x in range(row.size()):
			var cell_id = str(int(row[x]))
			if data.tile_dictionary.has(cell_id):
				var coords_array = data.tile_dictionary[cell_id].get("atlas_coords", [0, 0])
				var a_coord = Vector2i(int(coords_array[0]), int(coords_array[1]))
				tile_map.set_cell(0, Vector2i(x, y), 0, a_coord)
				
				# If we find walkable ground (e.g. ID "0"), potentially set spawn
				if cell_id == "0" and spawn_pos == Vector2i(1,1):
					spawn_pos = Vector2i(x, y)
					
	# Find first empty walkable tile near middle ideally, but for now spawn at simple spot:
	# Multiply by 64 for world space and offset by 32 (half tile)
	player.global_position = Vector2(spawn_pos.x * 64 + 32, spawn_pos.y * 64 + 32)
	
	if GameManager.current_save and GameManager.current_save.image_texture:
		var tex = GameManager.current_save.image_texture
		var s = player.get_node("Sprite2D")
		s.texture = tex
		
		# Scale the generated image (often 1024x1024) down so it fits nicely in a ~64px grid cell
		var scale_factor = 64.0 / float(tex.get_width())
		s.scale = Vector2(scale_factor, scale_factor)

	_create_world_bounds(grid[0].size(), grid.size())

func _create_world_bounds(width: int, height: int):
	var static_body = StaticBody2D.new()
	add_child(static_body)
	
	var w_pixels = width * 64
	var h_pixels = height * 64
	var thickness = 100
	
	# Top
	_add_rect_shape(static_body, Vector2(w_pixels / 2.0, -thickness / 2.0), Vector2(w_pixels + thickness*2, thickness))
	# Bottom
	_add_rect_shape(static_body, Vector2(w_pixels / 2.0, h_pixels + thickness / 2.0), Vector2(w_pixels + thickness*2, thickness))
	# Left
	_add_rect_shape(static_body, Vector2(-thickness / 2.0, h_pixels / 2.0), Vector2(thickness, h_pixels + thickness*2))
	# Right
	_add_rect_shape(static_body, Vector2(w_pixels + thickness / 2.0, h_pixels / 2.0), Vector2(thickness, h_pixels + thickness*2))

func _add_rect_shape(body: StaticBody2D, pos: Vector2, size: Vector2):
	var shape = RectangleShape2D.new()
	shape.size = size
	var col = CollisionShape2D.new()
	col.shape = shape
	col.position = pos
	body.add_child(col)

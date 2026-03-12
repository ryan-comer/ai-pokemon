extends Node2D

@onready var tile_map = $TileMap
@onready var player = $Player
@onready var loading_ui = $CanvasLayer/PanelContainer
@onready var status_label = $CanvasLayer/PanelContainer/VBoxContainer/MarginContainer/StatusLabel
@onready var pokemon_btn = $CanvasLayer/HUD/PokemonBtn
@onready var party_viewer = $CanvasLayer/PartyViewer

var image_client: ImageClient
var generator: ZoneGenerator

var encounter_coords: Array[Vector2i] = []
var current_region_data: RegionData
var current_zone_overlay: ZoneOverlayData

var dialogue_overlay_scene = preload("res://ui/dialogue_overlay.tscn")
var dialogue_overlay

var quest_log_scene = preload("res://ui/quest_log.tscn")
var quest_log

var in_game_menu_scene = preload("res://ui/in_game_menu.tscn")
var in_game_menu

var npc_scene = preload("res://world/npc.tscn")
var object_scene = preload("res://world/interactable_object.tscn")

func _ready():
	dialogue_overlay = dialogue_overlay_scene.instantiate()
	$CanvasLayer.add_child(dialogue_overlay)
	
	quest_log = quest_log_scene.instantiate()
	$CanvasLayer.add_child(quest_log)
	
	in_game_menu = in_game_menu_scene.instantiate()
	$CanvasLayer.add_child(in_game_menu)
	in_game_menu.save_requested.connect(_on_save_requested)
	
	player.player_stepped.connect(_on_player_stepped)
	pokemon_btn.pressed.connect(_on_pokemon_btn_pressed)
	
	var quest_btn = $CanvasLayer/HUD/QuestBtn
	if quest_btn: quest_btn.pressed.connect(_on_quest_btn_pressed)
	
	var menu_btn = $CanvasLayer/HUD/MenuBtn
	if menu_btn: menu_btn.pressed.connect(_on_menu_btn_pressed)
	
	_check_player_sprite()
	
	EventBus.on_quests_updated.connect(_on_quests_updated)
	EventBus.on_world_action.connect(_on_world_action)

func _on_quests_updated():
	pass # Quest log UI refreshes itself via its own connection

func _on_world_action(action_type: String, params: Dictionary):
	print("[ZoneLevel] Received world action: ", action_type)
	match action_type:
		"show_starter_selection":
			var starter_scene = preload("res://ui/starter_selection.tscn")
			var starter_overlay = starter_scene.instantiate()
			$CanvasLayer.add_child(starter_overlay)
		"create_npc":
			_action_create_npc(params)
		"create_object":
			_action_create_object(params)
		"create_building":
			_action_create_building(params)
		"start_pokemon_battle":
			_action_start_battle(params)
		"give_item":
			_action_give_item(params)
		"teleport_player":
			_action_teleport_player(params)
		_:
			print("[ZoneLevel] Unknown action type: ", action_type)

# ---- Action Handlers ----

func _action_create_npc(params: Dictionary):
	var npc_data = NpcData.new()
	npc_data.id = params.get("name", "npc_" + str(randi())).to_lower().replace(" ", "_")
	npc_data.name = params.get("name", "Unknown NPC")
	npc_data.description = params.get("description", "")
	npc_data.dialog = params.get("dialog", "")
	npc_data.goals = params.get("goals", "")
	npc_data.story_relevance = params.get("story_relevance", "")
	npc_data.movement_type = params.get("movement_type", "static")
	npc_data.wander_radius = int(params.get("wander_radius", 0))
	npc_data.x = int(params.get("x", 5))
	npc_data.y = int(params.get("y", 5))
	npc_data.image_prompt = params.get("image_prompt", "")
	
	# Instantiate NPC immediately (without image for now)
	var npc_instance = npc_scene.instantiate()
	npc_instance.global_position = Vector2(npc_data.x * 64 + 32, npc_data.y * 64 + 32)
	add_child(npc_instance)
	npc_instance.setup(npc_data)
	npc_instance.npc_clicked.connect(_on_npc_clicked)
	
	# Save to overlay
	_ensure_overlay()
	current_zone_overlay.added_npcs.append(npc_data)
	_save_overlay()
	
	print("[ZoneLevel] Created NPC: ", npc_data.name, " at (", npc_data.x, ", ", npc_data.y, ")")

func _action_create_object(params: Dictionary):
	var obj_data = ObjectData.new()
	obj_data.id = params.get("name", "obj_" + str(randi())).to_lower().replace(" ", "_")
	obj_data.name = params.get("name", "Unknown Object")
	obj_data.description = params.get("description", "")
	obj_data.interaction_prompt = params.get("interaction_prompt", "")
	obj_data.x = int(params.get("x", 5))
	obj_data.y = int(params.get("y", 5))
	obj_data.image_prompt = params.get("image_prompt", "")
	
	# Instantiate object immediately
	var obj_instance = object_scene.instantiate()
	obj_instance.global_position = Vector2(obj_data.x * 64 + 32, obj_data.y * 64 + 32)
	add_child(obj_instance)
	obj_instance.setup(obj_data)
	obj_instance.object_clicked.connect(_on_object_clicked)
	
	# Save to overlay
	_ensure_overlay()
	current_zone_overlay.added_objects.append(obj_data)
	_save_overlay()
	
	print("[ZoneLevel] Created object: ", obj_data.name, " at (", obj_data.x, ", ", obj_data.y, ")")

func _action_create_building(params: Dictionary):
	var b = BuildingData.new()
	b.id = params.get("name", "bld_" + str(randi())).to_lower().replace(" ", "_")
	b.name = params.get("name", "Unknown Building")
	b.grid_x = int(params.get("x", 5))
	b.grid_y = int(params.get("y", 5))
	b.width_tiles = int(params.get("width_tiles", 3))
	b.height_tiles = int(params.get("height_tiles", 3))
	b.entrance_dir = params.get("entrance_dir", "bottom")
	b.image_prompt = params.get("image_prompt", "")
	
	# Create a placeholder building node immediately
	var base_node = Node2D.new()
	base_node.name = "Building_" + b.id
	var px_x = b.grid_x * 64
	var px_y = b.grid_y * 64
	base_node.global_position = Vector2(px_x, px_y)
	
	var w_pixels = b.width_tiles * 64
	var h_pixels = b.height_tiles * 64
	
	# Placeholder sprite (colored rectangle)
	var placeholder = PlaceholderTexture2D.new()
	placeholder.size = Vector2(w_pixels, h_pixels)
	var sprite = Sprite2D.new()
	sprite.texture = placeholder
	sprite.centered = false
	sprite.modulate = Color(0.5, 0.4, 0.3, 0.8)
	base_node.add_child(sprite)
	
	# Collision
	var static_body = StaticBody2D.new()
	var rect = RectangleShape2D.new()
	rect.size = Vector2(w_pixels, h_pixels)
	var col = CollisionShape2D.new()
	col.shape = rect
	col.position = Vector2(w_pixels / 2.0, h_pixels / 2.0)
	static_body.add_child(col)
	base_node.add_child(static_body)
	
	# Entrance trigger
	var entrance_area = Area2D.new()
	entrance_area.name = "Entrance"
	var ent_shape = RectangleShape2D.new()
	ent_shape.size = Vector2(64, 64)
	var ent_col = CollisionShape2D.new()
	ent_col.shape = ent_shape
	
	var door_x = w_pixels / 2.0
	var door_y = h_pixels + 32
	if b.entrance_dir == "top":
		door_x = w_pixels / 2.0
		door_y = -32
	elif b.entrance_dir == "left":
		door_x = -32
		door_y = h_pixels / 2.0
	elif b.entrance_dir == "right":
		door_x = w_pixels + 32
		door_y = h_pixels / 2.0
	
	ent_col.position = Vector2(door_x, door_y)
	entrance_area.add_child(ent_col)
	entrance_area.body_entered.connect(_on_building_entered.bind(b))
	base_node.add_child(entrance_area)
	
	add_child(base_node)
	
	# Save to overlay
	_ensure_overlay()
	current_zone_overlay.added_buildings.append(b)
	_save_overlay()
	
	print("[ZoneLevel] Created building: ", b.name, " at (", b.grid_x, ", ", b.grid_y, ")")

func _action_start_battle(params: Dictionary):
	# Save position first
	GameManager.current_save.last_pos_x = player.global_position.x
	GameManager.current_save.last_pos_y = player.global_position.y
	AssetManager.save_player_data(GameManager.current_save)
	
	var enemy_party: Array[PokemonData] = []
	
	if params.has("pokemon_id"):
		# Wild pokemon battle
		var pokemon_id = str(params.pokemon_id)
		var found_pokemon = _find_pokemon_by_id(pokemon_id)
		if found_pokemon:
			enemy_party.append(found_pokemon)
	
	if params.has("trainer_pokemon_ids") and typeof(params.trainer_pokemon_ids) == TYPE_ARRAY:
		# Trainer battle
		for pid in params.trainer_pokemon_ids:
			var p = _find_pokemon_by_id(str(pid))
			if p:
				enemy_party.append(p)
	
	if enemy_party.is_empty():
		# Fallback
		if not GameManager.current_world.pokedex.is_empty():
			enemy_party.append(GameManager.current_world.pokedex[0])
		else:
			print("[ZoneLevel] Cannot start battle: No pokemon found.")
			return
	
	GameManager.enemy_combat_party = enemy_party
	
	# Load player party
	var actual_party: Array[PokemonData] = []
	for pid in GameManager.current_save.party_pokemon_ids:
		var p = _find_pokemon_by_id(pid)
		if p:
			actual_party.append(p)
	
	if actual_party.is_empty():
		if not GameManager.current_world.pokedex.is_empty():
			actual_party.append(GameManager.current_world.pokedex[0])
	
	GameManager.player_combat_party = actual_party
	get_tree().change_scene_to_file("res://ui/combat_screen.tscn")

func _action_give_item(params: Dictionary):
	var item = {
		"id": params.get("item_id", "item_" + str(randi())),
		"name": params.get("item_name", "Unknown Item"),
		"quantity": int(params.get("quantity", 1))
	}
	
	# Check if item already exists in inventory
	var found = false
	for inv_item in GameManager.current_save.inventory:
		if inv_item.get("id", "") == item.id:
			inv_item["quantity"] = int(inv_item.get("quantity", 0)) + item.quantity
			found = true
			break
	
	if not found:
		GameManager.current_save.inventory.append(item)
	
	AssetManager.save_player_data(GameManager.current_save)
	print("[ZoneLevel] Gave item to player: ", item.name, " x", item.quantity)

func _action_teleport_player(params: Dictionary):
	var target_zone_id = params.get("zone_id", "")
	if target_zone_id == "":
		print("[ZoneLevel] Teleport failed: No zone_id provided.")
		return
	
	var target_x = float(params.get("x", 0)) * 64.0 + 32.0
	var target_y = float(params.get("y", 0)) * 64.0 + 32.0
	
	if target_zone_id == GameManager.current_save.current_region_id:
		# Same zone — just move the player
		player.global_position = Vector2(target_x, target_y)
		print("[ZoneLevel] Teleported player within zone to (", target_x, ", ", target_y, ")")
	else:
		# Different zone — transition
		GameManager.current_save.previous_region_id = GameManager.current_save.current_region_id
		GameManager.current_save.current_region_id = target_zone_id
		GameManager.current_save.last_pos_x = target_x
		GameManager.current_save.last_pos_y = target_y
		AssetManager.save_player_data(GameManager.current_save)
		get_tree().reload_current_scene()

# ---- Overlay Helpers ----

func _ensure_overlay():
	if current_zone_overlay == null:
		current_zone_overlay = ZoneOverlayData.new()
		current_zone_overlay.zone_id = GameManager.current_save.current_region_id

func _save_overlay():
	if current_zone_overlay:
		AssetManager.save_zone_overlay(
			current_zone_overlay,
			GameManager.current_save.save_id,
			GameManager.current_world.id
		)

# ---- Pokemon Lookup Helper ----

func _find_pokemon_by_id(pokemon_id: String) -> PokemonData:
	for p in GameManager.current_world.pokedex:
		if p.id == pokemon_id:
			return p
	return null

# ---- Standard Scene Setup ----

func _on_pokemon_btn_pressed():
	party_viewer.setup_party()
	party_viewer.show()

func _on_quest_btn_pressed():
	if not quest_log.visible:
		quest_log.open_log()
	else:
		quest_log.hide()

func _on_menu_btn_pressed():
	if not in_game_menu.visible:
		in_game_menu.open_menu()
	else:
		in_game_menu.close_menu()

func _unhandled_input(event):
	if event.is_action_pressed("ui_cancel"):
		if not in_game_menu.visible and not dialogue_overlay.visible and not quest_log.visible:
			in_game_menu.open_menu()

func _on_save_requested():
	GameManager.current_save.last_pos_x = player.global_position.x
	GameManager.current_save.last_pos_y = player.global_position.y
	AssetManager.save_player_data(GameManager.current_save)
	in_game_menu.show_save_success()

func _check_player_sprite():
	if GameManager.current_save and GameManager.current_save.image_texture == null:
		loading_ui.show()
		status_label.text = "Generating Player Sprite..."
		image_client = ImageClient.new()
		add_child(image_client)
		image_client.image_generated.connect(_on_player_image_generated)
		image_client.generation_failed.connect(_on_player_image_failed)
		var prompt = "A cool 2D top down RPG pixel art trainer character sprite, pokemon style. 2D game asset, isolated on a pure flat bright green background (#00FF00). Flat lighting, zero cast shadows, no ground plane, no floor. The character has a thick, solid black outline. Clean die-cut concept art style. floating in the center of the frame"
		if GameManager.current_world:
			if GameManager.current_world.theme_prompt != "":
				prompt += " Theme: " + GameManager.current_world.theme_prompt + "."
			if GameManager.current_world.description != "":
				prompt += " Description: " + GameManager.current_world.description
				
		image_client.generate_image(prompt)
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
			current_region_data = z
			break
			
	var zone_data = AssetManager.load_zone_data(region_id, GameManager.current_world.id)
	
	if zone_data != null and zone_data.atlas_texture != null:
		# Load save-specific overlay and merge with zone data
		var overlay = AssetManager.load_zone_overlay(
			region_id,
			GameManager.current_save.save_id,
			GameManager.current_world.id
		)
		if overlay:
			current_zone_overlay = overlay
			# Merge overlay entities into zone data for rendering
			for n in overlay.added_npcs:
				zone_data.npcs.append(n)
			for o in overlay.added_objects:
				zone_data.objects.append(o)
			for b in overlay.added_buildings:
				zone_data.buildings.append(b)
		
		loading_ui.hide()
		_build_scene(zone_data)
	else:
		status_label.text = "Error: Pre-generated zone data missing for " + region_id

func _build_scene(data: ZoneGenerationData):
	print("Building Tilemap for Zone ", data.zone_id)
	encounter_coords.clear()
	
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
		
		var is_encounter = tile_info.get("is_encounter_tile", false)
		if typeof(is_encounter) == TYPE_STRING: is_encounter = (is_encounter.to_lower() == "true")
		if is_encounter:
			encounter_coords.append(a_coord)
		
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
	var spawn_pixel_pos = Vector2(spawn_pos.x * 64 + 32, spawn_pos.y * 64 + 32)
	
	var prev_id = ""
	if GameManager.current_save:
		prev_id = GameManager.current_save.previous_region_id
		
	var max_y = grid.size() - 1
	var max_x = grid[0].size() - 1 if grid.size() > 0 else 0
		
	for b in data.buildings:
		var sp = _instantiate_building(b, prev_id)
		if sp != null: spawn_pixel_pos = sp
		
	for t in data.transitions:
		var sp = _instantiate_transition(t, prev_id, max_x, max_y)
		if sp != null: spawn_pixel_pos = sp
		
	var use_last_pos = false
	if GameManager.current_save and (GameManager.current_save.last_pos_x != 0.0 or GameManager.current_save.last_pos_y != 0.0):
		player.global_position = Vector2(GameManager.current_save.last_pos_x, GameManager.current_save.last_pos_y)
		use_last_pos = true
		
	if not use_last_pos:
		# Use default spawned position
		player.global_position = spawn_pixel_pos
	
	if GameManager.current_save and GameManager.current_save.image_texture:
		var tex = GameManager.current_save.image_texture
		var s = player.get_node("Sprite2D")
		s.texture = tex
		
		# Scale the generated image (often 1024x1024) down so it fits nicely in a ~64px grid cell
		var scale_factor = 64.0 / float(tex.get_width())
		s.scale = Vector2(scale_factor, scale_factor)

	if npc_scene:
		# Draw exterior NPCs
		for npc_data in data.npcs:
			var npc_instance = npc_scene.instantiate()
			npc_instance.global_position = Vector2(npc_data.x * 64 + 32, npc_data.y * 64 + 32)
			add_child(npc_instance)
			npc_instance.setup(npc_data)
			npc_instance.npc_clicked.connect(_on_npc_clicked)
			
		# Make a best-effort attempt to draw interior NPCs if this region is an interior
		if current_region_data and current_region_data.connected_regions.size() > 0:
			var parent_region_id = current_region_data.connected_regions[0]
			var parent_zone = AssetManager.load_zone_data(parent_region_id, GameManager.current_world.id)
			if parent_zone:
				for b in parent_zone.buildings:
					if b.interior_zone_id == current_region_data.id:
						for npc_data in b.npcs:
							var npc_instance = npc_scene.instantiate()
							npc_instance.global_position = Vector2(npc_data.x * 64 + 32, npc_data.y * 64 + 32)
							add_child(npc_instance)
							npc_instance.setup(npc_data)
							npc_instance.npc_clicked.connect(_on_npc_clicked)
						break
	
	# Draw interactable objects
	if object_scene:
		for obj_data in data.objects:
			var obj_instance = object_scene.instantiate()
			obj_instance.global_position = Vector2(obj_data.x * 64 + 32, obj_data.y * 64 + 32)
			add_child(obj_instance)
			obj_instance.setup(obj_data)
			obj_instance.object_clicked.connect(_on_object_clicked)
			
	_create_world_bounds(grid[0].size(), grid.size())
	
	# Check for Intro Sequence
	if GameManager.current_save.active_quests.is_empty() and GameManager.current_save.completed_quests.is_empty() and not GameManager.current_save.dynamic_state.has("intro_seen"):
		var intro_scene = preload("res://ui/story_intro_overlay.tscn")
		var intro_overlay = intro_scene.instantiate()
		$CanvasLayer.add_child(intro_overlay)
		intro_overlay.start_intro()
		
		# Mark as seen so we don't trigger it again even if quests are weird empty
		GameManager.current_save.dynamic_state["intro_seen"] = true
		AssetManager.save_player_data(GameManager.current_save)

func _on_npc_clicked(npc: NPC):
	if dialogue_overlay.visible: return # Already talking
	
	# Check distance to player
	var dist = player.global_position.distance_to(npc.global_position)
	if dist > 100.0:
		return # Too far away to talk
	
	npc.is_talking = true
	dialogue_overlay.show_dialogue(npc.data)
	
	dialogue_overlay.dialogue_finished.connect(func():
		npc.is_talking = false
	, CONNECT_ONE_SHOT)

func _on_object_clicked(obj: InteractableObject):
	if dialogue_overlay.visible: return # Already in dialogue
	
	# Check distance to player
	var dist = player.global_position.distance_to(obj.global_position)
	if dist > 100.0:
		return # Too far away
	
	dialogue_overlay.show_object_interaction(obj.data)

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

func _instantiate_building(b: BuildingData, prev_id: String):
	if not b.image_texture: return null
	
	var base_node = Node2D.new()
	base_node.name = "Building_" + b.id
	
	# Top-left anchoring per grid coords
	var px_x = b.grid_x * 64
	var px_y = b.grid_y * 64
	base_node.global_position = Vector2(px_x, px_y)
	
	var w_pixels = b.width_tiles * 64
	var h_pixels = b.height_tiles * 64
	
	var sprite = Sprite2D.new()
	sprite.texture = b.image_texture
	# Centers the Top-Left of the Sprite to (0,0) of base_node
	sprite.centered = false 
	
	# Scale down the ComfyUI image to fit the exact pixel footprint
	var sx = w_pixels / float(b.image_texture.get_width())
	var sy = h_pixels / float(b.image_texture.get_height())
	sprite.scale = Vector2(sx, sy)
	base_node.add_child(sprite)
	
	# Find the actual non-transparent bounds of the generated image
	var img = b.image_texture.get_image()
	var used_rect = img.get_used_rect()
	
	# Scale the rect to match the scaled sprite on the map
	var rx = used_rect.position.x * sx
	var ry = used_rect.position.y * sy
	var rw = used_rect.size.x * sx
	var rh = used_rect.size.y * sy
	
	# Solid Collision
	var static_body = StaticBody2D.new()
	var rect = RectangleShape2D.new()
	rect.size = Vector2(rw, rh)
	var col = CollisionShape2D.new()
	col.shape = rect
	# Place the physics box exactly over the non-transparent pixels
	col.position = Vector2(rx + rw / 2.0, ry + rh / 2.0)
	static_body.add_child(col)
	base_node.add_child(static_body)
	
	# Add entrance trigger
	var entrance_area = Area2D.new()
	entrance_area.name = "Entrance"
	
	var ent_shape = RectangleShape2D.new()
	# 64x64 entrance trigger pad
	ent_shape.size = Vector2(64, 64) 
	var ent_col = CollisionShape2D.new()
	ent_col.shape = ent_shape
	
	# Calculate door position relative to the ACTUAL visible building bounds, not the whitespace padding
	var door_x = 0
	var door_y = 0
	
	if b.entrance_dir == "bottom":
		door_x = rx + rw / 2.0
		door_y = ry + rh + 32
	elif b.entrance_dir == "top":
		door_x = rx + rw / 2.0
		door_y = ry - 32
	elif b.entrance_dir == "left":
		door_x = rx - 32
		door_y = ry + rh / 2.0
	elif b.entrance_dir == "right":
		door_x = rx + rw + 32
		door_y = ry + rh / 2.0
	else:
		door_x = rx + rw / 2.0
		door_y = ry + rh + 32
		
	ent_col.position = Vector2(door_x, door_y)
	entrance_area.add_child(ent_col)
	
	# Connect signal dynamically
	entrance_area.body_entered.connect(_on_building_entered.bind(b))
	base_node.add_child(entrance_area)
	
	add_child(base_node)
	
	if b.interior_zone_id == prev_id:
		var global_door = Vector2(px_x, px_y) + ent_col.position
		var spawn_offset = Vector2(0, 70)
		if b.entrance_dir == "top": spawn_offset = Vector2(0, -70)
		elif b.entrance_dir == "left": spawn_offset = Vector2(-70, 0)
		elif b.entrance_dir == "right": spawn_offset = Vector2(70, 0)
		return global_door + spawn_offset
		
	return null

func _instantiate_transition(t: Dictionary, prev_id: String, max_x: int, max_y: int):
	var target_zone_id = t.get("target_zone_id", "")
	if target_zone_id == "": return null
	
	var grid_x = t.get("x", 0)
	var grid_y = t.get("y", 0)
	var x = grid_x * 64
	var y = grid_y * 64
	
	var transition_area = Area2D.new()
	transition_area.name = "Transition_" + target_zone_id
	transition_area.global_position = Vector2(x + 32, y + 32) # Center of tile
	
	var shape = RectangleShape2D.new()
	shape.size = Vector2(64, 64)
	var col = CollisionShape2D.new()
	col.shape = shape
	transition_area.add_child(col)
	
	transition_area.body_entered.connect(_on_transition_entered.bind(target_zone_id, "Transition point"))
	add_child(transition_area)
	
	if target_zone_id == prev_id:
		var spawn_offset = Vector2(0, 70) # Default spawn below
		
		var dist_top = grid_y
		var dist_bottom = max_y - grid_y
		var dist_left = grid_x
		var dist_right = max_x - grid_x
		
		var min_dist = min(dist_top, min(dist_bottom, min(dist_left, dist_right)))
		
		if min_dist == dist_top:
			spawn_offset = Vector2(0, 70) # Spawn below (move inward from top)
		elif min_dist == dist_bottom:
			spawn_offset = Vector2(0, -70) # Spawn above (move inward from bottom)
		elif min_dist == dist_left:
			spawn_offset = Vector2(70, 0) # Spawn right (move inward from left)
		elif min_dist == dist_right:
			spawn_offset = Vector2(-70, 0) # Spawn left (move inward from right)
			
		return Vector2(x + 32, y + 32) + spawn_offset
		
	return null

func _on_building_entered(body: Node2D, b: BuildingData):
	if body.name == "Player":
		var target_zone_id = b.interior_zone_id
		_transition_to_zone(target_zone_id, "building facade!")

func _on_transition_entered(body: Node2D, target_zone_id: String, msg_context: String):
	if body.name == "Player":
		_transition_to_zone(target_zone_id, msg_context)

func _transition_to_zone(target_zone_id: String, context: String):
	print("Player entered ", context, ". Transitioning to: ", target_zone_id)
	GameManager.current_save.previous_region_id = GameManager.current_save.current_region_id
	GameManager.current_save.current_region_id = target_zone_id
	GameManager.current_save.last_pos_x = 0.0
	GameManager.current_save.last_pos_y = 0.0
	AssetManager.save_player_data(GameManager.current_save)
	get_tree().reload_current_scene()
	
func _on_player_stepped():
	if loading_ui.visible or party_viewer.visible: return
	if current_region_data == null:
		print("Debug: No current_region_data found!")
		return
	if current_region_data.possible_encounters.is_empty():
		print("Debug: No possible encounters for region: ", current_region_data.name)
		return
		
	# Block wild encounters until the player has a Pokemon to fight with
	if GameManager.current_save and GameManager.current_save.party_pokemon_ids.is_empty():
		return
	
	var tile_pos = tile_map.local_to_map(player.global_position)
	var atlas_coords = tile_map.get_cell_atlas_coords(0, tile_pos)
	
	print("Debug: Stepped on map cell ", tile_pos, " (Atlas coords: ", atlas_coords, ")")
	if encounter_coords.is_empty():
		print("Debug: No encounter tiles exist in this zone's tile dictionary.")
	
	if atlas_coords in encounter_coords:
		print("Debug: Standing on Encounter Tile! Rolling 10% RNG...")
		if randf() < 0.10: # 10% chance
			_trigger_wild_encounter()
		else:
			print("Debug: RNG failed. Safe.")

func _trigger_wild_encounter():
	print("Wild Encounter Triggered!")
	
	# Save exact position so they return here
	GameManager.current_save.last_pos_x = player.global_position.x
	GameManager.current_save.last_pos_y = player.global_position.y
	AssetManager.save_player_data(GameManager.current_save)
	
	# Generate Wild Pokemon
	var base_id = current_region_data.possible_encounters.pick_random()
	var base_pokemon = _find_pokemon_by_id(base_id)
	
	if not base_pokemon:
		# Fallback if ID not found somehow
		base_pokemon = GameManager.current_world.pokedex[0]
	
	# Pass the raw PokemonData. The combat screen will wrap it in CombatPokemon and assign levels.
	GameManager.enemy_combat_party = [base_pokemon]
	
	# Load player's actual party into GameManager
	var actual_party: Array[PokemonData] = []
	for pid in GameManager.current_save.party_pokemon_ids:
		var p = _find_pokemon_by_id(pid)
		if p:
			actual_party.append(p)
		
	if actual_party.is_empty():
		# Fallback if no party (shouldn't happen in a real game)
		actual_party.append(GameManager.current_world.pokedex[0])
		
	GameManager.player_combat_party = actual_party
	
	get_tree().change_scene_to_file("res://ui/combat_screen.tscn")

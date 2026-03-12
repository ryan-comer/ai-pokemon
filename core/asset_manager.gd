extends Node

# Handles saving and loading of generated assets

const SAVE_DIR = "user://generated_assets/"
const IMAGE_DIR = "user://generated_images/"
const WORLDS_DIR = "user://worlds/"
const SAVES_DIR = "user://saves/"
const ZONES_DIR = "user://zones/"
const ATLAS_DIR = "user://zones/atlases/"
const ZONE_OVERLAYS_DIR = "user://zone_overlays/"

func _ready():
	# Ensure directories exist
	var dir = DirAccess.open("user://")
	if not dir.dir_exists(SAVE_DIR):
		dir.make_dir(SAVE_DIR)
	if not dir.dir_exists(IMAGE_DIR):
		dir.make_dir(IMAGE_DIR)
	if not dir.dir_exists(WORLDS_DIR):
		dir.make_dir(WORLDS_DIR)
	if not dir.dir_exists(SAVES_DIR):
		dir.make_dir(SAVES_DIR)
	if not dir.dir_exists(ZONES_DIR):
		dir.make_dir(ZONES_DIR)
	if not dir.dir_exists(ATLAS_DIR):
		dir.make_dir(ATLAS_DIR)
	if not dir.dir_exists(ZONE_OVERLAYS_DIR):
		dir.make_dir(ZONE_OVERLAYS_DIR)

func save_pokemon_data(pokemon: PokemonData) -> void:
	var dict = pokemon.to_dict()
	var file_path = SAVE_DIR + "pokemon_" + pokemon.id + ".json"
	
	if pokemon.image_texture:
		var img_path = IMAGE_DIR + "pokemon_" + pokemon.id + ".png"
		var err = pokemon.image_texture.get_image().save_png(img_path)
		if err == OK:
			dict["image_path"] = img_path
		else:
			print("Error saving image to ", img_path)
			
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	if file:
		var json_string = JSON.stringify(dict, "\t")
		file.store_string(json_string)
		file.close()
		print("Saved Pokemon: ", pokemon.name)
	else:
		print("Error saving Pokemon JSON.")

func load_pokemon_data(id: String) -> PokemonData:
	var file_path = SAVE_DIR + "pokemon_" + id + ".json"
	if not FileAccess.file_exists(file_path):
		print("Pokemon file not found: ", file_path)
		return null
		
	var file = FileAccess.open(file_path, FileAccess.READ)
	var json_string = file.get_as_text()
	file.close()
	
	var json = JSON.new()
	if json.parse(json_string) == OK:
		var data = json.data
		var pokemon = PokemonData.new()
		pokemon.id = data.get("id", "")
		pokemon.name = data.get("name", "")
		var types_arr: Array[String] = []
		for t in data.get("types", []):
			types_arr.append(str(t))
		pokemon.types = types_arr
		
		pokemon.description = data.get("description", "")
		pokemon.hp = data.get("hp", 50)
		pokemon.attack = data.get("attack", 50)
		pokemon.defense = data.get("defense", 50)
		pokemon.special_attack = data.get("special_attack", 50)
		pokemon.special_defense = data.get("special_defense", 50)
		pokemon.speed = data.get("speed", 50)
		pokemon.image_prompt = data.get("image_prompt", "")
		
		var zones_arr: Array[String] = []
		for z in data.get("found_in_zones", []):
			zones_arr.append(str(z))
		pokemon.found_in_zones = zones_arr
		
		# Load image if path exists
		if data.has("image_path"):
			var img_path = data["image_path"]
			if FileAccess.file_exists(img_path):
				var img = Image.new()
				if img.load(img_path) == OK:
					pokemon.image_texture = ImageTexture.create_from_image(img)
					
		return pokemon
	
	print("Failed to parse JSON for Pokemon: ", id)
	return null

func save_game_world(world: GameWorldData) -> void:
	var dict = world.to_dict()
	
	for i in range(world.pokedex.size()):
		var p = world.pokedex[i]
		if p.image_texture:
			var img_path = IMAGE_DIR + "world_" + world.id + "_pokemon_" + p.id + ".png"
			var err = p.image_texture.get_image().save_png(img_path)
			if err == OK:
				dict["pokedex"][i]["image_path"] = img_path
	
	var file_path = WORLDS_DIR + world.id + ".json"
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(dict, "\t"))
		file.close()

func load_game_world(id: String) -> GameWorldData:
	var file_path = WORLDS_DIR + id + ".json"
	if not FileAccess.file_exists(file_path): return null
	var file = FileAccess.open(file_path, FileAccess.READ)
	var json_string = file.get_as_text()
	file.close()
	var json = JSON.new()
	if json.parse(json_string) == OK:
		var data = json.data
		var world = GameWorldData.new()
		world.id = data.get("id", "")
		world.name = data.get("name", "")
		world.theme_prompt = data.get("theme_prompt", "")
		world.description = data.get("description", "")
		world.plot_summary = data.get("plot_summary", "")
		world.track_a_personal_quest = data.get("track_a_personal_quest", "")
		world.track_b_disruptor = data.get("track_b_disruptor", "")
		
		var intersection: Array[String] = []
		for ra in data.get("intersection_events", []): intersection.append(str(ra))
		world.intersection_events = intersection
		
		world.convergence_point = data.get("convergence_point", "")
		world.resolution = data.get("resolution", "")
		
		var zones_list: Array[RegionData] = []
		for zd in data.get("zones", []):
			var z = RegionData.new()
			z.id = zd.get("id", "")
			z.name = zd.get("name", "")
			z.description = zd.get("description", "")
			z.narrative_purpose = zd.get("narrative_purpose", "")
			
			var lmarks: Array[String] = []
			for l in zd.get("landmarks", []): lmarks.append(str(l))
			z.landmarks = lmarks
			
			z.apex_objective = zd.get("apex_objective", "")
			z.validation_token = zd.get("validation_token", "")
			
			var hg: Array[String] = []
			for h in zd.get("hard_gates", []): hg.append(str(h))
			z.hard_gates = hg
			
			var sg: Array[String] = []
			for s in zd.get("soft_gates", []): sg.append(str(s))
			z.soft_gates = sg
			
			z.quest_unit_introduction = zd.get("quest_unit_introduction", "")
			z.quest_unit_barrier = zd.get("quest_unit_barrier", "")
			z.quest_unit_diversion = zd.get("quest_unit_diversion", "")
			z.quest_unit_conflict = zd.get("quest_unit_conflict", "")
			z.quest_unit_resolution = zd.get("quest_unit_resolution", "")
			z.zone_type = zd.get("zone_type", 1)
			
			var cr: Array[String] = []
			for c in zd.get("connected_regions", []): cr.append(str(c))
			z.connected_regions = cr
			
			z.base_level = zd.get("base_level", 1)
			z.max_level = zd.get("max_level", 100)
			
			var pe: Array[String] = []
			for p in zd.get("possible_encounters", []): pe.append(str(p))
			z.possible_encounters = pe
			
			zones_list.append(z)
		world.zones = zones_list
		
		var chars_list: Array[CharacterData] = []
		for cd in data.get("major_characters", []):
			var c = CharacterData.new()
			c.id = cd.get("id", "")
			c.name = cd.get("name", "")
			c.role = cd.get("role", "NPC")
			c.motivation = cd.get("motivation", "")
			c.flaw = cd.get("flaw", "")
			c.dialog_tree = cd.get("dialog_tree", {})
			c.location_id = cd.get("location_id", "")
			chars_list.append(c)
		world.major_characters = chars_list
		
		world.moves = data.get("moves", [])
		
		var pokedex_list: Array[PokemonData] = []
		for pd in data.get("pokedex", []):
			var p = PokemonData.new()
			p.id = pd.get("id", "")
			p.name = pd.get("name", "")
			
			var types: Array[String] = []
			for t in pd.get("types", []):
				types.append(str(t))
			p.types = types
			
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
			var machine_m: Array[String] = []
			for m in pd.get("machine_moves", []):
				machine_m.append(str(m))
			p.machine_moves = machine_m
			
			p.image_prompt = pd.get("image_prompt", "")
			
			var zones: Array[String] = []
			for z in pd.get("found_in_zones", []):
				zones.append(str(z))
			p.found_in_zones = zones
			
			p.is_starter = pd.get("is_starter", false)
			
			if pd.has("image_path"):
				var img_path = pd.get("image_path", "")
				if FileAccess.file_exists(img_path):
					var img = Image.new()
					if img.load(img_path) == OK:
						p.image_texture = ImageTexture.create_from_image(img)
			
			pokedex_list.append(p)
		world.pokedex = pokedex_list
		
		# Backwards compatibility patch for legacy saves
		for p in world.pokedex:
			for zid in p.found_in_zones:
				for z in world.zones:
					if z.id == zid:
						if not z.possible_encounters.has(p.id):
							z.possible_encounters.append(p.id)
						break
		
		return world
	return null

func delete_game_world(id: String) -> void:
	var file_path = WORLDS_DIR + id + ".json"
	if FileAccess.file_exists(file_path):
		var dir = DirAccess.open(WORLDS_DIR)
		dir.remove(id + ".json")
		print("Deleted game world: ", id)

func get_all_game_worlds() -> Array[GameWorldData]:
	var worlds: Array[GameWorldData] = []
	var dir = DirAccess.open(WORLDS_DIR)
	if dir:
		dir.list_dir_begin()
		var file_name = dir.get_next()
		while file_name != "":
			if not dir.current_is_dir() and file_name.ends_with(".json"):
				var id = file_name.replace(".json", "")
				var world = load_game_world(id)
				if world:
					worlds.append(world)
			file_name = dir.get_next()
	return worlds

func save_player_data(save_data: PlayerSaveData) -> void:
	var dict = save_data.to_dict()
	
	if save_data.image_texture:
		var img_path = IMAGE_DIR + "player_" + save_data.save_id + ".png"
		var err = save_data.image_texture.get_image().save_png(img_path)
		if err == OK:
			dict["image_path"] = img_path
			
	var file_path = SAVES_DIR + save_data.save_id + ".json"
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(dict, "\t"))
		file.close()

func load_player_data(save_id: String) -> PlayerSaveData:
	var file_path = SAVES_DIR + save_id + ".json"
	if not FileAccess.file_exists(file_path): return null
	var file = FileAccess.open(file_path, FileAccess.READ)
	var json_string = file.get_as_text()
	file.close()
	var json = JSON.new()
	if json.parse(json_string) == OK:
		var data = json.data
		var save_data = PlayerSaveData.new()
		save_data.save_id = data.get("save_id", "")
		save_data.world_id = data.get("world_id", "")
		save_data.player_name = data.get("player_name", "Red")
		save_data.current_region_id = data.get("current_region_id", "")
		save_data.previous_region_id = data.get("previous_region_id", "")
		save_data.last_pos_x = float(data.get("last_pos_x", 0.0))
		save_data.last_pos_y = float(data.get("last_pos_y", 0.0))
		
		# Load quests safely
		if data.has("active_quests") and typeof(data["active_quests"]) == TYPE_ARRAY:
			save_data.active_quests = data["active_quests"].duplicate(true)
			
		if data.has("completed_quests") and typeof(data["completed_quests"]) == TYPE_ARRAY:
			save_data.completed_quests = data["completed_quests"].duplicate(true)
			
		if data.has("dynamic_state") and typeof(data["dynamic_state"]) == TYPE_DICTIONARY:
			save_data.dynamic_state = data["dynamic_state"].duplicate(true)
		
		var party_ids: Array[String] = []
		for pid in data.get("party_pokemon_ids", []):
			party_ids.append(str(pid))
		save_data.party_pokemon_ids = party_ids
		
		var seen_ids: Array[String] = []
		for sid in data.get("seen_pokemon_ids", []):
			seen_ids.append(str(sid))
		save_data.seen_pokemon_ids = seen_ids
		
		if data.has("inventory") and typeof(data["inventory"]) == TYPE_ARRAY:
			save_data.inventory = data["inventory"].duplicate(true)
		
		if data.has("image_path"):
			var img_path = data["image_path"]
			if FileAccess.file_exists(img_path):
				var img = Image.new()
				if img.load(img_path) == OK:
					save_data.image_texture = ImageTexture.create_from_image(img)
		
		return save_data
	return null

func get_all_saves_for_world(world_id: String) -> Array[PlayerSaveData]:
	var saves: Array[PlayerSaveData] = []
	var dir = DirAccess.open(SAVES_DIR)
	if dir:
		dir.list_dir_begin()
		var file_name = dir.get_next()
		while file_name != "":
			if not dir.current_is_dir() and file_name.ends_with(".json"):
				var save_id = file_name.replace(".json", "")
				var save_data = load_player_data(save_id)
				if save_data and save_data.world_id == world_id:
					saves.append(save_data)
			file_name = dir.get_next()
	return saves

func delete_player_data(save_id: String) -> void:
	var file_path = SAVES_DIR + save_id + ".json"
	if FileAccess.file_exists(file_path):
		var dir = DirAccess.open(SAVES_DIR)
		dir.remove(save_id + ".json")
		print("Deleted save: ", save_id)

func save_zone_data(zone: ZoneGenerationData, world_id: String) -> void:
	var dict = zone.to_dict()
	
	for i in range(zone.buildings.size()):
		var b = zone.buildings[i]
		if b.image_texture:
			var img_path = IMAGE_DIR + "world_" + world_id + "_zone_" + zone.zone_id + "_building_" + b.id + ".png"
			var err = b.image_texture.get_image().save_png(img_path)
			if err == OK:
				dict["buildings"][i]["image_path"] = img_path
				
		for j in range(b.npcs.size()):
			var npc = b.npcs[j]
			if npc.image_texture:
				var img_path = get_npc_image_path(world_id, npc.name)
				var err = npc.image_texture.get_image().save_png(img_path)
				if err == OK:
					dict["buildings"][i]["npcs"][j]["image_path"] = img_path
					
	for i in range(zone.npcs.size()):
		var npc = zone.npcs[i]
		if npc.image_texture:
			var img_path = get_npc_image_path(world_id, npc.name)
			var err = npc.image_texture.get_image().save_png(img_path)
			if err == OK:
				dict["npcs"][i]["image_path"] = img_path
				
	for i in range(zone.objects.size()):
		var obj = zone.objects[i]
		if obj.image_texture:
			var img_path = IMAGE_DIR + "world_" + world_id + "_obj_" + obj.id + ".png"
			var err = obj.image_texture.get_image().save_png(img_path)
			if err == OK:
				dict["objects"][i]["image_path"] = img_path
	
	if zone.atlas_texture:
		var img_path = ATLAS_DIR + "world_" + world_id + "_zone_" + zone.zone_id + "_atlas.png"
		var err = zone.atlas_texture.get_image().save_png(img_path)
		if err == OK:
			dict["atlas_path"] = img_path
		else:
			print("Error saving atlas to ", img_path)
			
	var file_path = ZONES_DIR + "world_" + world_id + "_zone_" + zone.zone_id + ".json"
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(dict, "\t"))
		file.close()

func load_zone_data(zone_id: String, world_id: String) -> ZoneGenerationData:
	var file_path = ZONES_DIR + "world_" + world_id + "_zone_" + zone_id + ".json"
	if not FileAccess.file_exists(file_path):
		return null
		
	var file = FileAccess.open(file_path, FileAccess.READ)
	var json_string = file.get_as_text()
	file.close()
	
	var json = JSON.new()
	if json.parse(json_string) == OK:
		var data = json.data
		var z = ZoneGenerationData.new()
		z.zone_id = data.get("zone_id", "")
		z.tile_dictionary = data.get("tile_dictionary", {})
		z.grid = data.get("grid", [])
		
		var parsed_npcs: Array[NpcData] = []
		for n_dict in data.get("npcs", []):
			var n = NpcData.new()
			n.id = n_dict.get("id", "")
			n.name = n_dict.get("name", "")
			n.description = n_dict.get("description", "")
			n.dialog = n_dict.get("dialog", "")
			n.goals = n_dict.get("goals", "")
			n.relationships = n_dict.get("relationships", "")
			n.story_relevance = n_dict.get("story_relevance", "")
			n.movement_type = n_dict.get("movement_type", "static")
			n.wander_radius = n_dict.get("wander_radius", 0)
			n.x = n_dict.get("x", 0)
			n.y = n_dict.get("y", 0)
			n.image_prompt = n_dict.get("image_prompt", "")
			
			if n_dict.has("image_path"):
				var img_path = n_dict["image_path"]
				if FileAccess.file_exists(img_path):
					var img = Image.new()
					if img.load(img_path) == OK:
						n.image_texture = ImageTexture.create_from_image(img)
						
			parsed_npcs.append(n)
		z.npcs = parsed_npcs
		
		z.transitions = data.get("transitions", [])
		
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
			b.interior_zone_id = bd.get("interior_zone_id", "")
			
			var b_npcs: Array[NpcData] = []
			for n_dict in bd.get("npcs", []):
				var n = NpcData.new()
				n.id = n_dict.get("id", "")
				n.name = n_dict.get("name", "")
				n.description = n_dict.get("description", "")
				n.dialog = n_dict.get("dialog", "")
				n.goals = n_dict.get("goals", "")
				n.relationships = n_dict.get("relationships", "")
				n.story_relevance = n_dict.get("story_relevance", "")
				n.movement_type = n_dict.get("movement_type", "static")
				n.wander_radius = n_dict.get("wander_radius", 0)
				n.x = n_dict.get("x", 0)
				n.y = n_dict.get("y", 0)
				n.image_prompt = n_dict.get("image_prompt", "")
				
				if n_dict.has("image_path"):
					var img_path = n_dict["image_path"]
					if FileAccess.file_exists(img_path):
						var img = Image.new()
						if img.load(img_path) == OK:
							n.image_texture = ImageTexture.create_from_image(img)
							
				b_npcs.append(n)
			b.npcs = b_npcs
			
			if bd.has("image_path"):
				var img_path = bd["image_path"]
				if FileAccess.file_exists(img_path):
					var img = Image.new()
					if img.load(img_path) == OK:
						b.image_texture = ImageTexture.create_from_image(img)
			b_list.append(b)
		z.buildings = b_list
		
		# Parse objects
		var o_list: Array[ObjectData] = []
		for o_dict in data.get("objects", []):
			var o = ObjectData.new()
			o.id = o_dict.get("id", "")
			o.name = o_dict.get("name", "")
			o.description = o_dict.get("description", "")
			o.interaction_prompt = o_dict.get("interaction_prompt", "")
			o.x = o_dict.get("x", 0)
			o.y = o_dict.get("y", 0)
			o.image_prompt = o_dict.get("image_prompt", "")
			if o_dict.has("image_path"):
				var img_path = o_dict["image_path"]
				if FileAccess.file_exists(img_path):
					var img = Image.new()
					if img.load(img_path) == OK:
						o.image_texture = ImageTexture.create_from_image(img)
			o_list.append(o)
		z.objects = o_list
		
		if data.has("atlas_path"):
			var img_path = data["atlas_path"]
			if FileAccess.file_exists(img_path):
				var img = Image.new()
				if img.load(img_path) == OK:
					z.atlas_texture = ImageTexture.create_from_image(img)
					
		return z
		
	return null

func get_npc_image_path(world_id: String, npc_name: String) -> String:
	var safe_name = npc_name.to_lower().replace(" ", "_").replace("'", "").replace("\"", "").replace("/", "")
	return IMAGE_DIR + "world_" + world_id + "_npc_cache_" + safe_name + ".png"

func has_npc_image(world_id: String, npc_name: String) -> bool:
	return FileAccess.file_exists(get_npc_image_path(world_id, npc_name))

func load_npc_image(world_id: String, npc_name: String) -> ImageTexture:
	var path = get_npc_image_path(world_id, npc_name)
	if FileAccess.file_exists(path):
		var img = Image.new()
		if img.load(path) == OK:
			return ImageTexture.create_from_image(img)
	return null

# ---- Zone Overlay (per-save zone modifications) ----

func _ensure_overlay_dir(save_id: String) -> void:
	var overlay_path = ZONE_OVERLAYS_DIR + save_id + "/"
	var dir = DirAccess.open("user://")
	if not dir.dir_exists(ZONE_OVERLAYS_DIR):
		dir.make_dir(ZONE_OVERLAYS_DIR)
	if not dir.dir_exists(overlay_path):
		dir.make_dir(overlay_path)

func save_zone_overlay(overlay: ZoneOverlayData, save_id: String, world_id: String) -> void:
	_ensure_overlay_dir(save_id)
	var dict = overlay.to_dict()
	
	# Save images for overlay NPCs
	for i in range(overlay.added_npcs.size()):
		var npc = overlay.added_npcs[i]
		if npc.image_texture:
			var img_path = get_npc_image_path(world_id, npc.name)
			var err = npc.image_texture.get_image().save_png(img_path)
			if err == OK:
				dict["added_npcs"][i]["image_path"] = img_path
	
	# Save images for overlay objects
	for i in range(overlay.added_objects.size()):
		var obj = overlay.added_objects[i]
		if obj.image_texture:
			var img_path = IMAGE_DIR + "world_" + world_id + "_obj_" + obj.id + ".png"
			var err = obj.image_texture.get_image().save_png(img_path)
			if err == OK:
				dict["added_objects"][i]["image_path"] = img_path
	
	# Save images for overlay buildings
	for i in range(overlay.added_buildings.size()):
		var b = overlay.added_buildings[i]
		if b.image_texture:
			var img_path = IMAGE_DIR + "world_" + world_id + "_zone_" + overlay.zone_id + "_overlay_building_" + b.id + ".png"
			var err = b.image_texture.get_image().save_png(img_path)
			if err == OK:
				dict["added_buildings"][i]["image_path"] = img_path
	
	var file_path = ZONE_OVERLAYS_DIR + save_id + "/zone_" + overlay.zone_id + ".json"
	var file = FileAccess.open(file_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(dict, "\t"))
		file.close()
		print("[AssetManager] Saved zone overlay for zone: ", overlay.zone_id, " save: ", save_id)

func load_zone_overlay(zone_id: String, save_id: String, _world_id: String) -> ZoneOverlayData:
	var file_path = ZONE_OVERLAYS_DIR + save_id + "/zone_" + zone_id + ".json"
	if not FileAccess.file_exists(file_path):
		return null
	
	var file = FileAccess.open(file_path, FileAccess.READ)
	var json_string = file.get_as_text()
	file.close()
	
	var json = JSON.new()
	if json.parse(json_string) == OK:
		var data = json.data
		var overlay = ZoneOverlayData.new()
		overlay.zone_id = data.get("zone_id", "")
		
		# Parse added NPCs
		var npcs: Array[NpcData] = []
		for n_dict in data.get("added_npcs", []):
			var n = _parse_npc_dict(n_dict)
			npcs.append(n)
		overlay.added_npcs = npcs
		
		# Parse added objects
		var objects: Array[ObjectData] = []
		for o_dict in data.get("added_objects", []):
			var o = ObjectData.new()
			o.id = o_dict.get("id", "")
			o.name = o_dict.get("name", "")
			o.description = o_dict.get("description", "")
			o.interaction_prompt = o_dict.get("interaction_prompt", "")
			o.x = o_dict.get("x", 0)
			o.y = o_dict.get("y", 0)
			o.image_prompt = o_dict.get("image_prompt", "")
			if o_dict.has("image_path"):
				var img_path = o_dict["image_path"]
				if FileAccess.file_exists(img_path):
					var img = Image.new()
					if img.load(img_path) == OK:
						o.image_texture = ImageTexture.create_from_image(img)
			objects.append(o)
		overlay.added_objects = objects
		
		# Parse added buildings
		var buildings: Array[BuildingData] = []
		for bd in data.get("added_buildings", []):
			var b = BuildingData.new()
			b.id = bd.get("id", "")
			b.name = bd.get("name", "")
			b.width_tiles = bd.get("width_tiles", 3)
			b.height_tiles = bd.get("height_tiles", 3)
			b.grid_x = bd.get("grid_x", 0)
			b.grid_y = bd.get("grid_y", 0)
			b.entrance_dir = bd.get("entrance_dir", "bottom")
			b.image_prompt = bd.get("image_prompt", "")
			b.interior_zone_id = bd.get("interior_zone_id", "")
			if bd.has("image_path"):
				var img_path = bd["image_path"]
				if FileAccess.file_exists(img_path):
					var img = Image.new()
					if img.load(img_path) == OK:
						b.image_texture = ImageTexture.create_from_image(img)
			buildings.append(b)
		overlay.added_buildings = buildings
		
		return overlay
	return null

# Helper to parse a single NPC dict (reusable for both zone data and overlays)
func _parse_npc_dict(n_dict: Dictionary) -> NpcData:
	var n = NpcData.new()
	n.id = n_dict.get("id", "")
	n.name = n_dict.get("name", "")
	n.description = n_dict.get("description", "")
	n.dialog = n_dict.get("dialog", "")
	n.goals = n_dict.get("goals", "")
	n.relationships = n_dict.get("relationships", "")
	n.story_relevance = n_dict.get("story_relevance", "")
	n.movement_type = n_dict.get("movement_type", "static")
	n.wander_radius = n_dict.get("wander_radius", 0)
	n.x = n_dict.get("x", 0)
	n.y = n_dict.get("y", 0)
	n.image_prompt = n_dict.get("image_prompt", "")
	if n_dict.has("image_path"):
		var img_path = n_dict["image_path"]
		if FileAccess.file_exists(img_path):
			var img = Image.new()
			if img.load(img_path) == OK:
				n.image_texture = ImageTexture.create_from_image(img)
	return n

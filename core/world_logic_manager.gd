extends Node

var llm_client: LLMClient
var evaluation_in_progress = false
var queued_events: Array[String] = []

func _ready():
	EventBus.on_game_event.connect(_on_game_event)
	
	llm_client = LLMClient.new()
	llm_client.current_purpose = LLMClient.Purpose.GAME_LOGIC
	add_child(llm_client)
	llm_client.generation_completed.connect(_on_llm_completed)
	llm_client.generation_failed.connect(_on_llm_failed)
	
func _on_game_event(event_desc: String, context: Dictionary):
	print("[WorldLogicManager] Received Game Event: ", event_desc)
	queued_events.append(event_desc)
	
	_trigger_evaluation()

func _trigger_evaluation():
	if evaluation_in_progress or queued_events.is_empty():
		return
		
	if not GameManager.current_save or not GameManager.current_world:
		return
		
	evaluation_in_progress = true
	var events_to_process = "\n".join(queued_events)
	queued_events.clear()
	
	var world_state = GameManager.current_save.dynamic_state
	var current_zone_id = GameManager.current_save.current_region_id
	
	# Gather current zone context for the LLM
	var zone_context = _build_zone_context(current_zone_id)
	
	# Build narrative context
	var current_zone: RegionData = null
	var next_zone: RegionData = null
	for z in GameManager.current_world.zones:
		if z.id == current_zone_id:
			current_zone = z
			break

	if current_zone:
		next_zone = _find_next_zone(current_zone)

	var prompt = "You are the AI Game Master for a Pokemon-style RPG. Your role is to dynamically alter the game world to progress quests and create a compelling experience.\n\n"

	# World narrative context
	prompt += "=== WORLD NARRATIVE ===\n"
	prompt += "World: " + GameManager.current_world.name + "\n"
	prompt += "Plot Summary: " + GameManager.current_world.plot_summary + "\n"
	prompt += "Track A (Personal Quest): " + GameManager.current_world.track_a_personal_quest + "\n"
	prompt += "Track B (Disruptor): " + GameManager.current_world.track_b_disruptor + "\n"
	prompt += "Convergence Point: " + GameManager.current_world.convergence_point + "\n"
	prompt += "Resolution: " + GameManager.current_world.resolution + "\n\n"

	# Current zone narrative
	prompt += "=== CURRENT ZONE ===\n"
	prompt += "Zone: " + current_zone_id + "\n"
	if current_zone:
		prompt += "Name: " + current_zone.name + "\n"
		prompt += "Narrative Purpose: " + current_zone.narrative_purpose + "\n"
		prompt += "Apex Objective: " + current_zone.apex_objective + "\n"
		prompt += "Validation Token: " + current_zone.validation_token + "\n"
		if not current_zone.narrative_block.is_empty():
			prompt += "NARRATIVE BLOCK (what should happen in this zone):\n" + current_zone.narrative_block + "\n"
	prompt += "\n"

	# Next zone narrative (for guiding progression)
	if next_zone:
		prompt += "=== NEXT ZONE ===\n"
		prompt += "Zone ID: " + next_zone.id + "\n"
		prompt += "Name: " + next_zone.name + "\n"
		prompt += "Narrative Purpose: " + next_zone.narrative_purpose + "\n"
		if not next_zone.narrative_block.is_empty():
			prompt += "NARRATIVE BLOCK (what will happen there):\n" + next_zone.narrative_block + "\n"
		prompt += "\n"

	prompt += "=== GAME STATE ===\n"
	prompt += "Current World State (JSON):\n" + JSON.stringify(world_state) + "\n\n"
	prompt += "Active Quests: " + JSON.stringify(GameManager.current_save.active_quests) + "\n"
	prompt += "Completed Quests: " + JSON.stringify(GameManager.current_save.completed_quests) + "\n\n"
	prompt += "Player Party Pokemon IDs: " + JSON.stringify(GameManager.current_save.party_pokemon_ids) + "\n"
	prompt += "Player Inventory: " + JSON.stringify(GameManager.current_save.inventory) + "\n\n"
	prompt += zone_context + "\n\n"
	prompt += "Recent Events: " + events_to_process + "\n\n"

	prompt += "INSTRUCTIONS:\n"
	prompt += "Based on the recent events, current world state, and the zone's NARRATIVE BLOCK, decide what changes to make. "
	prompt += "Your primary job is to guide the player through the story described in the narrative blocks. Use the narrative block as your script — make it come alive through quests, NPCs, objects, and events.\n\n"

	prompt += "QUEST MANAGEMENT RULES (CRITICAL):\n"
	prompt += "- The player MUST always have at least one main quest (is_main_quest=true) active at all times.\n"
	prompt += "- When completing a main quest, you MUST simultaneously create a new main quest that advances the story to the next plot point in the narrative block.\n"
	prompt += "- Side quests (is_main_quest=false) are optional and can be completed freely, but they should never replace the main quest.\n"
	prompt += "- Follow the narrative block's plot points in order. Each main quest should correspond to the next story beat.\n"
	prompt += "- When all plot points in the current zone's narrative block are complete, create a main quest that guides the player to the next zone"
	if next_zone:
		prompt += " (" + next_zone.name + ", zone_id: " + next_zone.id + ")"
	prompt += ".\n\n"

	prompt += "You MUST use the available tools to ensure the game world supports quest progression. For example:\n"
	prompt += "- If a quest requires the player to talk to a specific NPC, make sure that NPC exists in the appropriate zone. If not, use 'create_npc' to add them.\n"
	prompt += "- If a quest involves interacting with an object (terminal, switch, item on the ground), use 'create_object' to place it in the zone.\n"
	prompt += "- If the player needs to reach a new building, use 'create_building' to add it.\n"
	prompt += "- If a quest involves battling a trainer or wild pokemon, use 'start_pokemon_battle'.\n"
	prompt += "- If the player should receive an item as a reward or quest progression, use 'give_item'.\n"
	prompt += "- If the player needs to travel to a different zone, use 'teleport_player'.\n\n"
	prompt += "IMPORTANT: Check the existing entities in the current zone context before creating duplicates. Only create new entities when they don't already exist.\n"
	prompt += "PLACEMENT RULES: When using create_npc, create_object, or create_building, you MUST place them on walkable tiles (not solid/wall tiles). Refer to the zone tilemap grid provided in the zone context. Tiles marked as solid (S) are walls or obstacles — only place entities on walkable (.) tiles. Stay within the grid bounds.\n\n"

	prompt += "AVAILABLE ACTIONS (use the exact type string in the actions array):\n"
	prompt += "- 'show_starter_selection': Show the starter Pokemon selection screen. Use ONLY when the player has completed a quest about getting their first Pokemon AND their party is empty.\n"
	prompt += "- 'create_npc': Create a new NPC in the current zone. Params: name (string), description (string), dialog (string), x (int, grid coord), y (int, grid coord), image_prompt (string, visual description for pixel art generation), goals (string), story_relevance (string), movement_type (string: 'static', 'wander', or 'spin'), wander_radius (int, in tiles, only if movement_type='wander').\n"
	prompt += "- 'create_object': Create an interactable object in the current zone. Params: name (string), description (string), interaction_prompt (string, hint text), x (int, grid coord), y (int, grid coord), image_prompt (string, visual description for pixel art generation).\n"
	prompt += "- 'create_building': Create a new building in the current zone. Params: name (string), x (int, grid coord), y (int, grid coord), width_tiles (int), height_tiles (int), entrance_dir (string: 'top', 'bottom', 'left', 'right'), image_prompt (string, visual description for pixel art generation).\n"
	prompt += "- 'start_pokemon_battle': Start a pokemon battle. Params: pokemon_id (string, ID of a wild pokemon to fight) OR trainer_name (string) + trainer_pokemon_ids (array of string pokemon IDs for a trainer battle).\n"
	prompt += "- 'give_item': Give an item to the player. Params: item_id (string), item_name (string), quantity (int).\n"
	prompt += "- 'teleport_player': Teleport the player to a specific zone. Params: zone_id (string), x (int, grid coord), y (int, grid coord).\n\n"

	prompt += "Only include actions when conditions are clearly met. Do not repeat actions that have already been triggered.\n"
	prompt += "Return state_updates, new quests, completed quest IDs, an optional notification, and the actions array.\n"
	
	var schema = {
		"type": "object",
		"properties": {
			"state_updates": {
				"type": "object",
				"description": "Any key-value pairs in the world state that should be updated due to this event."
			},
			"new_quests": {
				"type": "array",
				"description": "New quests to add. IMPORTANT: There must always be at least one main quest active. When completing a main quest, always include a new main quest here.",
				"items": {
					"type": "object",
					"properties": {
						"id": {"type": "string"},
						"title": {"type": "string"},
						"description": {"type": "string"},
						"is_main_quest": {"type": "boolean", "description": "true if this is a main story quest that advances the narrative, false if it is an optional side quest."}
					}
				}
			},
			"completed_quest_ids": {
				"type": "array",
				"description": "Array of quest IDs that the player just completed.",
				"items": {"type": "string"}
			},
			"notification": {
				"type": "string",
				"description": "Optional toast notification to show the player (e.g. 'Quest Updated', 'Received Item'). Leave blank if not needed."
			},
			"actions": {
				"type": "array",
				"description": "List of game actions to trigger. Use available action types to alter the world and progress quests.",
				"items": {
					"type": "object",
					"properties": {
						"type": {"type": "string", "description": "The action type: 'show_starter_selection', 'create_npc', 'create_object', 'create_building', 'start_pokemon_battle', 'give_item', 'teleport_player'"},
						"params": {"type": "object", "description": "Parameters for the action."}
					},
					"required": ["type"]
				}
			}
		}
	}
	
	print("[WorldLogicManager] Requesting state evaluation from LLM...")
	llm_client.generate_json(prompt, schema)

func _build_zone_context(zone_id: String) -> String:
	var context = ""
	
	# Get region data
	for z in GameManager.current_world.zones:
		if z.id == zone_id:
			context += "Zone Name: " + z.name + "\n"
			context += "Zone Description: " + z.description + "\n"
			break
	
	# Get zone generation data (existing NPCs, buildings, objects)
	var zone_data = AssetManager.load_zone_data(zone_id, GameManager.current_world.id)
	if zone_data:
		# Tilemap grid context
		if not zone_data.grid.is_empty():
			var grid = zone_data.grid
			context += "Grid Size: " + str(grid[0].size()) + "x" + str(grid.size()) + " tiles\n"
			
			# Build tile legend showing which IDs are solid vs walkable
			var solid_ids = []
			var walkable_ids = []
			for key in zone_data.tile_dictionary.keys():
				var tile_info = zone_data.tile_dictionary[key]
				var tile_name = tile_info.get("name", key)
				var is_solid = tile_info.get("is_solid", false)
				if typeof(is_solid) == TYPE_STRING:
					is_solid = (is_solid.to_lower() == "true")
				if is_solid:
					solid_ids.append(str(key) + "=" + tile_name)
				else:
					walkable_ids.append(str(key) + "=" + tile_name)
			
			context += "Walkable tiles: " + ", ".join(walkable_ids) + "\n"
			if not solid_ids.is_empty():
				context += "Solid/wall tiles: " + ", ".join(solid_ids) + "\n"
			
			# Compact grid visualization: S=solid, .=walkable
			context += "Tilemap grid (S=solid, .=walkable):\n"
			# Build a set of solid tile IDs for quick lookup
			var solid_set = {}
			for key in zone_data.tile_dictionary.keys():
				var tile_info = zone_data.tile_dictionary[key]
				var is_solid = tile_info.get("is_solid", false)
				if typeof(is_solid) == TYPE_STRING:
					is_solid = (is_solid.to_lower() == "true")
				if is_solid:
					solid_set[str(key)] = true
			
			for y in range(grid.size()):
				var row_str = ""
				var row = grid[y]
				for x in range(row.size()):
					var cell_id = str(int(row[x]))
					if solid_set.has(cell_id):
						row_str += "S"
					else:
						row_str += "."
				context += row_str + "\n"
			context += "\n"
		if not zone_data.npcs.is_empty():
			context += "Existing NPCs in zone: "
			var npc_names = []
			for n in zone_data.npcs:
				npc_names.append(n.name + " (id:" + n.id + " at " + str(n.x) + "," + str(n.y) + ")")
			context += ", ".join(npc_names) + "\n"
		
		if not zone_data.objects.is_empty():
			context += "Existing objects in zone: "
			var obj_names = []
			for o in zone_data.objects:
				obj_names.append(o.name + " (id:" + o.id + " at " + str(o.x) + "," + str(o.y) + ")")
			context += ", ".join(obj_names) + "\n"
		
		if not zone_data.buildings.is_empty():
			context += "Existing buildings in zone: "
			var b_names = []
			for b in zone_data.buildings:
				b_names.append(b.name + " (id:" + b.id + " at " + str(b.grid_x) + "," + str(b.grid_y) + ")")
			context += ", ".join(b_names) + "\n"
	
	# Include overlay data too
	var overlay = AssetManager.load_zone_overlay(zone_id, GameManager.current_save.save_id, GameManager.current_world.id)
	if overlay:
		if not overlay.added_npcs.is_empty():
			context += "Save-specific NPCs: "
			var npc_names = []
			for n in overlay.added_npcs:
				npc_names.append(n.name + " (id:" + n.id + ")")
			context += ", ".join(npc_names) + "\n"
		
		if not overlay.added_objects.is_empty():
			context += "Save-specific objects: "
			var obj_names = []
			for o in overlay.added_objects:
				obj_names.append(o.name + " (id:" + o.id + ")")
			context += ", ".join(obj_names) + "\n"
		
		if not overlay.added_buildings.is_empty():
			context += "Save-specific buildings: "
			var b_names = []
			for b in overlay.added_buildings:
				b_names.append(b.name + " (id:" + b.id + ")")
			context += ", ".join(b_names) + "\n"
	
	if context == "":
		context = "(No zone context available)"
	
	return context

func _find_next_zone(current_zone: RegionData) -> RegionData:
	# Find the next zone by looking at connected_regions
	# Prefer a connected zone the player hasn't visited yet (no completed quests referencing it)
	var zones = GameManager.current_world.zones
	var zone_index = -1
	for i in range(zones.size()):
		if zones[i].id == current_zone.id:
			zone_index = i
			break

	# First try: connected regions in order
	for cid in current_zone.connected_regions:
		for z in zones:
			if z.id == cid:
				return z

	# Fallback: next zone in array order
	if zone_index >= 0 and zone_index + 1 < zones.size():
		return zones[zone_index + 1]

	return null

func _on_llm_completed(response: Dictionary):
	print("[WorldLogicManager] Evaluation completed!")
	if response.has("state_updates") and typeof(response.state_updates) == TYPE_DICTIONARY:
		var updates = response.state_updates
		for key in updates.keys():
			GameManager.current_save.dynamic_state[key] = updates[key]
			print("[WorldLogicManager] State updated: ", key, " = ", updates[key])
			
	var quests_changed = false
			
	if response.has("completed_quest_ids") and typeof(response.completed_quest_ids) == TYPE_ARRAY:
		for q_id in response.completed_quest_ids:
			var idx_to_remove = -1
			for i in range(GameManager.current_save.active_quests.size()):
				var q = GameManager.current_save.active_quests[i]
				if q.has("id") and q["id"] == str(q_id):
					idx_to_remove = i
					GameManager.current_save.completed_quests.append(q)
					quests_changed = true
					break
			if idx_to_remove != -1:
				GameManager.current_save.active_quests.remove_at(idx_to_remove)
				print("[WorldLogicManager] Quest Completed: ", q_id)
				
	if response.has("new_quests") and typeof(response.new_quests) == TYPE_ARRAY:
		for q in response.new_quests:
			if typeof(q) == TYPE_DICTIONARY and q.has("id") and q.has("title"):
				GameManager.current_save.active_quests.append(q)
				print("[WorldLogicManager] New Quest Added: ", q["title"])
				quests_changed = true
				
	AssetManager.save_player_data(GameManager.current_save)
	
	if quests_changed:
		EventBus.on_quests_updated.emit()
			
	if response.has("notification") and typeof(response.notification) == TYPE_STRING:
		var notif = response.notification
		if not notif.is_empty():
			print("[WorldLogicManager] NOTIFICATION: ", notif)
	
	# Dispatch actions
	if response.has("actions") and typeof(response.actions) == TYPE_ARRAY:
		for action in response.actions:
			if typeof(action) == TYPE_DICTIONARY and action.has("type"):
				var action_type = str(action.type)
				var params = action.get("params", {}) if action.has("params") else {}
				if typeof(params) != TYPE_DICTIONARY:
					params = {}
				print("[WorldLogicManager] Dispatching action: ", action_type, " params: ", params)
				EventBus.on_world_action.emit(action_type, params)
	
	evaluation_in_progress = false
	_trigger_evaluation() # Process any events that queued up during generation

func _on_llm_failed(err: String):
	print("[WorldLogicManager] Evaluation failed: ", err)
	evaluation_in_progress = false
	_trigger_evaluation()

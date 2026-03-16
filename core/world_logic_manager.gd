extends Node

enum EvalPhase { NONE, QUEST_UPDATE, WORLD_ACTIONS }

var llm_client: LLMClient
var evaluation_in_progress = false
var queued_events: Array[String] = []
var _current_phase: EvalPhase = EvalPhase.NONE
var _current_events_text: String = ""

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
	_current_events_text = "\n".join(queued_events)
	queued_events.clear()

	_start_quest_evaluation()

# ============================================================
# PHASE 1: Quest Log Evaluation
# Focused entirely on quest management — completing, creating,
# and maintaining at least one active main quest.
# ============================================================
func _start_quest_evaluation():
	_current_phase = EvalPhase.QUEST_UPDATE

	var current_zone_id = GameManager.current_save.current_region_id

	var current_zone: RegionData = null
	var next_zone: RegionData = null
	for z in GameManager.current_world.zones:
		if z.id == current_zone_id:
			current_zone = z
			break
	if current_zone:
		next_zone = _find_next_zone(current_zone)

	var prompt = "You are the Quest Director for a Pokemon-style RPG. Your ONLY job in this request is to manage the quest log. Do NOT create NPCs, objects, buildings, or trigger battles — that will be handled in a separate step.\n\n"

	prompt += _build_narrative_context(current_zone_id, current_zone, next_zone)

	prompt += "=== GAME STATE ===\n"
	prompt += "Current World State (JSON):\n" + JSON.stringify(GameManager.current_save.dynamic_state) + "\n\n"
	prompt += "Active Quests: " + JSON.stringify(GameManager.current_save.active_quests) + "\n"
	prompt += "Completed Quests: " + JSON.stringify(GameManager.current_save.completed_quests) + "\n\n"
	prompt += "Player Party Pokemon IDs: " + JSON.stringify(GameManager.current_save.party_pokemon_ids) + "\n"
	prompt += "Player Inventory: " + JSON.stringify(GameManager.current_save.inventory) + "\n\n"
	prompt += "Recent Events: " + _current_events_text + "\n\n"

	prompt += "QUEST MANAGEMENT RULES (CRITICAL — read every rule carefully):\n"
	prompt += "- The player MUST always have at least one main quest (is_main_quest=true) active at ALL times. There is no exception to this rule.\n"
	prompt += "- If the player currently has zero main quests, you MUST create one now.\n"
	prompt += "- When completing a main quest, you MUST simultaneously create a new main quest that advances the story to the next plot point.\n"
	prompt += "- Side quests (is_main_quest=false) are optional and supplement the main quest, they should never replace it.\n"
	prompt += "- Follow the narrative block's plot points in order. Each main quest should correspond to the next story beat.\n"
	prompt += "- Quest descriptions MUST be actionable. They must clearly tell the player WHAT to do and WHERE to go. Bad: 'Continue the adventure'. Good: 'Talk to Professor Elm in Starfall Town to receive your first Pokemon.'\n"
	prompt += "- When all plot points in the current zone's narrative block are complete, create a main quest that guides the player to the next zone"
	if next_zone:
		prompt += " (" + next_zone.name + ", zone_id: " + next_zone.id + ")"
	prompt += ".\n"
	prompt += "- Do NOT complete quests that the player hasn't actually fulfilled based on the recent events.\n\n"

	prompt += "CRITICAL JSON RULES:\n"
	prompt += "- Output ONLY valid JSON. No reasoning, no commentary, no thinking — just the JSON object.\n"
	prompt += "- Every string value must be clean, final text. Do NOT include internal reasoning, notes-to-self, crossed-out text, or 'wait, actually...' corrections inside any JSON field.\n"
	prompt += "- Quest titles must be short and clean (e.g. 'Find the Elder').\n"
	prompt += "- Every quest MUST have a non-empty description. The description must be a clear sentence telling the player exactly what to do and where to go. NEVER leave the description empty or blank.\n\n"

	prompt += "Return ONLY quest-related data: state_updates, new_quests, completed_quest_ids, and an optional notification.\n"

	var schema = {
		"type": "object",
		"properties": {
			"state_updates": {
				"type": "object",
				"description": "Key-value pairs in the world state to update due to quest progression."
			},
			"new_quests": {
				"type": "array",
				"description": "New quests to add. CRITICAL: There must ALWAYS be at least one main quest active after this update.",
				"items": {
					"type": "object",
					"properties": {
						"id": {"type": "string", "description": "A short snake_case quest ID like 'find_the_elder' or 'get_first_pokemon'."},
						"title": {"type": "string", "description": "A short, clean quest title (3-6 words). No reasoning or commentary."},
						"description": {"type": "string", "minLength": 10, "description": "REQUIRED. One clear sentence telling the player what to do and where to go. Must not be empty. Example: 'Travel to the Starfall Lab and speak with Professor Elm to choose your starter Pokemon.'"},
						"is_main_quest": {"type": "boolean", "description": "true if this is a main story quest, false for optional side quests."}
					},
					"required": ["id", "title", "description", "is_main_quest"]
				}
			},
			"completed_quest_ids": {
				"type": "array",
				"description": "Quest IDs the player just completed based on the recent events.",
				"items": {"type": "string"}
			},
			"notification": {
				"type": "string",
				"description": "Optional toast notification (e.g. 'Quest Updated!'). Leave blank if not needed."
			}
		}
	}

	print("[WorldLogicManager] Phase 1: Requesting quest evaluation from LLM...")
	llm_client.generate_json(prompt, schema)

# ============================================================
# PHASE 2: World Actions
# After quests are updated, evaluate what world changes are
# needed to support the current quests (NPCs, objects, etc.)
# ============================================================
func _start_world_actions_evaluation():
	_current_phase = EvalPhase.WORLD_ACTIONS

	var current_zone_id = GameManager.current_save.current_region_id
	var zone_context = _build_zone_context(current_zone_id)

	var current_zone: RegionData = null
	for z in GameManager.current_world.zones:
		if z.id == current_zone_id:
			current_zone = z
			break

	var prompt = "You are the AI Game Master for a Pokemon-style RPG. The quest log has already been updated. Your job now is to make world changes (create NPCs, objects, buildings, trigger battles, give items, teleport) to support the current active quests.\n\n"

	prompt += _build_narrative_context(current_zone_id, current_zone, null)

	prompt += "=== GAME STATE ===\n"
	prompt += "Active Quests: " + JSON.stringify(GameManager.current_save.active_quests) + "\n"
	prompt += "Completed Quests: " + JSON.stringify(GameManager.current_save.completed_quests) + "\n\n"
	prompt += "Player Party Pokemon IDs: " + JSON.stringify(GameManager.current_save.party_pokemon_ids) + "\n"
	prompt += "Player Inventory: " + JSON.stringify(GameManager.current_save.inventory) + "\n\n"
	prompt += zone_context + "\n\n"
	prompt += "Recent Events: " + _current_events_text + "\n\n"

	prompt += "INSTRUCTIONS:\n"
	prompt += "Based on the active quests and recent events, create any world entities needed to support quest progression:\n"
	prompt += "- If a quest requires the player to talk to a specific NPC, make sure that NPC exists. If not, use 'create_npc' to add them.\n"
	prompt += "- If a quest involves interacting with an object, use 'create_object' to place it.\n"
	prompt += "- If the player needs a new building, use 'create_building'.\n"
	prompt += "- If a quest involves a battle, use 'start_pokemon_battle'.\n"
	prompt += "- If the player should receive an item, use 'give_item'.\n"
	prompt += "- If the player needs to travel to a different zone, use 'teleport_player'.\n\n"
	prompt += "IMPORTANT: Check the existing entities in the zone context before creating duplicates. Only create new entities when they don't already exist.\n"
	prompt += "PLACEMENT RULES: When using create_npc, create_object, or create_building, you MUST place them on walkable tiles (not solid/wall tiles). Refer to the zone tilemap grid. Tiles marked as solid (S) are walls — only place entities on walkable (.) tiles. Stay within grid bounds.\n\n"

	prompt += "AVAILABLE ACTIONS (use the exact type string in the actions array):\n"
	prompt += "- 'show_starter_selection': Show the starter Pokemon selection screen. Use ONLY when the player has completed a quest about getting their first Pokemon AND their party is empty.\n"
	prompt += "- 'create_npc': Create a new NPC in the current zone. Params: name (string), description (string), dialog (string), x (int, grid coord), y (int, grid coord), image_prompt (string, visual description for pixel art generation), goals (string), story_relevance (string), movement_type (string: 'static', 'wander', or 'spin'), wander_radius (int, in tiles, only if movement_type='wander').\n"
	prompt += "- 'create_object': Create an interactable object in the current zone. Params: name (string), description (string), interaction_prompt (string, hint text), x (int, grid coord), y (int, grid coord), image_prompt (string, visual description for pixel art generation).\n"
	prompt += "- 'create_building': Create a new building in the current zone. Params: name (string), x (int, grid coord), y (int, grid coord), width_tiles (int), height_tiles (int), entrance_dir (string: 'top', 'bottom', 'left', 'right'), image_prompt (string, visual description for pixel art generation).\n"
	prompt += "- 'start_pokemon_battle': Start a pokemon battle. Params: pokemon_id (string, ID of a wild pokemon to fight) OR trainer_name (string) + trainer_pokemon_ids (array of string pokemon IDs for a trainer battle).\n"
	prompt += "- 'give_item': Give an item to the player. Params: item_id (string), item_name (string), quantity (int).\n"
	prompt += "- 'teleport_player': Teleport the player to a specific zone. Params: zone_id (string), x (int, grid coord), y (int, grid coord).\n\n"

	prompt += "Only include actions when conditions are clearly met. Do not repeat actions that have already been triggered.\n"
	prompt += "If no world changes are needed right now, return an empty actions array.\n\n"
	prompt += "CRITICAL JSON RULES:\n"
	prompt += "- Output ONLY valid JSON. No reasoning, no commentary, no thinking — just the JSON object.\n"
	prompt += "- Every string value must be clean, final text. Do NOT include internal reasoning, notes-to-self, crossed-out text, or corrections inside any JSON field.\n"

	var schema = {
		"type": "object",
		"properties": {
			"notification": {
				"type": "string",
				"description": "Optional toast notification. Leave blank if not needed."
			},
			"actions": {
				"type": "array",
				"description": "List of game actions to trigger.",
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

	print("[WorldLogicManager] Phase 2: Requesting world actions from LLM...")
	llm_client.generate_json(prompt, schema)

# Helper: builds the shared narrative context used by both phases
func _build_narrative_context(current_zone_id: String, current_zone: RegionData, next_zone: RegionData) -> String:
	var ctx = "=== CURRENT ZONE ===\n"
	ctx += "Zone ID: " + current_zone_id + "\n"
	if current_zone:
		ctx += "Name: " + current_zone.name + "\n"
		ctx += "Description: " + current_zone.description + "\n"
		ctx += "Narrative Purpose: " + current_zone.narrative_purpose + "\n"
		ctx += "Apex Objective: " + current_zone.apex_objective + "\n"
		ctx += "Validation Token: " + current_zone.validation_token + "\n"
		if not current_zone.narrative_block.is_empty():
			ctx += "NARRATIVE BLOCK (what should happen in this zone):\n" + current_zone.narrative_block + "\n"
	ctx += "\n"

	if next_zone:
		ctx += "=== NEXT ZONE (for zone transition quests only) ===\n"
		ctx += "Zone ID: " + next_zone.id + "\n"
		ctx += "Name: " + next_zone.name + "\n"
		ctx += "\n"

	return ctx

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
	match _current_phase:
		EvalPhase.QUEST_UPDATE:
			_process_quest_response(response)
		EvalPhase.WORLD_ACTIONS:
			_process_actions_response(response)
		_:
			print("[WorldLogicManager] Unexpected LLM response in phase: ", _current_phase)
			evaluation_in_progress = false

func _process_quest_response(response: Dictionary):
	print("[WorldLogicManager] Phase 1 (Quest Update) completed!")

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
				# Safety net: ensure description is never empty
				if not q.has("description") or str(q["description"]).strip_edges().is_empty():
					q["description"] = str(q["title"]) + "."
					print("[WorldLogicManager] WARNING: Quest '%s' had empty description, filled from title." % q["title"])
				GameManager.current_save.active_quests.append(q)
				print("[WorldLogicManager] New Quest Added: ", q["title"], " — ", q["description"])
				quests_changed = true

	# Safety net: if there are no main quests active, log a warning
	var has_main = false
	for q in GameManager.current_save.active_quests:
		if q.get("is_main_quest", false):
			has_main = true
			break
	if not has_main:
		print("[WorldLogicManager] WARNING: No main quest active after quest update! The actions phase may need to compensate.")

	AssetManager.save_player_data(GameManager.current_save)

	if quests_changed:
		EventBus.on_quests_updated.emit()

	if response.has("notification") and typeof(response.notification) == TYPE_STRING:
		var notif = response.notification
		if not notif.is_empty():
			print("[WorldLogicManager] NOTIFICATION: ", notif)

	# Now proceed to Phase 2: world actions
	_start_world_actions_evaluation()

func _process_actions_response(response: Dictionary):
	print("[WorldLogicManager] Phase 2 (World Actions) completed!")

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

	_current_phase = EvalPhase.NONE
	evaluation_in_progress = false
	_trigger_evaluation() # Process any events that queued up during the two phases

func _on_llm_failed(err: String):
	print("[WorldLogicManager] Evaluation failed (phase %s): %s" % [_current_phase, err])
	_current_phase = EvalPhase.NONE
	evaluation_in_progress = false
	_trigger_evaluation()

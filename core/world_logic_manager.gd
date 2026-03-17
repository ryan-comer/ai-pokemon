extends Node

var _quest_client: LLMClient
var _entity_client: LLMClient
var _event_client: LLMClient

var evaluation_in_progress = false
var queued_events: Array[String] = []
var _current_events_text: String = ""

# Parallel completion tracking
var _quest_complete: bool = false
var _entity_complete: bool = false
var _event_complete: bool = false

# Store responses until all complete
var _quest_response: Dictionary = {}
var _entity_response: Dictionary = {}
var _event_response: Dictionary = {}

func _ready():
	EventBus.on_game_event.connect(_on_game_event)
	_setup_clients()

func _setup_clients():
	_quest_client = LLMClient.new()
	_quest_client.name = "QuestLLMClient"
	_quest_client.current_purpose = LLMClient.Purpose.GAME_LOGIC
	add_child(_quest_client)
	_quest_client.generation_completed.connect(_on_quest_completed)
	_quest_client.generation_failed.connect(_on_llm_failed.bind("quest"))

	_entity_client = LLMClient.new()
	_entity_client.name = "EntityLLMClient"
	_entity_client.current_purpose = LLMClient.Purpose.GAME_LOGIC
	add_child(_entity_client)
	_entity_client.generation_completed.connect(_on_entity_completed)
	_entity_client.generation_failed.connect(_on_llm_failed.bind("entity"))

	_event_client = LLMClient.new()
	_event_client.name = "EventLLMClient"
	_event_client.current_purpose = LLMClient.Purpose.GAME_LOGIC
	add_child(_event_client)
	_event_client.generation_completed.connect(_on_event_completed)
	_event_client.generation_failed.connect(_on_llm_failed.bind("event"))

func _on_game_event(event_desc: String, _context: Dictionary):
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

	# Reset parallel state
	_quest_complete = false
	_entity_complete = false
	_event_complete = false
	_quest_response = {}
	_entity_response = {}
	_event_response = {}

	# Fire all three in parallel
	print("[WorldLogicManager] >>> Firing all 3 phases in parallel...")
	_start_quest_evaluation()
	print("[WorldLogicManager] >>> Quest phase fired.")
	_start_entity_evaluation()
	print("[WorldLogicManager] >>> Entity phase fired.")
	_start_event_evaluation()
	print("[WorldLogicManager] >>> Event phase fired. All 3 requests are now in flight.")

# ============================================================
# PHASE 1: Quest Objectives (parallel)
# Manages the quest log — complete quests, create new ones.
# Context: narrative info, quest state, recent events.
# ============================================================
func _start_quest_evaluation():
	var current_zone_id = GameManager.current_save.current_region_id

	var current_zone: RegionData = null
	var next_zone: RegionData = null
	for z in GameManager.current_world.zones:
		if z.id == current_zone_id:
			current_zone = z
			break
	if current_zone:
		next_zone = _find_next_zone(current_zone)

	var prompt = "You are the Quest Director for a Pokemon-style RPG. Your ONLY job is to manage the quest log. Do NOT create NPCs, objects, buildings, or trigger any game events — those are handled separately.\n\n"

	# Narrative context (quests need the story beats)
	prompt += _build_narrative_context(current_zone, next_zone)

	# Zone entities context (quests need to know what NPCs/objects exist)
	prompt += "=== ZONE ENTITIES ===\n"
	prompt += _build_zone_context(current_zone_id) + "\n\n"

	# Quest state
	prompt += "=== QUEST STATE ===\n"
	prompt += "Active Quests: " + JSON.stringify(GameManager.current_save.active_quests) + "\n"
	prompt += "Completed Quests: " + JSON.stringify(GameManager.current_save.completed_quests) + "\n\n"

	# World state for quest progression tracking
	prompt += "Dynamic World State: " + JSON.stringify(GameManager.current_save.dynamic_state) + "\n\n"

	prompt += "Recent Events:\n" + _current_events_text + "\n\n"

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
	prompt += "- Output ONLY the JSON object. No reasoning, no commentary, no extra whitespace, no newlines inside strings.\n"
	prompt += "- Every string value must be short, clean, final text. No internal reasoning or corrections.\n"
	prompt += "- Quest titles must be short (e.g. 'Find the Elder'). Descriptions must be one clear action sentence.\n"
	prompt += "- If no changes needed, return {\"state_updates\": {}, \"new_quests\": [], \"completed_quest_ids\": []}.\n\n"

	var schema = {
		"type": "OBJECT",
		"properties": {
			"state_updates": {
				"type": "OBJECT",
				"description": "Key-value pairs in the world state to update due to quest progression."
			},
			"new_quests": {
				"type": "ARRAY",
				"description": "New quests to add. There must ALWAYS be at least one main quest active after this update.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"id": {"type": "STRING", "description": "A short snake_case quest ID like 'find_the_elder'."},
						"title": {"type": "STRING", "description": "A short, clean quest title (3-6 words)."},
						"description": {"type": "STRING", "minLength": 10, "description": "REQUIRED. One clear sentence telling the player what to do and where to go."},
						"is_main_quest": {"type": "BOOLEAN", "description": "true if this is a main story quest, false for optional side quests."}
					},
					"required": ["id", "title", "description", "is_main_quest"]
				}
			},
			"completed_quest_ids": {
				"type": "ARRAY",
				"description": "Quest IDs the player just completed based on the recent events.",
				"items": {"type": "STRING"}
			},
			"notification": {
				"type": "STRING",
				"description": "Optional toast notification. Leave blank if not needed."
			}
		},
		"required": ["state_updates", "new_quests", "completed_quest_ids"]
	}

	print("[WorldLogicManager] Phase 1 (Quests): Sending request...")
	_quest_client.generate_json(prompt, schema)

# ============================================================
# PHASE 2: Entity Creation (parallel)
# Creates NPCs, objects, buildings in the current zone.
# Context: zone tilemap/entities, active quests, recent events.
# ============================================================
func _start_entity_evaluation():
	var current_zone_id = GameManager.current_save.current_region_id
	var zone_context = _build_zone_context(current_zone_id)

	var prompt = "You are an Entity Placement Director for a Pokemon-style RPG. Your ONLY job is to create NPCs, objects, and buildings in the current zone to support quest progression. Do NOT manage quests, trigger battles, give items, or teleport the player — those are handled separately.\n\n"

	# Zone spatial context (entities need the tilemap + existing entities)
	prompt += "=== ZONE CONTEXT ===\n"
	prompt += zone_context + "\n\n"

	# Active quests (entities need to know what quests require)
	prompt += "=== ACTIVE QUESTS ===\n"
	prompt += JSON.stringify(GameManager.current_save.active_quests) + "\n\n"

	prompt += "Recent Events:\n" + _current_events_text + "\n\n"

	prompt += "INSTRUCTIONS:\n"
	prompt += "Based on the active quests and recent events, create any entities needed for quest progression:\n"
	prompt += "- If a quest requires talking to a specific NPC and that NPC does NOT already exist in the zone, use 'create_npc'.\n"
	prompt += "- If a quest involves interacting with an object that does NOT already exist, use 'create_object'.\n"
	prompt += "- If a quest needs a building that does NOT already exist, use 'create_building'.\n\n"

	prompt += "DUPLICATE PREVENTION (CRITICAL):\n"
	prompt += "- BEFORE creating ANY entity, check ALL existing entity lists above (base zone NPCs, objects, buildings AND dynamically-added ones).\n"
	prompt += "- Match by NAME and STORY RELEVANCE, not just exact ID. If an NPC with the same name or matching story role already exists, do NOT create another one.\n"
	prompt += "- If the quest says 'Talk to Professor Elm' and Professor Elm already exists in the zone, return an empty actions array — he is already there.\n"
	prompt += "- When in doubt, do NOT create. Only create entities that are clearly missing.\n\n"
	prompt += "PLACEMENT RULES: You MUST place entities on walkable tiles (marked '.' in the grid). NEVER place on solid tiles (marked 'S'). Stay within grid bounds.\n\n"

	prompt += "ENTITY TYPES:\n"
	prompt += "- 'create_npc': Params: name (string), description (string), dialog (string — what the NPC says when talked to), x (int, grid col), y (int, grid row), image_prompt (string, visual description for pixel art), goals (string), story_relevance (string), movement_type (string: 'static', 'wander', or 'spin'), wander_radius (int, tiles, only if wander).\n"
	prompt += "- 'create_object': Params: name (string), description (string), interaction_prompt (string, hint text shown to player), x (int, grid col), y (int, grid row), image_prompt (string, visual description for pixel art).\n"
	prompt += "- 'create_building': Params: name (string), x (int, grid col), y (int, grid row), width_tiles (int), height_tiles (int), entrance_dir (string: 'top', 'bottom', 'left', 'right'), image_prompt (string, visual description for pixel art).\n\n"

	prompt += "If no new entities are needed right now, return an empty actions array.\n\n"

	prompt += "CRITICAL JSON RULES:\n"
	prompt += "- Output ONLY the JSON object. No reasoning, no commentary, no extra whitespace.\n"
	prompt += "- If no entities are needed, return {\"actions\": []}.\n"
	prompt += "- String values must be short and clean. No filler text.\n"

	var schema = {
		"type": "OBJECT",
		"properties": {
			"actions": {
				"type": "ARRAY",
				"description": "Entity creation actions. Empty array if none needed.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"type": {
							"type": "STRING",
							"enum": ["create_npc", "create_object", "create_building"],
							"description": "The entity type to create."
						},
						"name": {"type": "STRING", "description": "Entity display name."},
						"description": {"type": "STRING", "description": "Short entity description."},
						"x": {"type": "INTEGER", "description": "Grid column (must be on walkable tile)."},
						"y": {"type": "INTEGER", "description": "Grid row (must be on walkable tile)."},
						"image_prompt": {"type": "STRING", "description": "Visual description for pixel art generation."},
						"dialog": {"type": "STRING", "description": "NPC dialog when talked to (create_npc only)."},
						"goals": {"type": "STRING", "description": "NPC goals (create_npc only)."},
						"story_relevance": {"type": "STRING", "description": "NPC story relevance (create_npc only)."},
						"movement_type": {"type": "STRING", "enum": ["static", "wander", "spin"], "description": "NPC movement (create_npc only)."},
						"wander_radius": {"type": "INTEGER", "description": "Wander radius in tiles (create_npc, wander only)."},
						"interaction_prompt": {"type": "STRING", "description": "Hint text for player (create_object only)."},
						"width_tiles": {"type": "INTEGER", "description": "Building width (create_building only)."},
						"height_tiles": {"type": "INTEGER", "description": "Building height (create_building only)."},
						"entrance_dir": {"type": "STRING", "enum": ["top", "bottom", "left", "right"], "description": "Building entrance direction (create_building only)."}
					},
					"required": ["type", "name", "x", "y"]
				}
			}
		},
		"required": ["actions"]
	}

	print("[WorldLogicManager] Phase 2 (Entities): Sending request...")
	_entity_client.generate_json(prompt, schema)

# ============================================================
# PHASE 3: Event Triggers (parallel)
# Triggers game events: battles, starter selection, items, teleport.
# Context: quests, party/inventory, recent events, pokedex.
# ============================================================
func _start_event_evaluation():
	var current_zone_id = GameManager.current_save.current_region_id

	var current_zone: RegionData = null
	for z in GameManager.current_world.zones:
		if z.id == current_zone_id:
			current_zone = z
			break

	var prompt = "You are a Game Event Director for a Pokemon-style RPG. Your ONLY job is to trigger game events like Pokemon battles, starter selection, giving items, and teleporting the player. Do NOT manage quests or create NPCs/objects/buildings — those are handled separately.\n\n"

	# Zone context (events need to know where we are and what entities exist)
	if current_zone:
		prompt += "=== CURRENT ZONE ===\n"
		prompt += "Zone ID: " + current_zone.id + "\n"
		prompt += "Name: " + current_zone.name + "\n"
		prompt += "Description: " + current_zone.description + "\n\n"

	prompt += "=== ZONE ENTITIES ===\n"
	prompt += _build_zone_context(current_zone_id) + "\n\n"

	# Quest state (events are triggered by quest conditions)
	prompt += "=== ACTIVE QUESTS ===\n"
	prompt += JSON.stringify(GameManager.current_save.active_quests) + "\n\n"

	# Party and inventory (events need to check player state)
	prompt += "=== PLAYER STATE ===\n"
	prompt += "Party Pokemon IDs: " + JSON.stringify(GameManager.current_save.party_pokemon_ids) + "\n"
	prompt += "Inventory: " + JSON.stringify(GameManager.current_save.inventory) + "\n\n"

	# Available Pokemon for battles
	if current_zone:
		var zone_encounters: Array = []
		for z in GameManager.current_world.zones:
			if z.id == current_zone_id:
				zone_encounters = z.possible_encounters
				break
		if not zone_encounters.is_empty():
			prompt += "=== POKEMON AVAILABLE IN THIS ZONE (for battles) ===\n"
			for pid in zone_encounters:
				for p in GameManager.current_world.pokedex:
					if p.id == str(pid):
						prompt += "- %s (ID: %s, Types: %s)\n" % [p.name, p.id, ", ".join(p.types)]
						break
			prompt += "\n"

	# Connected zones (for teleportation)
	if current_zone and not current_zone.connected_regions.is_empty():
		prompt += "=== CONNECTED ZONES (for teleport) ===\n"
		for cid in current_zone.connected_regions:
			for z in GameManager.current_world.zones:
				if z.id == cid:
					prompt += "- %s (ID: %s)\n" % [z.name, z.id]
					break
		prompt += "\n"

	prompt += "Recent Events:\n" + _current_events_text + "\n\n"

	prompt += "AVAILABLE EVENTS:\n"
	prompt += "- 'show_starter_selection': Show the starter Pokemon selection screen. Use ONLY when the player needs their first Pokemon AND their party is empty. No params needed.\n"
	prompt += "- 'start_pokemon_battle': Start a battle. Params: pokemon_id (string, wild pokemon ID from the zone encounters list above) OR trainer_name (string) + trainer_pokemon_ids (array of pokemon IDs for a trainer battle).\n"
	prompt += "- 'give_item': Give an item to the player. Params: item_id (string), item_name (string), quantity (int).\n"
	prompt += "- 'teleport_player': Move the player to another zone. Params: zone_id (string, must be a connected zone), x (int, grid col), y (int, grid row).\n\n"

	prompt += "RULES:\n"
	prompt += "- Only trigger events when conditions are clearly met based on recent events and quest state.\n"
	prompt += "- Do NOT trigger starter selection if the player already has Pokemon in their party.\n"
	prompt += "- BATTLE RULES (CRITICAL): Only trigger 'start_pokemon_battle' if the player is DIRECTLY CHALLENGED to a battle by an NPC in the current interaction. Hearing about battles, reading about battles, walking near trainers, or NPCs mentioning battles in passing does NOT count. The NPC must explicitly challenge the player to fight RIGHT NOW.\n"
	prompt += "- If no events should trigger right now, return an empty actions array.\n\n"

	prompt += "CRITICAL JSON RULES:\n"
	prompt += "- Output ONLY the JSON object. No reasoning, no commentary, no extra whitespace, no newlines inside strings.\n"
	prompt += "- Keep it minimal. If no events should fire, return {\"actions\": []}.\n"
	prompt += "- String values must be short and clean. No filler text.\n"

	var schema = {
		"type": "OBJECT",
		"properties": {
			"actions": {
				"type": "ARRAY",
				"description": "Game events to trigger. Empty array if none.",
				"items": {
					"type": "OBJECT",
					"properties": {
						"type": {
							"type": "STRING",
							"enum": ["show_starter_selection", "start_pokemon_battle", "give_item", "teleport_player"],
							"description": "The event type."
						},
						"pokemon_id": {"type": "STRING", "description": "Wild pokemon ID for start_pokemon_battle."},
						"trainer_name": {"type": "STRING", "description": "Trainer name for trainer battles."},
						"trainer_pokemon_ids": {"type": "ARRAY", "items": {"type": "STRING"}, "description": "Trainer pokemon IDs for trainer battles."},
						"item_id": {"type": "STRING", "description": "Item ID for give_item."},
						"item_name": {"type": "STRING", "description": "Item display name for give_item."},
						"quantity": {"type": "INTEGER", "description": "Item quantity for give_item."},
						"zone_id": {"type": "STRING", "description": "Target zone ID for teleport_player."},
						"x": {"type": "INTEGER", "description": "Grid x for teleport_player."},
						"y": {"type": "INTEGER", "description": "Grid y for teleport_player."}
					},
					"required": ["type"]
				}
			}
		},
		"required": ["actions"]
	}

	print("[WorldLogicManager] Phase 3 (Events): Sending request...")
	_event_client.generate_json(prompt, schema)

# ============================================================
# Completion handlers — each phase reports in independently
# ============================================================
func _on_quest_completed(response: Dictionary):
	print("[WorldLogicManager] Phase 1 (Quests) response received.")
	_quest_response = response
	_quest_complete = true
	_check_all_complete()

func _on_entity_completed(response: Dictionary):
	print("[WorldLogicManager] Phase 2 (Entities) response received.")
	_entity_response = response
	_entity_complete = true
	_check_all_complete()

func _on_event_completed(response: Dictionary):
	print("[WorldLogicManager] Phase 3 (Events) response received.")
	_event_response = response
	_event_complete = true
	_check_all_complete()

func _check_all_complete():
	if not (_quest_complete and _entity_complete and _event_complete):
		var waiting = []
		if not _quest_complete: waiting.append("quests")
		if not _entity_complete: waiting.append("entities")
		if not _event_complete: waiting.append("events")
		print("[WorldLogicManager] Still waiting on: %s" % ", ".join(waiting))
		return

	print("[WorldLogicManager] All 3 phases complete. Processing responses...")

	# Process in order: quests first (so quest state is updated), then entities, then events
	_process_quest_response(_quest_response)
	_process_entity_response(_entity_response)
	_process_event_response(_event_response)

	# Done — reset and check for queued events
	evaluation_in_progress = false
	_trigger_evaluation()

# ============================================================
# Response processors
# ============================================================
func _process_quest_response(response: Dictionary):
	print("[WorldLogicManager] Processing quest response...")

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
		print("[WorldLogicManager] WARNING: No main quest active after quest update!")

	AssetManager.save_player_data(GameManager.current_save)

	if quests_changed:
		EventBus.on_quests_updated.emit()

	if response.has("notification") and typeof(response.notification) == TYPE_STRING:
		var notif = response.notification
		if not notif.is_empty():
			print("[WorldLogicManager] QUEST NOTIFICATION: ", notif)

func _process_entity_response(response: Dictionary):
	print("[WorldLogicManager] Processing entity response...")

	if response.has("actions") and typeof(response.actions) == TYPE_ARRAY:
		for action in response.actions:
			if typeof(action) == TYPE_DICTIONARY and action.has("type"):
				var action_type = str(action.type)
				# Only allow entity creation actions from this phase
				if action_type in ["create_npc", "create_object", "create_building"]:
					# Build params dict from flat fields (excluding "type")
					var params = {}
					for key in action.keys():
						if key != "type":
							params[key] = action[key]
					print("[WorldLogicManager] Entity action: ", action_type, " params: ", params)
					EventBus.on_world_action.emit(action_type, params)
				else:
					print("[WorldLogicManager] WARNING: Entity phase returned non-entity action '%s', ignoring." % action_type)

func _process_event_response(response: Dictionary):
	print("[WorldLogicManager] Processing event response...")

	if response.has("actions") and typeof(response.actions) == TYPE_ARRAY:
		for action in response.actions:
			if typeof(action) == TYPE_DICTIONARY and action.has("type"):
				var action_type = str(action.type)
				# Only allow event trigger actions from this phase
				if action_type in ["show_starter_selection", "start_pokemon_battle", "give_item", "teleport_player"]:
					# Build params dict from flat fields (excluding "type")
					var params = {}
					for key in action.keys():
						if key != "type":
							params[key] = action[key]
					print("[WorldLogicManager] Event action: ", action_type, " params: ", params)
					EventBus.on_world_action.emit(action_type, params)
				else:
					print("[WorldLogicManager] WARNING: Event phase returned non-event action '%s', ignoring." % action_type)

# ============================================================
# Context builders — each phase gets only what it needs
# ============================================================
func _build_narrative_context(current_zone: RegionData, next_zone: RegionData) -> String:
	var ctx = "=== CURRENT ZONE ===\n"
	if current_zone:
		ctx += "Zone ID: " + current_zone.id + "\n"
		ctx += "Name: " + current_zone.name + "\n"
		ctx += "Description: " + current_zone.description + "\n"
		ctx += "Narrative Purpose: " + current_zone.narrative_purpose + "\n"
		ctx += "Apex Objective: " + current_zone.apex_objective + "\n"
		ctx += "Validation Token: " + current_zone.validation_token + "\n"
		if not current_zone.narrative_block.is_empty():
			ctx += "NARRATIVE BLOCK (what should happen in this zone):\n" + current_zone.narrative_block + "\n"
	ctx += "\n"

	if next_zone:
		ctx += "=== NEXT ZONE (for zone transition quests) ===\n"
		ctx += "Zone ID: " + next_zone.id + "\n"
		ctx += "Name: " + next_zone.name + "\n\n"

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

			# Build tile legend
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

			# Compact grid visualization
			context += "Tilemap grid (S=solid, .=walkable):\n"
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
			context += "Existing NPCs in zone:\n"
			for n in zone_data.npcs:
				context += "- " + JSON.stringify(n.to_dict()) + "\n"

		if not zone_data.objects.is_empty():
			context += "Existing objects in zone:\n"
			for o in zone_data.objects:
				context += "- " + o.name + " (id:" + o.id + " at " + str(o.x) + "," + str(o.y) + ")"
				if o.description != "":
					context += " [" + o.description + "]"
				context += "\n"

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
			context += "Dynamically-added NPCs (already in zone):\n"
			for n in overlay.added_npcs:
				context += "- " + JSON.stringify(n.to_dict()) + "\n"

		if not overlay.added_objects.is_empty():
			context += "Dynamically-added objects (already in zone):\n"
			for o in overlay.added_objects:
				context += "- " + o.name + " (id:" + o.id + ")"
				if o.description != "":
					context += " [" + o.description + "]"
				context += "\n"

		if not overlay.added_buildings.is_empty():
			context += "Dynamically-added buildings (already in zone):\n"
			for b in overlay.added_buildings:
				context += "- " + b.name + " (id:" + b.id + ")\n"

	if context == "":
		context = "(No zone context available)"

	return context

func _find_next_zone(current_zone: RegionData) -> RegionData:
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

func _on_llm_failed(err: String, phase_name: String):
	print("[WorldLogicManager] %s phase failed: %s" % [phase_name, err])
	# Mark the failed phase as complete with empty response so other phases aren't stuck waiting
	match phase_name:
		"quest":
			_quest_response = {}
			_quest_complete = true
		"entity":
			_entity_response = {}
			_entity_complete = true
		"event":
			_event_response = {}
			_event_complete = true
	_check_all_complete()

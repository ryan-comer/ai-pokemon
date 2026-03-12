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
	
	var prompt = "You are the AI Game Master for a Pokemon-style RPG adventure.\n"
	prompt += "World Plot Summary: " + GameManager.current_world.plot_summary + "\n\n"
	prompt += "Current World State (JSON):\n" + JSON.stringify(world_state) + "\n\n"
	prompt += "Active Quests: " + JSON.stringify(GameManager.current_save.active_quests) + "\n"
	prompt += "Completed Quests: " + JSON.stringify(GameManager.current_save.completed_quests) + "\n\n"
	prompt += "Recent Events: " + events_to_process + "\n\n"
	prompt += "Player Party Pokemon IDs: " + JSON.stringify(GameManager.current_save.party_pokemon_ids) + "\n\n"
	prompt += "Based on recent events and the world state, determine if any state flags or progression markers should be updated, or if quests should be completed or added. Return the exact state variables that need to change, an array of new quests, an array of quest IDs to complete, optionally a notification, and an array of actions to trigger.\n\n"
	prompt += "AVAILABLE ACTIONS (use the exact type string):\n"
	prompt += "- 'show_starter_selection': Show the starter Pokemon selection screen. Use this ONLY when the player has just completed a quest about getting their first Pokemon AND their party is currently empty.\n"
	prompt += "\nOnly include actions when the conditions are clearly met. Do not repeat actions that have already been triggered.\n"
	
	var schema = {
		"type": "object",
		"properties": {
			"state_updates": {
				"type": "object",
				"description": "Any key-value pairs in the world state that should be updated due to this event."
			},
			"new_quests": {
				"type": "array",
				"description": "New quests to add. Objects with id, title, and description.",
				"items": {
					"type": "object",
					"properties": {
						"id": {"type": "string"},
						"title": {"type": "string"},
						"description": {"type": "string"}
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
				"description": "List of game actions to trigger based on the current state. Only include actions when conditions are clearly met.",
				"items": {
					"type": "object",
					"properties": {
						"type": {"type": "string", "description": "The action type identifier, e.g. 'show_starter_selection'"},
						"params": {"type": "object", "description": "Optional parameters for the action."}
					},
					"required": ["type"]
				}
			}
		}
	}
	
	print("[WorldLogicManager] Requesting state evaluation from LLM...")
	llm_client.generate_json(prompt, schema)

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

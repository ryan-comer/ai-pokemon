extends CanvasLayer

@onready var title_label = $PanelContainer/MarginContainer/VBoxContainer/HBoxContainer/TitleLabel
@onready var close_button = $PanelContainer/MarginContainer/VBoxContainer/HBoxContainer/CloseButton
@onready var chat_history = $PanelContainer/MarginContainer/VBoxContainer/ChatHistory
@onready var input_field = $PanelContainer/MarginContainer/VBoxContainer/HBoxContainer2/InputField
@onready var send_button = $PanelContainer/MarginContainer/VBoxContainer/HBoxContainer2/SendButton

signal dialogue_finished

enum InteractionMode { NPC_CHAT, OBJECT_INTERACT }

var current_npc: NpcData = null
var current_object: ObjectData = null
var interaction_mode: InteractionMode = InteractionMode.NPC_CHAT
var chat_context: Array = []
var llm_client: LLMClient
var is_generating: bool = false
var has_talked: bool = false
var new_messages_start_index: int = 0

func _ready():
	hide()
	close_button.pressed.connect(_on_close_pressed)
	send_button.pressed.connect(_on_send_pressed)
	input_field.text_submitted.connect(_on_text_submitted)
	
	llm_client = LLMClient.new()
	llm_client.current_purpose = LLMClient.Purpose.DIALOGUE
	add_child(llm_client)
	
	llm_client.chunk_received.connect(_on_llm_chunk)
	llm_client.generation_completed.connect(_on_llm_completed)
	llm_client.generation_failed.connect(_on_llm_failed)
	
func show_dialogue(npc: NpcData) -> void:
	current_npc = npc
	current_object = null
	interaction_mode = InteractionMode.NPC_CHAT
	title_label.text = npc.name
	input_field.placeholder_text = "Type your message here..."
	_init_chat()
	
	chat_history.append_text("[color=gray]You are now talking to " + npc.name + "...[/color]\n\n")
	
	# Load history
	if GameManager.current_save:
		if not GameManager.current_save.dynamic_state.has("npc_chats"):
			GameManager.current_save.dynamic_state["npc_chats"] = {}
			
		if GameManager.current_save.dynamic_state["npc_chats"].has(current_npc.id):
			var hist = GameManager.current_save.dynamic_state["npc_chats"][current_npc.id]
			for m in hist:
				chat_context.append({"role": str(m.role), "content": str(m.content)})
				if str(m.role) == "user":
					chat_history.append_text("[color=lightblue][b]You:[/b][/color] " + str(m.content) + "\n")
				elif str(m.role) == "npc":
					chat_history.append_text("[color=yellow][b]" + current_npc.name + ":[/b][/color] " + str(m.content) + "\n\n")
	
	# Mark where new messages will begin (after any loaded history)
	new_messages_start_index = chat_context.size()
	
	show()
	input_field.grab_focus()
	
	# Auto-start NPC greeting
	_generate_npc_response()

func show_object_interaction(obj: ObjectData) -> void:
	current_object = obj
	current_npc = null
	interaction_mode = InteractionMode.OBJECT_INTERACT
	title_label.text = obj.name
	input_field.placeholder_text = "Describe how you interact with this..."
	_init_chat()
	
	var desc_text = obj.description
	if obj.interaction_prompt != "":
		desc_text += "\n" + obj.interaction_prompt
	
	chat_history.append_text("[color=gray]" + desc_text + "[/color]\n\n")
	chat_history.append_text("[color=gray]Describe how you want to interact with this object.[/color]\n\n")
	
	show()
	input_field.grab_focus()

func _init_chat():
	chat_history.text = ""
	input_field.text = ""
	input_field.editable = true
	send_button.disabled = false
	chat_context.clear()
	has_talked = false
	GameManager.is_in_dialogue = true

func _on_close_pressed():
	if is_generating:
		pass
		
	hide()
	GameManager.is_in_dialogue = false
	
	if has_talked:
		if interaction_mode == InteractionMode.NPC_CHAT and current_npc:
			# Only include messages from this session, not loaded history
			var new_messages = chat_context.slice(new_messages_start_index)
			var summary_lines = []
			for msg in new_messages:
				if msg.role == "user":
					summary_lines.append("Player: " + str(msg.content))
				else:
					summary_lines.append(current_npc.name + ": " + str(msg.content))
			var chat_summary = "\n".join(summary_lines)
			
			var event_desc = "Player talked to NPC: " + current_npc.name
			var context = {
				"npc_id": current_npc.id,
				"chat_summary": chat_summary
			}
			EventBus.on_game_event.emit(event_desc, context)
		elif interaction_mode == InteractionMode.OBJECT_INTERACT and current_object:
			var event_desc = "Player interacted with object: " + current_object.name
			var context = {
				"object_id": current_object.id,
				"object_name": current_object.name
			}
			EventBus.on_game_event.emit(event_desc, context)
		
	dialogue_finished.emit()
	
func _on_text_submitted(new_text: String):
	_on_send_pressed()

func _on_send_pressed():
	var user_text = input_field.text.strip_edges()
	if user_text.is_empty() or is_generating:
		return
		
	input_field.text = ""
	_add_message("You", user_text, "lightblue")
	
	chat_context.append({"role": "user", "content": user_text})
	
	if interaction_mode == InteractionMode.NPC_CHAT:
		_save_chat_context()
		_generate_npc_response()
	else:
		_generate_object_response()

func _add_message(speaker: String, text: String, color: String = "white"):
	chat_history.append_text("[color=" + color + "][b]" + speaker + ":[/b][/color] " + text + "\n")

func _generate_npc_response():
	is_generating = true
	input_field.editable = false
	send_button.disabled = true
	
	var world_state_str = "{}"
	var active_quests_str = "[]"
	var completed_quests_str = "[]"
	if GameManager.current_save:
		world_state_str = JSON.stringify(GameManager.current_save.dynamic_state)
		active_quests_str = JSON.stringify(GameManager.current_save.active_quests)
		completed_quests_str = JSON.stringify(GameManager.current_save.completed_quests)
		
	var plot_summary = ""
	if GameManager.current_world:
		plot_summary = GameManager.current_world.plot_summary
	
	var prompt = "You are " + current_npc.name + ", an NPC in a game. Stay fully in character. Respond concisely.\n"
	prompt += "Description: " + current_npc.description + "\n"
	prompt += "Goals: " + current_npc.goals + "\n"
	prompt += "Relationships: " + current_npc.relationships + "\n"
	prompt += "Story Relevance: " + current_npc.story_relevance + "\n"
	prompt += "World State: " + world_state_str + "\n"
	prompt += "Active Quests: " + active_quests_str + "\n"
	prompt += "Completed Quests: " + completed_quests_str + "\n"
	prompt += "Plot context: " + plot_summary + "\n\n"
	prompt += _build_world_context() + "\n"
	
	prompt += "Conversation history:\n"
	if chat_context.is_empty():
		prompt += "(No previous conversation)\n"
	else:
		for msg in chat_context:
			prompt += msg.role + ": " + msg.content + "\n"
		
	prompt += "\n" + current_npc.name + ":"
	
	chat_history.append_text("[color=yellow][b]" + current_npc.name + ":[/b][/color] ")
	
	# Tell LLMClient to generate raw text instead of forcing a JSON schema
	llm_client.generate_text(prompt)

func _generate_object_response():
	is_generating = true
	input_field.editable = false
	send_button.disabled = true
	
	var world_state_str = "{}"
	var active_quests_str = "[]"
	if GameManager.current_save:
		world_state_str = JSON.stringify(GameManager.current_save.dynamic_state)
		active_quests_str = JSON.stringify(GameManager.current_save.active_quests)
	
	var plot_summary = ""
	if GameManager.current_world:
		plot_summary = GameManager.current_world.plot_summary
	
	var prompt = "You are the narrator of a game world. The player is interacting with an object.\n"
	prompt += "Object: " + current_object.name + "\n"
	prompt += "Description: " + current_object.description + "\n"
	prompt += "World State: " + world_state_str + "\n"
	prompt += "Active Quests: " + active_quests_str + "\n"
	prompt += "Plot context: " + plot_summary + "\n\n"
	prompt += _build_world_context() + "\n"
	
	prompt += "Interaction history:\n"
	for msg in chat_context:
		if msg.role == "user":
			prompt += "Player action: " + msg.content + "\n"
		else:
			prompt += "Result: " + msg.content + "\n"
	
	prompt += "\nDescribe what happens when the player does this. Be concise and immersive. Narrator:"
	
	chat_history.append_text("[color=orange][b]Narrator:[/b][/color] ")
	
	llm_client.generate_text(prompt)

func _on_llm_chunk(chunk: String):
	chat_history.add_text(chunk)

func _on_llm_completed(response: Dictionary):
	is_generating = false
	input_field.editable = true
	send_button.disabled = false
	has_talked = true
	
	chat_history.append_text("\n\n")
	
	var full_reply = ""
	if response.has("text"):
		full_reply = str(response.text)
	
	var role_tag = "npc" if interaction_mode == InteractionMode.NPC_CHAT else "narrator"
	chat_context.append({"role": role_tag, "content": full_reply})
	
	if interaction_mode == InteractionMode.NPC_CHAT:
		_save_chat_context()
	
	input_field.grab_focus()

func _save_chat_context():
	if chat_context.size() > 10:
		chat_context = chat_context.slice(-10)
		
	if GameManager.current_save and current_npc:
		if not GameManager.current_save.dynamic_state.has("npc_chats"):
			GameManager.current_save.dynamic_state["npc_chats"] = {}
		GameManager.current_save.dynamic_state["npc_chats"][current_npc.id] = chat_context.duplicate(true)
		AssetManager.save_player_data(GameManager.current_save)

func _on_llm_failed(err: String):
	is_generating = false
	input_field.editable = true
	send_button.disabled = false
	
	chat_history.append_text("\n[color=red](Error: " + err + ")[/color]\n\n")

func _build_world_context() -> String:
	if not GameManager.current_world:
		return ""
	
	var ctx = "=== WORLD KNOWLEDGE ===\n"
	var world = GameManager.current_world
	
	for region in world.zones:
		ctx += "\n--- Zone: " + region.name + " (" + region.id + ") ---\n"
		ctx += "Description: " + region.description + "\n"
		if region.narrative_purpose != "":
			ctx += "Purpose: " + region.narrative_purpose + "\n"
		
		# Load zone data for NPCs, buildings, objects
		var zone_data = AssetManager.load_zone_data(region.id, world.id)
		if zone_data:
			# Exterior NPCs
			if not zone_data.npcs.is_empty():
				ctx += "NPCs: "
				var names = []
				for n in zone_data.npcs:
					var entry = n.name
					if n.description != "":
						entry += " (" + n.description + ")"
					names.append(entry)
				ctx += ", ".join(names) + "\n"
			
			# Buildings and their interior NPCs
			if not zone_data.buildings.is_empty():
				for b in zone_data.buildings:
					ctx += "Building: " + b.name
					if not b.npcs.is_empty():
						var b_npc_names = []
						for bn in b.npcs:
							var entry = bn.name
							if bn.description != "":
								entry += " (" + bn.description + ")"
							b_npc_names.append(entry)
						ctx += " [Inside: " + ", ".join(b_npc_names) + "]"
					ctx += "\n"
			
			# Objects
			if not zone_data.objects.is_empty():
				ctx += "Objects: "
				var obj_names = []
				for o in zone_data.objects:
					obj_names.append(o.name)
				ctx += ", ".join(obj_names) + "\n"
		
		# Also include save-specific overlay entities
		if GameManager.current_save:
			var overlay = AssetManager.load_zone_overlay(region.id, GameManager.current_save.save_id, world.id)
			if overlay:
				if not overlay.added_npcs.is_empty():
					var names = []
					for n in overlay.added_npcs:
						var entry = n.name
						if n.description != "":
							entry += " (" + n.description + ")"
						names.append(entry)
					ctx += "Additional NPCs: " + ", ".join(names) + "\n"
				if not overlay.added_objects.is_empty():
					var names = []
					for o in overlay.added_objects:
						names.append(o.name)
					ctx += "Additional Objects: " + ", ".join(names) + "\n"
				if not overlay.added_buildings.is_empty():
					var names = []
					for b in overlay.added_buildings:
						names.append(b.name)
					ctx += "Additional Buildings: " + ", ".join(names) + "\n"
	
	# Major characters
	if not world.major_characters.is_empty():
		ctx += "\n--- Major Characters ---\n"
		for c in world.major_characters:
			ctx += c.name + " (" + c.role + "): " + c.motivation + "\n"
	
	ctx += "=== END WORLD KNOWLEDGE ===\n"
	return ctx

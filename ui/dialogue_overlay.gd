extends CanvasLayer

@onready var title_label = $PanelContainer/MarginContainer/VBoxContainer/HBoxContainer/TitleLabel
@onready var close_button = $PanelContainer/MarginContainer/VBoxContainer/HBoxContainer/CloseButton
@onready var chat_history = $PanelContainer/MarginContainer/VBoxContainer/ChatHistory
@onready var input_field = $PanelContainer/MarginContainer/VBoxContainer/HBoxContainer2/InputField
@onready var send_button = $PanelContainer/MarginContainer/VBoxContainer/HBoxContainer2/SendButton

signal dialogue_finished

var current_npc: NpcData = null
var chat_context: Array = []
var llm_client: LLMClient
var is_generating: bool = false
var has_talked: bool = false

func _ready():
	hide()
	close_button.pressed.connect(_on_close_pressed)
	send_button.pressed.connect(_on_send_pressed)
	input_field.text_submitted.connect(_on_text_submitted)
	
	llm_client = LLMClient.new()
	llm_client.current_purpose = LLMClient.Purpose.GAME_LOGIC
	add_child(llm_client)
	
	llm_client.chunk_received.connect(_on_llm_chunk)
	llm_client.generation_completed.connect(_on_llm_completed)
	llm_client.generation_failed.connect(_on_llm_failed)
	
func show_dialogue(npc: NpcData) -> void:
	current_npc = npc
	title_label.text = npc.name
	chat_history.text = ""
	input_field.text = ""
	input_field.editable = true
	send_button.disabled = false
	chat_context.clear()
	has_talked = false
	
	GameManager.is_in_dialogue = true
	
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
	
	show()
	input_field.grab_focus()
	
	# Auto-start NPC greeting
	_generate_npc_response()

func _on_close_pressed():
	if is_generating:
		# Can't easily cancel a request in the basic LLMClient implementation right now, 
		# but we can just ignore it by hiding.
		# Proper cancel would require `HTTPClient.close()`.
		pass
		
	hide()
	GameManager.is_in_dialogue = false
	
	if has_talked and current_npc:
		var event_desc = "Player talked to NPC: " + current_npc.name
		var context = {
			"npc_id": current_npc.id,
			"chat_summary": "Player and " + current_npc.name + " had a conversation."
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
	_save_chat_context()
	_generate_npc_response()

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
	prompt += "World State: " + world_state_str + "\n"
	prompt += "Active Quests: " + active_quests_str + "\n"
	prompt += "Completed Quests: " + completed_quests_str + "\n"
	prompt += "Plot context: " + plot_summary + "\n\n"
	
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

func _on_llm_chunk(chunk: String):
	# Our modified LLMClient emits the value inside "response" or "text" which might be partial text.
	chat_history.add_text(chunk)

func _on_llm_completed(response: Dictionary):
	is_generating = false
	input_field.editable = true
	send_button.disabled = false
	has_talked = true
	
	# We already streamed the text, so we just add a newline.
	chat_history.append_text("\n\n")
	
	# Save full reply to context for future turns
	var full_reply = ""
	if response.has("text"):
		full_reply = str(response.text)
		
	chat_context.append({"role": "npc", "content": full_reply})
	_save_chat_context()
	input_field.grab_focus()

func _save_chat_context():
	if chat_context.size() > 10:
		chat_context = chat_context.slice(-10) # Keep only the last 10 messages
		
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

extends Control

signal intro_completed

@onready var story_text = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/ScrollContainer/StoryText
@onready var begin_btn = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/HBoxContainer/BeginBtn

var llm_client: LLMClient

func _ready():
	begin_btn.pressed.connect(_on_begin_pressed)
	begin_btn.disabled = true
	hide()

func start_intro():
	show()
	GameManager.is_in_dialogue = true # Prevent movement
	story_text.text = "[color=gray]Generating your personal introduction...[/color]\n\n"
	
	llm_client = LLMClient.new()
	llm_client.current_purpose = LLMClient.Purpose.GENERATION # Use world generation context
	add_child(llm_client)
	
	llm_client.chunk_received.connect(_on_llm_chunk)
	llm_client.generation_completed.connect(_on_llm_complete)
	llm_client.generation_failed.connect(_on_llm_fail)
	
	var world = GameManager.current_world
	var starting_zone_id = GameManager.current_save.current_region_id
	var starting_zone_data = AssetManager.load_zone_data(starting_zone_id, world.id)
	
	var local_npcs_str = "Unknown"
	if starting_zone_data:
		var npc_names = []
		for n in starting_zone_data.npcs:
			npc_names.append(n.name + " (" + n.description + ")")
		for b in starting_zone_data.buildings:
			for n in b.npcs:
				npc_names.append(n.name + " (" + n.description + ")")
		
		if npc_names.size() > 0:
			local_npcs_str = "\n".join(npc_names)
			
	var prompt = "You are the narrator of a Pokemon-style RPG. Write a compelling, immersive 2-3 paragraph opening narrative for a new player. "
	prompt += "CRITICAL: Do not spoil any major plot points, secrets, or the overall story trajectory. Keep the true nature of the plot hidden. "
	prompt += "Simply set the scene, provide an intriguing hook to start their journey, and end by giving them a clear, immediate first objective. This first objective MUST explicitly tell them to go talk to one of the following local NPCs to acquire their very first Pokemon:\n"
	prompt += "LOCAL NPCs:\n" + local_npcs_str + "\n\n"
	prompt += "\n\nWorld Plot: " + world.plot_summary
	if world.description:
		prompt += "\nWorld Description: " + world.description
	
	prompt += "\n\nFormat your response as purely narrative text. No markdown blocks required."
	
	# Use new generate_text method
	llm_client.generate_text(prompt)

func _on_llm_chunk(chunk: String):
	if story_text.text.begins_with("[color=gray]"):
		story_text.text = ""
		
	story_text.text += chunk
	# Scroll to bottom
	var scroll = story_text.get_parent() as ScrollContainer
	if scroll: scroll.scroll_vertical = scroll.get_v_scroll_bar().max_value

func _on_llm_complete(response: Dictionary):
	# We also need to extract a Quest out of this using the Logic API
	story_text.text += "\n\n[color=yellow][i]Extracting First Quest...[/i][/color]"
	_extract_first_quest(response.get("text", story_text.text))

func _extract_first_quest(intro_narrative: String):
	var logic_llm = LLMClient.new()
	logic_llm.current_purpose = LLMClient.Purpose.GAME_LOGIC
	add_child(logic_llm)
	
	logic_llm.generation_completed.connect(_on_quest_extracted.bind(logic_llm))
	logic_llm.generation_failed.connect(_on_quest_fail)
	
	var starting_zone_id = GameManager.current_save.current_region_id
	var starting_zone_data = AssetManager.load_zone_data(starting_zone_id, GameManager.current_world.id)
	
	var local_npcs_str = "Unknown"
	if starting_zone_data:
		var npc_names = []
		for n in starting_zone_data.npcs:
			npc_names.append(n.name + " (" + n.description + ")")
		for b in starting_zone_data.buildings:
			for n in b.npcs:
				npc_names.append(n.name + " (" + n.description + ")")
		
		if npc_names.size() > 0:
			local_npcs_str = "\n".join(npc_names)
			
	var prompt = "Read the following introductory narrative for a new RPG game. Extract the very first objective given to the player into a formal Quest log entry.\n"
	prompt += "CRITICAL: You MUST return a valid quest. The player must always start with at least 1 quest, and this quest MUST be about acquiring their first Pokemon.\n"
	prompt += "CRITICAL: You MUST explicitly instruct the player to talk to one of the following people who are physically standing in their starting area:\n"
	prompt += "LOCAL NPCs:\n" + local_npcs_str + "\n\n"
	prompt += intro_narrative
	
	var schema = {
		"type": "object",
		"properties": {
			"quest": {
				"type": "object",
				"properties": {
					"id": {"type": "string", "description": "e.g. main_intro_quest"},
					"title": {"type": "string"},
					"description": {"type": "string"}
				}
			}
		}
	}
	
	logic_llm.generate_json(prompt, schema)

func _on_quest_extracted(response: Dictionary, client: LLMClient):
	client.queue_free()
	story_text.text = story_text.text.replace("\n\n[color=yellow][i]Extracting First Quest...[/i][/color]", "")
	
	if response.has("quest"):
		var q = response.quest
		GameManager.current_save.active_quests.append(q)
		AssetManager.save_player_data(GameManager.current_save)
		EventBus.on_quests_updated.emit()
		story_text.text += "\n\n[b][color=green]New Quest Added:[/color][/b] " + q.title

	begin_btn.disabled = false

func _on_quest_fail(err):
	print("Failed to extract quest: ", err)
	story_text.text = story_text.text.replace("\n\n[color=yellow][i]Extracting First Quest...[/i][/color]", "")
	begin_btn.disabled = false

func _on_llm_fail(error: String):
	story_text.text = "[color=red]Failed to generate intro: " + error + "[/color]"
	begin_btn.disabled = false

func _on_begin_pressed():
	GameManager.is_in_dialogue = false
	intro_completed.emit()
	queue_free()

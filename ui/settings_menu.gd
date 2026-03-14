extends Control

@onready var gemini_key_edit = $VBoxContainer/GridContainer/KeyHBox/GeminiKeyEdit
@onready var fetch_models_button = $VBoxContainer/GridContainer/KeyHBox/FetchModelsButton

@onready var gen_model_option = $VBoxContainer/GridContainer/GenModelOption
@onready var logic_model_option = $VBoxContainer/GridContainer/LogicModelOption
@onready var dialogue_model_option = $VBoxContainer/GridContainer/DialogueModelOption
@onready var image_model_option = $VBoxContainer/GridContainer/ImageModelOption

@onready var local_openai_url_edit = $VBoxContainer/GridContainer/LocalOpenAIUrlEdit
@onready var local_openai_model_edit = $VBoxContainer/GridContainer/LocalOpenAIModelEdit

@onready var status_label = $VBoxContainer/StatusLabel
@onready var save_button = $VBoxContainer/SaveButton
@onready var back_button = $VBoxContainer/BackButton

var http_request: HTTPRequest

func _ready():
	save_button.pressed.connect(_on_save_pressed)
	back_button.pressed.connect(_on_back_pressed)
	fetch_models_button.pressed.connect(_on_fetch_pressed)
	
	image_model_option.add_item("Flux 2 (dev)")
	image_model_option.add_item("Flux 2 Klein")
	
	# Add Local OpenAI as the first option in each text model dropdown
	gen_model_option.add_item("Local OpenAI")
	logic_model_option.add_item("Local OpenAI")
	dialogue_model_option.add_item("Local OpenAI")
	
	http_request = HTTPRequest.new()
	add_child(http_request)
	http_request.request_completed.connect(_on_models_request_completed)
	
	_load_existing_settings()

func _load_existing_settings():
	gemini_key_edit.text = SettingsManager.get_setting("api", "gemini_key", "")
	
	var gen_model = SettingsManager.get_setting("api", "gen_model", "gemini-2.5-flash")
	if gen_model != "Local OpenAI":
		gen_model_option.add_item(gen_model)
	_select_item_by_text(gen_model_option, gen_model)
	
	var logic_model = SettingsManager.get_setting("api", "logic_model", "gemini-2.5-flash")
	if logic_model != "Local OpenAI":
		logic_model_option.add_item(logic_model)
	_select_item_by_text(logic_model_option, logic_model)
	
	var dialogue_model = SettingsManager.get_setting("api", "dialogue_model", "gemini-2.5-flash")
	if dialogue_model != "Local OpenAI":
		dialogue_model_option.add_item(dialogue_model)
	_select_item_by_text(dialogue_model_option, dialogue_model)
	
	var saved_img_model = SettingsManager.get_setting("api", "image_model", "Flux 2 (dev)")
	image_model_option.select(1 if saved_img_model == "Flux 2 Klein" else 0)
	
	local_openai_url_edit.text = SettingsManager.get_setting("api", "local_openai_url", "")
	local_openai_model_edit.text = SettingsManager.get_setting("api", "local_openai_model", "")

func _on_fetch_pressed():
	if gemini_key_edit.text.is_empty():
		status_label.text = "Error: Enter API Key first."
		return
		
	status_label.text = "Fetching models..."
	fetch_models_button.disabled = true
	var url = "https://generativelanguage.googleapis.com/v1beta/models?key=" + gemini_key_edit.text
	http_request.request(url)

func _on_models_request_completed(result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray):
	fetch_models_button.disabled = false
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		status_label.text = "Error fetching models: " + str(response_code)
		return
		
	status_label.text = "Models fetched!"
	var response_text = body.get_string_from_utf8()
	var json = JSON.new()
	if json.parse(response_text) == OK:
		var data = json.data
		if data.has("models"):
			var saved_gen = ""
			if gen_model_option.item_count > 0:
				saved_gen = gen_model_option.get_item_text(gen_model_option.selected)
			var saved_logic = ""
			if logic_model_option.item_count > 0:
				saved_logic = logic_model_option.get_item_text(logic_model_option.selected)
			var saved_dialogue = ""
			if dialogue_model_option.item_count > 0:
				saved_dialogue = dialogue_model_option.get_item_text(dialogue_model_option.selected)
				
			gen_model_option.clear()
			logic_model_option.clear()
			dialogue_model_option.clear()
			
			# Re-add Local OpenAI as first option
			gen_model_option.add_item("Local OpenAI")
			logic_model_option.add_item("Local OpenAI")
			dialogue_model_option.add_item("Local OpenAI")
			
			for m in data.models:
				if m.has("name") and m.has("supportedGenerationMethods"):
					var methods = m.supportedGenerationMethods
					if "generateContent" in methods:
						var model_name = m.name.replace("models/", "")
						if model_name.begins_with("gemini"):
							gen_model_option.add_item(model_name)
							logic_model_option.add_item(model_name)
							dialogue_model_option.add_item(model_name)
			
			# Restore selections if possible
			for i in range(gen_model_option.item_count):
				if gen_model_option.get_item_text(i) == saved_gen:
					gen_model_option.select(i)
					break
			for i in range(logic_model_option.item_count):
				if logic_model_option.get_item_text(i) == saved_logic:
					logic_model_option.select(i)
					break
			for i in range(dialogue_model_option.item_count):
				if dialogue_model_option.get_item_text(i) == saved_dialogue:
					dialogue_model_option.select(i)
					break
	else:
		status_label.text = "Error parsing response."

func _on_save_pressed():
	SettingsManager.set_setting("api", "gemini_key", gemini_key_edit.text)
	
	if gen_model_option.item_count > 0:
		var gen_mod = gen_model_option.get_item_text(gen_model_option.selected)
		SettingsManager.set_setting("api", "gen_model", gen_mod)
		
	if logic_model_option.item_count > 0:
		var logic_mod = logic_model_option.get_item_text(logic_model_option.selected)
		SettingsManager.set_setting("api", "logic_model", logic_mod)
	
	if dialogue_model_option.item_count > 0:
		var dialogue_mod = dialogue_model_option.get_item_text(dialogue_model_option.selected)
		SettingsManager.set_setting("api", "dialogue_model", dialogue_mod)
	
	if image_model_option.item_count > 0:
		var selected_image_model = image_model_option.get_item_text(image_model_option.selected)
		SettingsManager.set_setting("api", "image_model", selected_image_model)
	
	SettingsManager.set_setting("api", "local_openai_url", local_openai_url_edit.text)
	SettingsManager.set_setting("api", "local_openai_model", local_openai_model_edit.text)
	
	SettingsManager.save_settings()
	
	save_button.text = "Saved!"
	await get_tree().create_timer(1.5).timeout
	if is_instance_valid(save_button):
		save_button.text = "Save Settings"

func _on_back_pressed():
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")

func _select_item_by_text(option_button: OptionButton, text: String):
	for i in range(option_button.item_count):
		if option_button.get_item_text(i) == text:
			option_button.select(i)
			return
	option_button.select(0)

extends Control

@onready var gemini_key_edit = $VBoxContainer/GridContainer/GeminiKeyEdit
@onready var model_option = $VBoxContainer/GridContainer/ModelHBox/ModelOption
@onready var fetch_models_button = $VBoxContainer/GridContainer/ModelHBox/FetchModelsButton
@onready var image_model_option = $VBoxContainer/GridContainer/ImageModelOption
@onready var status_label = $VBoxContainer/StatusLabel
@onready var save_button = $VBoxContainer/SaveButton
@onready var back_button = $VBoxContainer/BackButton

var http_request: HTTPRequest

func _ready():
	save_button.pressed.connect(_on_save_pressed)
	back_button.pressed.connect(_on_back_pressed)
	fetch_models_button.pressed.connect(_on_fetch_pressed)
	
	gemini_key_edit.text = SettingsManager.get_setting("api", "gemini_key", "")
	
	var saved_model = SettingsManager.get_setting("api", "gemini_model", "gemini-2.5-flash")
	model_option.add_item(saved_model)
	model_option.select(0)
	
	image_model_option.add_item("Flux 2 (dev)")
	image_model_option.add_item("Flux 2 Klein")
	var saved_img_model = SettingsManager.get_setting("api", "image_model", "Flux 2 (dev)")
	if saved_img_model == "Flux 2 Klein":
		image_model_option.select(1)
	else:
		image_model_option.select(0)
	
	http_request = HTTPRequest.new()
	add_child(http_request)
	http_request.request_completed.connect(_on_models_request_completed)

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
			model_option.clear()
			for m in data.models:
				if m.has("name") and m.has("supportedGenerationMethods"):
					var methods = m.supportedGenerationMethods
					if "generateContent" in methods:
						var model_name = m.name.replace("models/", "")
						# We can filter to just gemini models to be safe
						if model_name.begins_with("gemini"):
							model_option.add_item(model_name)
			
			# Re-select the saved model if it exists in the list
			var saved_model = SettingsManager.get_setting("api", "gemini_model", "gemini-2.5-flash")
			for i in range(model_option.item_count):
				if model_option.get_item_text(i) == saved_model:
					model_option.select(i)
					break
	else:
		status_label.text = "Error parsing response."

func _on_save_pressed():
	SettingsManager.set_setting("api", "gemini_key", gemini_key_edit.text)
	var selected_model = ""
	if model_option.item_count > 0:
		selected_model = model_option.get_item_text(model_option.selected)
		SettingsManager.set_setting("api", "gemini_model", selected_model)
		
	var selected_image_model = ""
	if image_model_option.item_count > 0:
		selected_image_model = image_model_option.get_item_text(image_model_option.selected)
		SettingsManager.set_setting("api", "image_model", selected_image_model)
	
	SettingsManager.save_settings()
	
	# Update active client immediately if it exists
	var llm = get_node_or_null("/root/AIOperations/LLMClient")
	if llm:
		llm.gemini_api_key = gemini_key_edit.text
		if not selected_model.is_empty():
			llm.model_name = selected_model
		
	save_button.text = "Saved!"
	await get_tree().create_timer(1.5).timeout
	if is_instance_valid(save_button):
		save_button.text = "Save Settings"

func _on_back_pressed():
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")

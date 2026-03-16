extends Control

@onready var prompt_edit = $VBoxContainer/InputArea/PromptEdit
@onready var generate_button = $VBoxContainer/InputArea/GenerateButton
@onready var stop_resume_button = $VBoxContainer/InputArea/StopResumeButton
@onready var progress_bar = $VBoxContainer/ProgressArea/ProgressBar
@onready var status_label = $VBoxContainer/ProgressArea/StatusLabel
@onready var back_button = $VBoxContainer/HBoxContainer/BackButton
@onready var view_world_button = $VBoxContainer/HBoxContainer/ViewWorldButton

var current_generated_world: GameWorldData

func _ready():
	generate_button.pressed.connect(_on_generate_pressed)
	stop_resume_button.pressed.connect(_on_stop_resume_pressed)
	back_button.pressed.connect(_on_back_pressed)
	view_world_button.pressed.connect(_on_view_world_pressed)

	AIOperations.generation_progress.connect(_on_generation_progress)
	AIOperations.generation_stage_changed.connect(_on_stage_changed)
	AIOperations.world_generated.connect(_on_world_generated)
	AIOperations.error_occurred.connect(_on_error)
	AIOperations.generation_paused.connect(_on_generation_paused)
	AIOperations.generation_resumed.connect(_on_generation_resumed)

	progress_bar.value = 0

func _on_generate_pressed():
	var prompt = prompt_edit.text
	if prompt.is_empty():
		status_label.text = "Please enter a prompt."
		return

	progress_bar.value = 0
	status_label.text = ""
	generate_button.disabled = true
	stop_resume_button.disabled = false
	stop_resume_button.text = "Stop"
	AIOperations.generate_game_world(prompt)

func _on_stop_resume_pressed():
	if AIOperations.is_paused():
		AIOperations.resume_generation()
	else:
		AIOperations.stop_generation()

func _on_generation_paused():
	stop_resume_button.text = "Resume"

func _on_generation_resumed():
	stop_resume_button.text = "Stop"

func _on_generation_progress(msg: String):
	status_label.text += msg + "\n"
	
func _on_stage_changed(stage: int):
	# AIOperations.GenerationStage { NONE, WORLD_NARRATIVE, WORLD_ZONES, WORLD_POKEDEX }
	if stage == 1:
		progress_bar.value = 10
	elif stage == 2:
		progress_bar.value = 40
	elif stage == 3:
		progress_bar.value = 70

func _on_world_generated(world: GameWorldData):
	progress_bar.value = 100
	status_label.text += "\n>> Successfully generated: " + world.name + "\n"
	generate_button.disabled = false
	stop_resume_button.disabled = true
	stop_resume_button.text = "Stop"
	view_world_button.disabled = false
	current_generated_world = world

	# Save the generated world to disk automatically
	AssetManager.save_game_world(world)

func _on_error(msg: String):
	progress_bar.value = 0
	status_label.text += "\n[color=red]ERROR: " + msg + "[/color]\n"
	generate_button.disabled = false
	stop_resume_button.disabled = true
	stop_resume_button.text = "Stop"

func _on_back_pressed():
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")
	
func _on_view_world_pressed():
	# Placeholder for full world viewer
	pass

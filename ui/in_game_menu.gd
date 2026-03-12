extends Control

signal save_requested
signal resume_requested

@onready var resume_btn = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/ResumeBtn
@onready var save_btn = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/SaveBtn
@onready var main_menu_btn = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/MainMenuBtn
@onready var status_label = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/StatusLabel

func _ready():
	hide()
	resume_btn.pressed.connect(_on_resume_pressed)
	save_btn.pressed.connect(_on_save_pressed)
	main_menu_btn.pressed.connect(_on_main_menu_pressed)

func open_menu():
	status_label.text = ""
	show()
	GameManager.is_in_dialogue = true # Pause player movement

func close_menu():
	hide()
	GameManager.is_in_dialogue = false # Unpause movement
	resume_requested.emit()

func _input(event):
	if event.is_action_pressed("ui_cancel") and visible:
		close_menu()
		get_viewport().set_input_as_handled()

func _on_resume_pressed():
	close_menu()

func _on_save_pressed():
	status_label.text = "Saving..."
	save_requested.emit()
	
func show_save_success():
	status_label.text = "[color=green]Game Saved Successfully![/color]"
	status_label.parse_bbcode() if status_label is RichTextLabel else null # Label doesn't support BBCode by default usually, but we can just use plain text or switch to RichTextLabel. Wait, it's a Label.
	status_label.text = "Game Saved Successfully!"
	status_label.add_theme_color_override("font_color", Color.GREEN)

func _on_main_menu_pressed():
	GameManager.is_in_dialogue = false
	get_tree().change_scene_to_file("res://ui/main_menu.tscn")

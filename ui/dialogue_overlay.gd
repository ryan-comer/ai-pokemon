extends CanvasLayer

@onready var panel = $PanelContainer
@onready var label = $PanelContainer/MarginContainer/RichTextLabel
@onready var click_button = $ClickButton

signal dialogue_finished

func _ready():
	hide()
	click_button.pressed.connect(_on_click_button_pressed)
	
func show_dialogue(text: String) -> void:
	label.text = text
	show()

func _on_click_button_pressed():
	hide()
	dialogue_finished.emit()

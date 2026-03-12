extends Control

@onready var quest_list = $PanelContainer/MarginContainer/VBoxContainer/ScrollContainer/QuestList
@onready var close_btn = $PanelContainer/MarginContainer/VBoxContainer/CloseBtn

func _ready():
	close_btn.pressed.connect(hide)
	EventBus.on_quests_updated.connect(_refresh_quests)
	hide()

func open_log():
	_refresh_quests()
	show()

func _refresh_quests():
	for child in quest_list.get_children():
		child.queue_free()
		
	if not GameManager.current_save:
		return
		
	var active = GameManager.current_save.active_quests
	var completed = GameManager.current_save.completed_quests
	
	_add_header("Active Quests")
	if active.is_empty():
		_add_text("No active quests right now.")
	else:
		for q in active:
			_add_quest_item(q, false)
			
	_add_header("Completed Quests")
	if completed.is_empty():
		_add_text("No completed quests yet.")
	else:
		for q in completed:
			_add_quest_item(q, true)

func _add_header(text: String):
	var lbl = Label.new()
	lbl.text = "\n" + text
	lbl.add_theme_font_size_override("font_size", 18)
	lbl.add_theme_color_override("font_color", Color(1, 1, 0)) # Yellow
	quest_list.add_child(lbl)

func _add_text(text: String):
	var lbl = Label.new()
	lbl.text = "  " + text
	lbl.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	quest_list.add_child(lbl)

func _add_quest_item(q: Dictionary, is_completed: bool):
	var vb = VBoxContainer.new()
	
	var title = Label.new()
	title.text = "• " + q.get("title", "Unknown Quest")
	if is_completed:
		title.add_theme_color_override("font_color", Color(0.5, 0.8, 0.5)) # Green
	else:
		title.add_theme_color_override("font_color", Color(1, 1, 1))
	title.add_theme_font_size_override("font_size", 16)
	
	var desc = RichTextLabel.new()
	desc.text = q.get("description", "No description.")
	desc.fit_content = true
	desc.custom_minimum_size = Vector2(0, 20)
	if is_completed:
		desc.add_theme_color_override("default_color", Color(0.6, 0.6, 0.6))
	else:
		desc.add_theme_color_override("default_color", Color(0.9, 0.9, 0.9))
		
	# Margin indent
	var mc = MarginContainer.new()
	mc.add_theme_constant_override("margin_left", 20)
	mc.add_child(desc)
	
	vb.add_child(title)
	vb.add_child(mc)
	
	quest_list.add_child(vb)

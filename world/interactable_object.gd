class_name InteractableObject
extends StaticBody2D

@onready var sprite: Sprite2D = $Sprite2D

var data: ObjectData

signal object_clicked(obj_instance: Node2D)

func _ready():
	pass

func setup(obj_data: ObjectData):
	data = obj_data
	z_index = 4 # Slightly below NPCs
	
	var label = get_node_or_null("Label")
	if label:
		label.text = data.name
		
	if data.image_texture:
		sprite.texture = data.image_texture
		
		# Crop to used rect (remove transparent padding from ComfyUI output)
		var img = data.image_texture.get_image()
		var used_rect = img.get_used_rect()
		
		if used_rect.has_area() and used_rect.size.x > 0 and used_rect.size.y > 0:
			var cropped = Image.create(used_rect.size.x, used_rect.size.y, false, img.get_format())
			cropped.blit_rect(img, used_rect, Vector2i.ZERO)
			
			var new_tex = ImageTexture.create_from_image(cropped)
			sprite.texture = new_tex
			
			var sy = 64.0 / float(cropped.get_height())
			sprite.scale = Vector2(sy, sy)
		else:
			var default_sy = 64.0 / float(img.get_height() if img.get_height() > 0 else 64.0)
			sprite.scale = Vector2(default_sy, default_sy)
	else:
		# Fallback placeholder
		var placeholder = PlaceholderTexture2D.new()
		placeholder.size = Vector2(64, 64)
		sprite.texture = placeholder
		sprite.modulate = Color.CORNFLOWER_BLUE

func _input_event(viewport: Viewport, event: InputEvent, shape_idx: int):
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		object_clicked.emit(self)

class_name NPC
extends StaticBody2D

@onready var sprite: Sprite2D = $Sprite2D

var data: NpcData

var timer: float = 0.0
var move_interval: float = 2.0
var start_pos: Vector2
var moving: bool = false
var target_pos: Vector2
var is_talking: bool = false

signal npc_clicked(npc_instance: Node2D)

func _ready():
	start_pos = global_position

func setup(npc_data: NpcData):
	data = npc_data
	z_index = 5 # Ensure it draws above the ground tiles
	
	var label = get_node_or_null("Label")
	if label:
		label.text = data.name
		
	if data.image_texture:
		sprite.texture = data.image_texture
		
		var tex_h = sprite.texture.get_height()
		if tex_h > 0:
			var h_pixels = 64.0
			var sy = h_pixels / float(tex_h)
			sprite.scale = Vector2(sy, sy)
		else:
			sprite.scale = Vector2(1,1)
			
		# ComfyUI often spits out a 512x512 image centered. 
		# If the background is removed but not cropped, the scale makes it tiny.
		# Let's crop it here before assigning to texture, or adjust the scale based on used rect.
		var img = data.image_texture.get_image()
		var used_rect = img.get_used_rect()
		
		# If somehow the image has no used rect (e.g. completely invisible or bugged), fallback to default scaling
		if used_rect.has_area() and used_rect.size.x > 0 and used_rect.size.y > 0:
			var cropped = Image.create(used_rect.size.x, used_rect.size.y, false, img.get_format())
			cropped.blit_rect(img, used_rect, Vector2i.ZERO)
			
			var new_tex = ImageTexture.create_from_image(cropped)
			sprite.texture = new_tex
			
			var sy2 = 64.0 / float(cropped.get_height())
			sprite.scale = Vector2(sy2, sy2)
		else:
			var default_sy = 64.0 / float(img.get_height() if img.get_height() > 0 else 64.0)
			sprite.scale = Vector2(default_sy, default_sy)
	else:
		# Fallback if there is NO image texture data whatsoever
		var placeholder = PlaceholderTexture2D.new()
		placeholder.size = Vector2(64, 64)
		sprite.texture = placeholder
		sprite.modulate = Color.REBECCA_PURPLE
			
	# Add an interaction area later if needed for dialog

func _input_event(viewport: Viewport, event: InputEvent, shape_idx: int):
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		npc_clicked.emit(self)

func _process(delta: float):
	if data == null: return
	if is_talking: return
	
	if data.movement_type == "wander":
		if moving:
			global_position = global_position.move_toward(target_pos, delta * 30.0)
			if global_position.distance_to(target_pos) < 1.0:
				moving = false
		else:
			timer -= delta
			if timer <= 0:
				timer = move_interval + randf() * 2.0
				_pick_new_target()
				
	elif data.movement_type == "spin":
		timer -= delta
		if timer <= 0:
			timer = 1.0
			var angles = [0, 90, 180, 270]
			rotation_degrees = angles.pick_random()

func _pick_new_target():
	if data.wander_radius <= 0: return
	
	var r = data.wander_radius * 64.0 # pixels
	var offset = Vector2(randf_range(-r, r), randf_range(-r, r))
	target_pos = start_pos + offset
	moving = true

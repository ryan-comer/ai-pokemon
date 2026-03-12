extends CharacterBody2D

signal player_stepped

const SPEED = 250.0
var accumulated_distance: float = 0.0

func _physics_process(delta):
	if GameManager.is_in_dialogue:
		velocity = Vector2.ZERO
		move_and_slide()
		return
		
	var dir = Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_A) or Input.is_action_pressed("ui_left"): dir.x -= 1
	if Input.is_physical_key_pressed(KEY_D) or Input.is_action_pressed("ui_right"): dir.x += 1
	if Input.is_physical_key_pressed(KEY_W) or Input.is_action_pressed("ui_up"): dir.y -= 1
	if Input.is_physical_key_pressed(KEY_S) or Input.is_action_pressed("ui_down"): dir.y += 1
	
	var direction = dir.normalized()
	
	if direction:
		velocity = direction * SPEED
		accumulated_distance += velocity.length() * delta
		if accumulated_distance >= 64.0:
			accumulated_distance -= 64.0
			player_stepped.emit()
	else:
		velocity = Vector2.ZERO

	move_and_slide()

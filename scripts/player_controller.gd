extends CharacterBody3D

enum MoveMode { SIDE_SCROLL }

@export var move_mode: MoveMode = MoveMode.SIDE_SCROLL
@export var move_speed := 5.0
@export var jump_velocity := 4.5

var _frame_count := 0

func _physics_process(delta: float) -> void:
	match move_mode:
		MoveMode.SIDE_SCROLL:
			_physics_side_scroll(delta)
	_frame_count += 1

func _physics_side_scroll(delta: float) -> void:
	if not is_on_floor():
		velocity += get_gravity() * delta

	var input_x := Input.get_axis("move_left", "move_right")
	velocity.x = input_x * move_speed
	velocity.z = 0.0

	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	move_and_slide()

	if _frame_count % 60 == 0:
		print("player pos: ", global_position)

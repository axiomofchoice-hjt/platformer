extends CharacterBody3D

@export var move_speed := 5.0
@export var jump_velocity := 4.5

var _frame_count := 0

func _ready() -> void:
	print("player ready at ", global_position)

func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity += get_gravity() * delta

	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	if direction:
		velocity.x = direction.x * move_speed
		velocity.z = direction.z * move_speed
	else:
		velocity.x = move_toward(velocity.x, 0, move_speed)
		velocity.z = move_toward(velocity.z, 0, move_speed)

	move_and_slide()

	_frame_count += 1
	if _frame_count % 60 == 0:
		print("player pos: ", global_position)

func move_forward(distance: float) -> void:
	global_position -= transform.basis.z * distance

func jump() -> void:
	if is_on_floor():
		velocity.y = jump_velocity

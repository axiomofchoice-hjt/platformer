extends CharacterBody3D

@export var move_speed := 5.0
@export var jump_velocity := 4.5
@export var mouse_sensitivity := 0.002
@export var max_step_height := 0.3
@export var camera_path: NodePath = NodePath("Camera3D")

var _camera: Camera3D

func _ready() -> void:
	_camera = get_node_or_null(camera_path) as Camera3D
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		apply_mouse_look(event.relative)

func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity += get_gravity() * delta

	var dir := get_movement_input()
	velocity.x = dir.x * move_speed
	velocity.z = dir.y * move_speed

	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	if is_on_floor() and Vector2(velocity.x, velocity.z).length() > 0.01:
		_try_step_up()

	move_and_slide()

func _try_step_up() -> void:
	var space := get_world_3d().direct_space_state
	var dir := Vector2(velocity.x, velocity.z).normalized()
	var probe_pos := global_position + Vector3(dir.x, 0, dir.y) * 0.6
	var query := PhysicsRayQueryParameters3D.create(
		probe_pos + Vector3(0, max_step_height + 0.15, 0),
		probe_pos + Vector3(0, -0.15, 0)
	)
	query.exclude = [self]
	var hit: Dictionary = space.intersect_ray(query)
	print("DBG step_up: pos=", global_position, " hit_empty=", hit.is_empty())
	if hit.is_empty():
		return
	var step_height: float = hit.position.y - global_position.y
	if step_height <= 0.02 or step_height > max_step_height + 0.01:
		return
	global_position.y += step_height

func get_movement_input() -> Vector2:
	var strafe := Input.get_axis("move_left", "move_right")
	var forward := Input.get_axis("move_back", "move_forward")
	var basis := global_transform.basis
	var dir := basis.x * strafe + -basis.z * forward
	return Vector2(dir.x, dir.z)

func apply_mouse_look(relative: Vector2) -> void:
	rotate_y(-relative.x * mouse_sensitivity)
	if _camera != null:
		_camera.rotation.x = clampf(_camera.rotation.x - relative.y * mouse_sensitivity, -PI / 2.0, PI / 2.0)

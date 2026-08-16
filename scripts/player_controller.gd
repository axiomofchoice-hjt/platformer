extends CharacterBody3D

@export var move_speed := 4.317
@export var jump_velocity := 9.0
@export var gravity := 32.0
@export var mouse_sensitivity := 0.002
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
		velocity.y -= gravity * delta

	var dir := get_movement_input()
	velocity.x = dir.x * move_speed
	velocity.z = dir.y * move_speed

	if Input.is_action_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	move_and_slide()

func get_movement_input() -> Vector2:
	var input_vec := Input.get_vector("move_left", "move_right", "move_back", "move_forward")
	var basis := global_transform.basis
	var dir := basis.x * input_vec.x + -basis.z * input_vec.y
	return Vector2(dir.x, dir.z)

func apply_mouse_look(relative: Vector2) -> void:
	rotate_y(-relative.x * mouse_sensitivity)
	if _camera != null:
		_camera.rotation.x = clampf(_camera.rotation.x - relative.y * mouse_sensitivity, -PI / 2.0, PI / 2.0)

extends GutTest

const PlayerScene := preload("res://scenes/player.tscn")


func _spawn_player() -> CharacterBody3D:
	var player := PlayerScene.instantiate()
	add_child_autofree(player)
	player.global_position = Vector3.ZERO
	return player


func test_forward_moves_negative_z() -> void:
	var player := _spawn_player()
	Input.action_press("move_forward")
	await wait_physics_frames(10)
	Input.action_release("move_forward")
	assert_lt(player.global_position.z, 0.0)
	assert_almost_eq(player.global_position.x, 0.0, 0.01)


func test_right_moves_positive_x() -> void:
	var player := _spawn_player()
	Input.action_press("move_right")
	await wait_physics_frames(10)
	Input.action_release("move_right")
	assert_gt(player.global_position.x, 0.0)
	assert_almost_eq(player.global_position.z, 0.0, 0.01)


func test_yaw_rotates_movement_direction() -> void:
	var player := _spawn_player()
	player.rotate_y(-PI / 2.0)
	Input.action_press("move_forward")
	var dir: Vector2 = player.get_movement_input()
	assert_gt(dir.x, 0.9)
	assert_almost_eq(dir.y, 0.0, 0.001)
	await wait_physics_frames(10)
	Input.action_release("move_forward")
	assert_gt(player.global_position.x, 0.0)


func test_jump_applies_velocity() -> void:
	var player := _spawn_player()
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(10, 1, 10)
	shape.shape = box
	floor_body.add_child(shape)
	add_child_autofree(floor_body)
	floor_body.position = Vector3(0, -1, 0)
	player.position = Vector3(0, -0.5, 0)
	await wait_physics_frames(10)
	Input.action_press("jump")
	await wait_physics_frames(1)
	Input.action_release("jump")
	assert_gt(player.velocity.y, 0.0)


func test_gravity_applies() -> void:
	var player := _spawn_player()
	player.global_position = Vector3(0, 5, 0)
	await wait_physics_frames(5)
	assert_lt(player.global_position.y, 5.0)


func test_camera_is_child_at_eye_height() -> void:
	var player := _spawn_player()
	player.global_position = Vector3(3, 0, -2)
	var cam: Camera3D = player.get_node("Camera3D")
	assert_not_null(cam)
	assert_almost_eq(cam.global_position.y, 1.7, 0.01)


func test_pitch_clamped() -> void:
	var player := _spawn_player()
	player.apply_mouse_look(Vector2(0, 1000))
	player.apply_mouse_look(Vector2(0, 1000))
	var cam: Camera3D = player.get_node("Camera3D")
	assert_lte(cam.rotation.x, PI / 2.0 + 0.001)
	player.apply_mouse_look(Vector2(0, -1000))
	player.apply_mouse_look(Vector2(0, -1000))
	assert_gte(cam.rotation.x, -PI / 2.0 - 0.001)


func test_walks_up_low_step() -> void:
	var player := _spawn_player()
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(10, 1, 10)
	shape.shape = box
	floor_body.add_child(shape)
	add_child_autofree(floor_body)
	floor_body.position = Vector3(0, -0.5, 0)

	var step_body := StaticBody3D.new()
	var step_shape := CollisionShape3D.new()
	var step_box := BoxShape3D.new()
	step_box.size = Vector3(2, 0.3, 2)
	step_shape.shape = step_box
	step_body.add_child(step_shape)
	add_child_autofree(step_body)
	step_body.position = Vector3(0, 0.15, -3)

	player.position = Vector3(0, 0, 0)
	await wait_physics_frames(5)
	Input.action_press("move_forward")
	await wait_physics_frames(30)
	Input.action_release("move_forward")
	assert_almost_eq(player.global_position.y, 0.3, 0.15)
	assert_lt(player.global_position.z, -1.5)


func test_high_step_blocks_walk_up() -> void:
	var player := _spawn_player()
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(10, 1, 10)
	shape.shape = box
	floor_body.add_child(shape)
	add_child_autofree(floor_body)
	floor_body.position = Vector3(0, -0.5, 0)

	var step_body := StaticBody3D.new()
	var step_shape := CollisionShape3D.new()
	var step_box := BoxShape3D.new()
	step_box.size = Vector3(2, 0.5, 2)
	step_shape.shape = step_box
	step_body.add_child(step_shape)
	add_child_autofree(step_body)
	step_body.position = Vector3(0, 0.25, -3)

	player.position = Vector3(0, 0, 0)
	await wait_physics_frames(5)
	Input.action_press("move_forward")
	await wait_physics_frames(60)
	Input.action_release("move_forward")
	assert_almost_eq(player.global_position.y, 0.0, 0.1)
	assert_gt(player.global_position.z, -2.0)


func test_mouse_look_rotates_yaw() -> void:
	var player := _spawn_player()
	var yaw_before := player.rotation.y
	player.apply_mouse_look(Vector2(100, 0))
	assert_ne(player.rotation.y, yaw_before)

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
	assert_almost_eq(cam.global_position.y, 1.62, 0.01)


func test_pitch_clamped() -> void:
	var player := _spawn_player()
	player.apply_mouse_look(Vector2(0, 1000))
	player.apply_mouse_look(Vector2(0, 1000))
	assert_lte(player.view_pitch(), PI / 2.0 + 0.001)
	player.apply_mouse_look(Vector2(0, -1000))
	player.apply_mouse_look(Vector2(0, -1000))
	assert_gte(player.view_pitch(), -PI / 2.0 - 0.001)
	# 相机是在渲染帧里被摆到该俯角的（位置取插值后的玩家位置，朝向用即时输入）
	assert_true(await wait_for_frame(player, 8), "等待相机跟上俯角超时")
	var cam: Camera3D = player.get_node("Camera3D")
	assert_almost_eq(cam.rotation.x, player.view_pitch(), 0.01, "相机俯角应等于 view_pitch")


func wait_for_frame(player: CharacterBody3D, max_frames: int) -> bool:
	for i in max_frames:
		await wait_process_frames(1)
		var cam: Camera3D = player.get_node("Camera3D")
		if absf(cam.rotation.x - player.view_pitch()) < 0.01:
			return true
	return false


func test_mouse_look_rotates_yaw() -> void:
	var player := _spawn_player()
	var yaw_before := player.rotation.y
	player.apply_mouse_look(Vector2(100, 0))
	assert_ne(player.rotation.y, yaw_before)


func test_jump_height_matches_design_target() -> void:
	# gravity 与 jump_velocity 必须配套：跳高 v²/2g 要保持在 ~1.25m。
	# 单纯调重力会让跳高跟着漂，进而影响 1.0m 平台的可跳性与弹跳方块手感。
	var player := _spawn_player()
	var gravity: float = player.get("gravity")
	var jump_velocity: float = player.get("jump_velocity")
	assert_almost_eq(jump_velocity * jump_velocity / (2.0 * gravity), 1.25, 0.03)

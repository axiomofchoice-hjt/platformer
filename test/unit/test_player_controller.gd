extends GutTest

const PlayerScene := preload("res://scenes/player.tscn")


func test_side_scroll_moves_x_and_locks_z() -> void:
	var player := PlayerScene.instantiate()
	add_child_autofree(player)
	player.global_position = Vector3.ZERO
	Input.action_press("move_right")
	await wait_physics_frames(10)
	Input.action_release("move_right")
	assert_gt(player.global_position.x, 0.0)
	assert_eq(player.global_position.z, 0.0)


func test_side_scroll_jump_applies_velocity() -> void:
	var player := PlayerScene.instantiate()
	add_child_autofree(player)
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
	var player := PlayerScene.instantiate()
	add_child_autofree(player)
	player.global_position = Vector3(0, 5, 0)
	await wait_physics_frames(5)
	assert_lt(player.global_position.y, 5.0)

extends GutTest

const LevelScene := preload("res://scenes/levels/level_side.tscn")


func test_level_loads_and_player_spawns_on_floor() -> void:
	var level := LevelScene.instantiate()
	add_child_autofree(level)
	await wait_physics_frames(10)
	var player: CharacterBody3D = level.get_node("Player")
	assert_not_null(player)
	assert_almost_eq(player.global_position.x, -13.0, 0.5)
	assert_almost_eq(player.global_position.y, 0.0, 0.05)
	assert_true(player.is_on_floor())


func test_falling_into_pit_respawns() -> void:
	var level := LevelScene.instantiate()
	add_child_autofree(level)
	var player: CharacterBody3D = level.get_node("Player")
	await wait_physics_frames(3)
	player.global_position = Vector3(-11, -12, 0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(5)
	assert_gt(player.global_position.y, -9.0)
	assert_almost_eq(player.global_position.x, -13.0, 0.5)


func test_reaching_goal_completes_level() -> void:
	var level := LevelScene.instantiate()
	add_child_autofree(level)
	watch_signals(level)
	var player: CharacterBody3D = level.get_node("Player")
	player.global_position = Vector3(17.5, 1.5, 0)
	player.velocity = Vector3.ZERO
	await wait_physics_frames(3)
	assert_signal_emitted(level, "level_complete")


func test_camera_follows_player() -> void:
	var level := LevelScene.instantiate()
	add_child_autofree(level)
	var player: CharacterBody3D = level.get_node("Player")
	var cam: Camera3D = level.get_node("Camera3D")
	Input.action_press("move_right")
	await wait_physics_frames(60)
	Input.action_release("move_right")
	assert_gt(player.global_position.x, -13.0)
	assert_almost_eq(cam.global_position.x, player.global_position.x, 1.0)
	assert_almost_eq(cam.global_position.z, 9.0, 0.01)

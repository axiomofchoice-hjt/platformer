extends GutTest

const PlayerScene := preload("res://scenes/player.tscn")


func test_player_moves_forward() -> void:
	var player := PlayerScene.instantiate()
	add_child_autofree(player)
	player.global_position = Vector3.ZERO
	player.move_forward(2.0)
	assert_eq(player.global_position.z, -2.0)


func test_gravity_applies_over_physics_frames() -> void:
	var player := PlayerScene.instantiate()
	add_child_autofree(player)
	player.global_position = Vector3(0, 5, 0)
	await wait_physics_frames(5)
	assert_lt(player.global_position.y, 5.0)


func test_capsule_lands_on_ground() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child_autofree(main)
	var player: CharacterBody3D = main.get_node("Player")
	await wait_physics_frames(120)
	assert_true(player.is_on_floor())
	assert_almost_eq(player.global_position.y, 0.0, 0.05)

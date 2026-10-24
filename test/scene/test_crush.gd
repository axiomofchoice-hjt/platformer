extends "res://test/scene_case.gd"

## "被两个对向的物体夹住 → 失败"（v0.2.61）的端到端用例。
##
## 判定在 player_controller（胶囊与道具重叠 + 被挤向的那一侧有支撑），失败状态在 chamber_01
## （压停玩家、红屏、按 R 重开）。这里量的是**行为**：什么情况该判死、什么情况不该误杀。

const CrateScene := preload("res://scenes/crate.tscn")


func after_each() -> void:
	Input.action_release("move_forward")
	Input.action_release("move_right")
	Input.action_release("jump")


## 方块从 3.5m 落到站着不动的玩家头上 → 失败
func test_a_crate_falling_on_the_player_crushes_him() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(20)
	var crate: RigidBody3D = chamber.get_node("Crate")
	crate.global_position = _player.global_position + Vector3(0.0, 3.5, 0.0)
	crate.linear_velocity = Vector3.ZERO
	crate.angular_velocity = Vector3.ZERO
	await wait_physics_frames(150)

	assert_true(chamber.is_player_dead(), "方块砸在头上应判定被夹住（失败）")
	assert_true(_player.is_dead(), "玩家自己也应处于死亡状态")
	assert_not_null(chamber.get_node_or_null("FailOverlay"), "应出现失败提示层")
	assert_not_null(chamber.get_node_or_null("FailOverlay/Message"), "失败提示里应有文字")


## 靠墙站、被滚球撞 → 失败（墙 + 球，两个对向）
func test_a_ball_rolling_into_the_player_against_a_wall_crushes_him() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(20)
	# v0.2.68 关卡去掉了四边隐形墙，这条夹具自己立一堵墙（内表面 x=-9.75），
	# 玩家贴墙站（胶囊表面离墙 1cm）——测的是"墙 + 球"的夹击判定，不依赖关卡外壳。
	_make_block(Vector3(-10.0, 2.0, 0.0), Vector3(0.5, 4.0, 2.0))
	_player.global_position = Vector3(-9.44, 0.0, 0.0)
	_player.velocity = Vector3.ZERO
	var ball: RigidBody3D = chamber.get_node("Ball")
	ball.global_position = Vector3(-7.4, 0.3, 0.0)
	ball.linear_velocity = Vector3(-8.0, 0.0, 0.0)
	await wait_physics_frames(150)

	assert_true(chamber.is_player_dead(), "被球压在墙上应判定被夹住（失败）")


## 死了以后还能转视角（v0.2.62）：失败画面上四处看看，只是不能移动/抓放
func test_the_view_can_still_rotate_after_death() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(20)
	var crate: RigidBody3D = chamber.get_node("Crate")
	crate.global_position = _player.global_position + Vector3(0.0, 3.5, 0.0)
	crate.linear_velocity = Vector3.ZERO
	await wait_physics_frames(150)
	assert_true(chamber.is_player_dead(), "先确认已经判死（否则这条用例测的是活人）")

	var yaw0: float = _player.rotation.y
	var event := InputEventMouseMotion.new()
	event.relative = Vector2(200.0, 0.0)
	Input.parse_input_event(event)
	await wait_physics_frames(2)
	assert_ne(_player.rotation.y, yaw0,
		"死亡后鼠标仍应能转视角（实测 Δyaw=%.3f rad）" % (_player.rotation.y - yaw0))


## 对照①：在空地上走过去顶方块（只有地面一条支撑，不构成"对向"）→ 不能死
func test_walking_into_a_crate_in_the_open_does_not_kill_the_player() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(20)
	var crate: RigidBody3D = CrateScene.instantiate()
	crate.position = _player.global_position + Vector3(0.0, 0.5, -1.5)
	add_child_autofree(crate)
	await wait_physics_frames(20)
	Input.action_press("move_forward")
	await wait_physics_frames(120)
	Input.action_release("move_forward")

	assert_false(chamber.is_player_dead(), "空地上顶方块不能被判成被夹住")
	assert_false(_player.is_dead())


## 对照②：站在方块上（支撑在脚下、上方没有东西压）→ 不能死
func test_standing_on_a_crate_does_not_kill_the_player() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(20)
	var crate: RigidBody3D = CrateScene.instantiate()
	crate.position = Vector3(-8.0, 0.5, 0.0)
	add_child_autofree(crate)
	_player.global_position = Vector3(-8.0, 1.3, 0.0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(120)

	assert_false(chamber.is_player_dead(), "站在方块上不能被判成被夹住")
	assert_true(_player.is_on_floor(), "玩家应站在方块上")

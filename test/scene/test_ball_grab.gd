extends GutTest

const PlayerScene := preload("res://scenes/player.tscn")
const BallScene := preload("res://scenes/ball.tscn")
const ChamberScene := preload("res://scenes/levels/chamber_01.tscn")

const BALL_DISTANCE := 1.5

var _player: CharacterBody3D
var _ball: RigidBody3D


func after_each() -> void:
	# 防止某个用例中途失败导致"按住"状态泄漏到其它用例
	Input.action_release("grab")


func _make_floor() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(20, 1, 20)
	shape.shape = box
	floor_body.add_child(shape)
	add_child_autofree(floor_body)
	floor_body.position = Vector3(0, -0.5, 0)  # 顶面 y=0


func _setup() -> void:
	_make_floor()
	_player = PlayerScene.instantiate()
	add_child_autofree(_player)
	_player.global_position = Vector3(0, 0.05, 0)
	_ball = BallScene.instantiate()
	add_child_autofree(_ball)
	_ball.global_position = Vector3(0, 0.2, -BALL_DISTANCE)
	await wait_physics_frames(20)


## 让相机（以及挂在它下面的抓取射线）指向目标
func _aim_at(player: CharacterBody3D, target: Vector3) -> void:
	var cam: Camera3D = player.get_node("Camera3D")
	var to_target := target - cam.global_position
	cam.rotation.x = atan2(to_target.y, -to_target.z)


func _camera_local(player: CharacterBody3D, world_pos: Vector3) -> Vector3:
	var cam: Camera3D = player.get_node("Camera3D")
	return cam.global_transform.affine_inverse() * world_pos


func _hold_offset(player: CharacterBody3D) -> Vector3:
	return player.get("hold_offset")


func test_ball_is_in_grabbable_group() -> void:
	await _setup()
	assert_true(_ball.is_in_group(Ball.GROUP))


func test_try_grab_succeeds_when_aiming_at_ball() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	assert_true(_player.try_grab(), "瞄准球时应抓取成功")
	assert_true(_player.is_holding())
	assert_true(_ball.freeze, "抓取后应冻结物理，否则会抖动/掉落")


func test_try_grab_fails_when_ball_out_of_range() -> void:
	await _setup()
	_ball.global_position = Vector3(0, 0.2, -6.0)  # 超过 grab_range=2.5
	await wait_physics_frames(3)
	_aim_at(_player, _ball.global_position)
	assert_false(_player.try_grab(), "超出抓取距离不应抓到")
	assert_false(_player.is_holding())


func test_try_grab_fails_when_aiming_at_nothing() -> void:
	await _setup()
	var cam: Camera3D = _player.get_node("Camera3D")
	cam.rotation.x = 0.6  # 抬头，射线打空
	assert_false(_player.try_grab())


func test_held_ball_sits_below_view_center() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	await wait_physics_frames(3)
	assert_true(_player.is_holding(), "按住左键应抓起球")

	var offset := _hold_offset(_player)
	assert_almost_eq(offset.x, 0.0, 0.001, "手持点应在视线水平中央")
	assert_lt(offset.y, 0.0, "手持点应在视线中心下方")

	var local := _camera_local(_player, _ball.global_position)
	assert_almost_eq(local.x, offset.x, 0.01)
	assert_almost_eq(local.y, offset.y, 0.01)
	assert_almost_eq(local.z, offset.z, 0.01)


func test_held_ball_follows_view_direction() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	await wait_physics_frames(3)
	var pos_before := _ball.global_position

	_player.rotate_y(PI / 2.0)  # 原地转身 90°
	await wait_physics_frames(3)

	var offset := _hold_offset(_player)
	var local := _camera_local(_player, _ball.global_position)
	assert_almost_eq(local.distance_to(offset), 0.0, 0.02, "转身后球仍应停在视线中心下方")
	assert_gt(_ball.global_position.distance_to(pos_before), 0.3, "球的世界位置应跟着视角转")


func test_held_ball_does_not_fall_while_held() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	await wait_physics_frames(3)
	var y_after_grab := _ball.global_position.y
	await wait_physics_frames(60)
	assert_almost_eq(_ball.global_position.y, y_after_grab, 0.02, "手持期间不应下坠")


func test_release_drops_ball_and_resumes_physics() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	await wait_physics_frames(5)
	var held_y := _ball.global_position.y

	Input.action_release("grab")
	await wait_physics_frames(3)
	assert_false(_player.is_holding(), "松开左键应放下")
	assert_false(_ball.freeze, "放下后应恢复物理模拟")

	await wait_physics_frames(60)
	assert_lt(_ball.global_position.y, held_y - 0.2, "放下后球应往下掉")


func test_chamber_contains_one_ball() -> void:
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	await wait_physics_frames(2)
	var balls := 0
	for child in chamber.get_children():
		if child is Ball:
			balls += 1
	assert_eq(balls, 1, "关卡里应有 1 个球")


func test_grab_ball_in_level() -> void:
	# 端到端：走到球旁边 -> 低头瞄准 -> 按住左键抓起
	var chamber := ChamberScene.instantiate()
	add_child_autofree(chamber)
	var player: CharacterBody3D = chamber.get_node("Player")
	var ball: RigidBody3D = chamber.get_node("Ball")
	await wait_physics_frames(60)

	player.global_position = Vector3(-8, 0.05, -1.8)
	await wait_physics_frames(5)
	_aim_at(player, ball.global_position)

	Input.action_press("grab")
	await wait_physics_frames(4)
	assert_true(player.is_holding(), "在关卡里应能抓起球")
	assert_true(ball.freeze)


func test_looking_down_while_holding_does_not_push_player_back() -> void:
	# 回归：低头时手持点绕相机会转到玩家身下/身后（视线垂直向下时约在下方 0.8m、
	# 身后 0.25m），正好落进玩家胶囊体。此时冻结的球若仍与玩家碰撞，
	# move_and_slide 会检测到穿插并把玩家顶开——实测被顶退 25m 并从地板挤下去 4.2m。
	# 穿插深度随俯角变化，所以扫一遍俯角，别只测一个角度。
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	await wait_physics_frames(3)
	assert_true(_player.is_holding())

	var cam: Camera3D = _player.get_node("Camera3D")
	for pitch in [0.0, -0.5, -1.0, -1.4, -PI / 2.0]:
		cam.rotation.x = pitch
		var pos_before := _player.global_position
		await wait_physics_frames(25)
		var drift := _player.global_position - pos_before
		assert_lt(Vector2(drift.x, drift.z).length(), 0.05,
			"俯角 %.2f rad 时不应把玩家顶退（实测位移 %s）" % [pitch, str(drift)])
		assert_lt(absf(drift.y), 0.05, "俯角 %.2f rad 时不应把玩家顶起/顶落" % pitch)
	assert_true(_player.is_on_floor(), "玩家应仍站在地面上")
	assert_true(_player.is_holding(), "全程应一直握着球")

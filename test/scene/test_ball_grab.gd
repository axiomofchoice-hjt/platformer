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


func _make_floor(size := Vector3(20, 1, 20)) -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	floor_body.add_child(shape)
	add_child_autofree(floor_body)
	floor_body.position = Vector3(0, -0.5, 0)  # 顶面 y=0


func _make_block(pos: Vector3, size: Vector3) -> void:
	var block := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	block.add_child(shape)
	add_child_autofree(block)
	block.position = pos


func _setup() -> void:
	_make_floor()
	_player = PlayerScene.instantiate()
	add_child_autofree(_player)
	_player.global_position = Vector3(0, 0.05, 0)
	_ball = BallScene.instantiate()
	add_child_autofree(_ball)
	_ball.global_position = Vector3(0, _ball_radius(_ball) + 0.02, -BALL_DISTANCE)
	await wait_physics_frames(20)


## 球半径从碰撞体里读，不写死：以后调球大小测试应自动跟上
func _ball_radius(ball: RigidBody3D) -> float:
	var shape_node: CollisionShape3D = ball.get_node("CollisionShape3D")
	return (shape_node.shape as SphereShape3D).radius


func _player_radius(player: CharacterBody3D) -> float:
	var shape_node: CollisionShape3D = player.get_node("CollisionShape3D")
	return (shape_node.shape as CapsuleShape3D).radius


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


func test_ball_mesh_matches_collision_radius() -> void:
	# 视觉半径与碰撞半径必须一致，否则看起来会浮空/陷进地面；
	# 同时钉住设计尺寸：改球大小应是有意为之（v0.2.9 由 0.2 调大到 0.3m）
	var ball := BallScene.instantiate()
	add_child_autofree(ball)
	await wait_physics_frames(2)
	var shape_node: CollisionShape3D = ball.get_node("CollisionShape3D")
	var mesh := (ball.get_node("MeshInstance3D") as MeshInstance3D).mesh as SphereMesh
	var radius := (shape_node.shape as SphereShape3D).radius
	assert_almost_eq(mesh.radius, radius, 0.001, "网格半径应与碰撞半径一致")
	assert_almost_eq(mesh.height, radius * 2.0, 0.001, "球高应等于直径")
	assert_almost_eq(radius, 0.3, 0.001, "球半径设计值为 0.3m")


func test_ball_rests_on_floor_at_radius_height() -> void:
	# 球心停在离地一个半径处，说明碰撞体与地面接触正常（放宽大小时容易漏改生成高度）
	await _setup()
	var radius := _ball_radius(_ball)
	assert_almost_eq(_ball.global_position.y, radius, 0.03, "球应贴地停在半径高度")


func test_try_grab_succeeds_when_aiming_at_ball() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	assert_true(_player.try_grab(), "瞄准球时应抓取成功")
	assert_true(_player.is_holding())
	assert_true(_ball.freeze, "抓取后应冻结物理，否则会抖动/掉落")


func test_try_grab_fails_when_ball_out_of_range() -> void:
	await _setup()
	_ball.global_position = Vector3(0, _ball_radius(_ball) + 0.02, -6.0)  # 超过 grab_range=2.5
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


func test_player_pushes_ball_on_floor() -> void:
	# 回归：CharacterBody3D 是运动学的，move_and_slide 不会给刚体施力，
	# 不主动推的话球只会把玩家挡住（实测球位移 0.000 且保持睡眠）
	await _setup()
	var z0 := _ball.global_position.z
	Input.action_press("move_forward")
	await wait_physics_frames(60)
	Input.action_release("move_forward")
	assert_lt(_ball.global_position.z, z0 - 0.3,
		"玩家走过去应能把球推走（球位移 %.3f）" % (z0 - _ball.global_position.z))


func test_player_pushes_ball_on_block_top() -> void:
	# 用户遇到的场景：球放在（橙色）方块顶面，玩家也站上去推
	_make_floor()
	_make_block(Vector3(0, 0.5, -2.5), Vector3(4, 1, 4))  # 顶面 y=1.0
	_player = PlayerScene.instantiate()
	add_child_autofree(_player)
	_player.global_position = Vector3(0, 1.05, -1.5)
	_ball = BallScene.instantiate()
	add_child_autofree(_ball)
	_ball.global_position = Vector3(0, 1.0 + _ball_radius(_ball) + 0.02, -3.5)
	await wait_physics_frames(45)
	assert_true(_player.is_on_floor(), "玩家应先站到方块顶面")
	assert_almost_eq(_ball.global_position.y, 1.0 + _ball_radius(_ball), 0.05, "球应停在方块顶面")

	var z0 := _ball.global_position.z
	Input.action_press("move_forward")
	await wait_physics_frames(60)
	Input.action_release("move_forward")
	assert_lt(_ball.global_position.z, z0 - 0.3,
		"方块顶面也应能推动球（球位移 %.3f）" % (z0 - _ball.global_position.z))


func test_standing_still_against_ball_does_not_push_it() -> void:
	_make_floor()
	_ball = BallScene.instantiate()
	add_child_autofree(_ball)
	_ball.global_position = Vector3(0, _ball_radius(_ball) + 0.02, -1.5)
	_player = PlayerScene.instantiate()
	add_child_autofree(_player)
	# 正好贴在球面上（球心 -1.5，间距 = 玩家胶囊半径 + 球半径 + 一点余量）
	_player.global_position = Vector3(
		0, 0.05, -1.5 + _player_radius(_player) + _ball_radius(_ball) + 0.01)
	await wait_physics_frames(60)

	var z0 := _ball.global_position.z
	await wait_physics_frames(60)  # 不给任何输入
	assert_almost_eq(_ball.global_position.z, z0, 0.05, "站着不动不应把球推走")


func test_ball_is_not_treated_as_moving_platform() -> void:
	# 球必须在独立碰撞层（Layer 2），且玩家的 platform_floor_layers 不含该层；
	# 同时玩家仍要能与球碰撞（collision_mask 含 Layer 2）
	await _setup()
	assert_eq(_ball.collision_layer, 2, "球应在独立碰撞层 Layer 2")
	assert_eq(_player.platform_floor_layers & 2, 0, "球所在层不应被当作移动平台")
	assert_ne(_player.collision_mask & 2, 0, "玩家仍应与球碰撞")


func test_walking_into_ball_does_not_launch_player() -> void:
	# 回归：球若被当成"移动平台"，玩家会爬到球上并继承它的速度，
	# 实测被甩到 3.001m 高、离地 74/150 帧、最终 y=-24.41 掉出世界。
	# 地板要够大：推 120 帧玩家走 11.2m，20×20 的地板会自己走出去（那是我第一版的测试 bug）。
	_make_floor(Vector3(80, 1, 80))
	_player = PlayerScene.instantiate()
	add_child_autofree(_player)
	_player.global_position = Vector3(0, 0.05, 0)
	_ball = BallScene.instantiate()
	add_child_autofree(_ball)
	_ball.global_position = Vector3(0, _ball_radius(_ball) + 0.02, -1.5)
	await wait_physics_frames(20)

	var y0 := _player.global_position.y
	var max_rise := 0.0
	var airborne := 0
	Input.action_press("move_forward")
	for i in 120:
		await wait_physics_frames(1)
		max_rise = maxf(max_rise, _player.global_position.y - y0)
		if not _player.is_on_floor():
			airborne += 1
	Input.action_release("move_forward")
	assert_lt(max_rise, 0.1, "走向球不应把玩家抬起来（实测最大上升 %.3f m）" % max_rise)
	assert_lt(airborne, 5, "走向球不应让玩家离地（实测 %d/120 帧）" % airborne)
	assert_gt(_player.global_position.y, -0.5, "玩家不应掉出世界")

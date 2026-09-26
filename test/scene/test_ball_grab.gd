extends GutTest

const PlayerScene := preload("res://scenes/player.tscn")
const BallScene := preload("res://scenes/ball.tscn")
const ChamberScene := preload("res://scenes/levels/chamber_01.tscn")

const BALL_DISTANCE := 1.5

## 探针：在 _process 里量球相对相机的偏差。process_priority 可以决定它跑在玩家
## _process 之前（物理相刚结束的状态）还是之后（渲染器看到的状态）。
## 给了 action 的探针会先执行该动作（用来模拟"输入事件在这一帧改了视角"）。
class AlignmentProbe extends Node:
	var ball: RigidBody3D
	var player: CharacterBody3D
	var action := Callable()
	var acted := false
	var last_dev := 0.0
	var max_dev := 0.0
	var min_dev := INF
	var devs: Array[float] = []

	func _process(_delta: float) -> void:
		if ball == null or not is_instance_valid(ball) or player == null:
			return
		if action.is_valid() and not acted:
			acted = true
			action.call()
		var cam: Camera3D = player.get_node("Camera3D")
		var offset: Vector3 = player.get("hold_offset")
		var local: Vector3 = cam.global_transform.affine_inverse() * ball.global_position
		last_dev = local.distance_to(offset)
		max_dev = maxf(max_dev, last_dev)
		min_dev = minf(min_dev, last_dev)
		devs.append(last_dev)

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


func _setup(floor_size := Vector3(20, 1, 20)) -> void:
	_make_floor(floor_size)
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


func _mean(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var sum := 0.0
	for v in values:
		sum += v
	return sum / values.size()


func _max(values: Array[float]) -> float:
	var m := -INF
	for v in values:
		m = maxf(m, v)
	return m


func _min(values: Array[float]) -> float:
	var m := INF
	for v in values:
		m = minf(m, v)
	return m


func _ball_mesh(ball: RigidBody3D) -> MeshInstance3D:
	return ball.get_node("MeshInstance3D")


## 让相机（以及挂在它下面的抓取射线）指向目标
func _aim_at(player: CharacterBody3D, target: Vector3) -> void:
	var cam: Camera3D = player.get_node("Camera3D")
	var to_target := target - cam.global_position
	# 俯角由脚本掌管（相机每渲染帧会被重摆），所以要通过 set_view_pitch 改
	player.set_view_pitch(atan2(to_target.y, -to_target.z))


func _camera_local(player: CharacterBody3D, world_pos: Vector3) -> Vector3:
	var cam: Camera3D = player.get_node("Camera3D")
	return cam.global_transform.affine_inverse() * world_pos


func _hold_offset(player: CharacterBody3D) -> Vector3:
	return player.get("hold_offset")


## 球是"以固定速度跟向手持点"的，不再瞬移，所以不能只等固定帧数——等到位为止
func _wait_until_in_hand(player: CharacterBody3D, ball: RigidBody3D, max_frames := 240) -> bool:
	for i in max_frames:
		if player.is_holding() and _camera_local(player, ball.global_position).distance_to(
				_hold_offset(player)) < 0.005:
			return true
		await wait_physics_frames(1)
	return false


## 以固定 dt 显式驱动"转视角 + 跟随"（关掉真实 _process），返回最大滞后（m），结果可复现。
## 这样可以精确模拟某个帧率下的表现，不受无头环境实际帧时间影响。
func _turning_lag(omega_deg: float, frames: int) -> float:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	if not await _wait_until_in_hand(_player, _ball):
		assert_true(false, "球没进手里，无法测跟随")
		return -1.0
	# 视角放平：手持点水平分量 0.8m，转视角的切向速度需求 = 0.8 × ω
	_player.set_view_pitch(0.0)
	if not await _wait_until_in_hand(_player, _ball):
		assert_true(false, "视角放平后球没跟上")
		return -1.0

	_player.set_process(false)  # 只由下面显式驱动
	var omega := deg_to_rad(omega_deg)
	var dt := 1.0 / 60.0
	var max_lag := 0.0
	for i in frames:
		await wait_physics_frames(1)
		_player.rotate_y(omega * dt)
		_player._follow_held(dt)
		max_lag = maxf(max_lag, _ball.global_position.distance_to(_player.hold_point()))
	print("      转视角 %.0f °/s（%d 帧 @60Hz）→ 最大滞后 %.4f m" % [omega_deg, frames, max_lag])
	return max_lag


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


func test_hold_follow_is_a_fixed_speed_step() -> void:
	# 跟随语义（用户要求："把球按照一定速度移向它的目标位置"）：
	# 离得远 -> 一步恰好走 hold_follow_speed × delta（恒定速度）；
	# 离得近 -> 一阶滞后指数逼近：走得明显，但永远不"一帧贴到目标点上"
	await _setup()
	_aim_at(_player, _ball.global_position)
	assert_true(_player.try_grab())
	var speed: float = _player.get("hold_follow_speed")
	var target: Vector3 = _player.hold_point()

	_ball.global_position = target + Vector3(5.0, 0.0, 0.0)  # 5m 外，一步到不了
	_player._follow_held(0.1)
	assert_almost_eq(_ball.global_position.distance_to(target), 5.0 - speed * 0.1, 0.001,
		"远处一步应恰好走 speed×delta")

	var near := 0.05
	_ball.global_position = target + Vector3(near, 0.0, 0.0)
	_player._follow_held(0.1)
	var left := _ball.global_position.distance_to(target)
	assert_lt(left, near * 0.5, "滞后应该让它明显朝目标走（实测剩余 %.4f m）" % left)
	assert_gt(left, 0.0, "不该一帧就贴到目标点上——那就回到「粘在视角下面」的效果了")


func test_turning_view_does_not_teleport_held_ball() -> void:
	# 用户反馈：拿起球转视角时球会瞬移（视角里有残影）。修复前 _update_hold 里是
	# global_position = hold_point()，一帧内走完整段弧长；现在每帧位移被 hold_follow_speed 限制
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _ball), "按住左键应把球收进手里")

	# 先把视角放平：俯角下手持点离玩家中轴只有 0.44m，转 180° 位移不够明显；
	# 放平后手持点在身前 0.8m，转身 180° 会把球甩到身后 1.6m 处
	var cam: Camera3D = _player.get_node("Camera3D")
	_player.set_view_pitch(0.0)
	assert_true(await _wait_until_in_hand(_player, _ball), "视角放平后球应跟上")

	_player.rotate_y(PI)  # 原地转身 180°
	var new_target: Vector3 = _player.hold_point()
	var before := _ball.global_position.distance_to(new_target)
	assert_gt(before, 1.0, "转身后手持点应明显远离球，否则这个用例测不出东西")

	await wait_physics_frames(1)  # ≈2 个物理帧，限速下最多走约 0.5m
	var after := _ball.global_position.distance_to(new_target)
	assert_lt(after, before - 0.05, "球应朝手持点移动")
	assert_gt(after, before * 0.25, "一帧内不该走完大半段（那就是瞬移）")
	assert_true(await _wait_until_in_hand(_player, _ball), "球最终仍要跟到手持点")


func test_held_ball_trails_the_view_when_turning() -> void:
	# 用户要求的核心：球要"按一定速度移向目标位置"，而不是固定在视角下面。
	# 所以转视角时它必须真的落后一段（既不能瞬移、也不能贴着不动），
	# 360°/s 时手持点切向速度 ≈ 0.8m × 6.28 rad/s = 5.0 m/s
	var lag := await _turning_lag(360.0, 60)
	assert_gt(lag, 0.02, "转视角时球应明显拖在后面，而不是贴在视角下方（实测最大滞后 %.3f m）" % lag)
	assert_lt(lag, 0.25, "滞后也不该大到跟不上正常转视角（实测最大滞后 %.3f m）" % lag)


func test_held_ball_lags_on_extreme_flick_instead_of_teleporting() -> void:
	# 1800°/s：切向速度需求 0.8 × 31.4 ≈ 25 m/s，远超 hold_follow_speed=7，球必然被甩在后面。
	# 这正是"固定速度"的证据：若是瞬移（global_position = hold_point），滞后会恒等于 0
	var lag := await _turning_lag(1800.0, 30)
	assert_gt(lag, 0.25, "极快甩视角时球应拖在后面而不是瞬移（实测最大滞后 %.3f m）" % lag)


func test_held_ball_casts_no_shadow_while_held() -> void:
	# 回归（用户实测反馈）：走动时"球周围/下方有块深色影子跟着，像阴影残留"。
	# 球离眼睛仅约 0.5m，它的投影会以同样的速度扫过地面，而球自己挡住大半、只露边缘。
	# 手持期间必须关掉球的投影，松手后还原（落回世界里的球影子有用）。
	await _setup()
	assert_gt(_ball_mesh(_ball).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"球默认应投影，否则这个用例测不出东西")

	_aim_at(_player, _ball.global_position)
	assert_true(_player.try_grab())
	assert_eq(_ball_mesh(_ball).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"手持期间球不应投影")

	_player.release()
	assert_gt(_ball_mesh(_ball).cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"松手后应恢复球的投影")


func test_held_ball_shadow_setting_does_not_leak_to_other_objects() -> void:
	# 关投影只应作用于手上那个物体，不能顺手把场景里别的东西也关了
	var block := StaticBody3D.new()
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	block.add_child(mesh)
	add_child_autofree(block)
	var original: int = mesh.cast_shadow

	await _setup()
	_aim_at(_player, _ball.global_position)
	assert_true(_player.try_grab())
	_player.release()
	assert_eq(mesh.cast_shadow, original, "场景里其它物体不该被改动")


func test_held_ball_follow_reacts_in_the_render_phase() -> void:
	# 回归（用户最初的反馈：转视角时球瞬移/有残影）。鼠标转视角在输入事件里改，
	# 落在渲染帧之内、物理帧之间；跟随若只在物理相执行，球就会整整落后一帧的转动量
	# （0.8m × ω/60；300°/s 时约 7cm，在 0.84m 视距上约 9% 屏高）＝ 肉眼可见的重影。
	# 这里把物理处理关掉：物理相不发生时，球仍必须在渲染相里开始跟上。
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _ball), "按住左键应把球收进手里")
	_player.set_view_pitch(0.0)
	assert_true(await _wait_until_in_hand(_player, _ball), "视角放平后球应跟上")

	_player.set_physics_process(false)  # 之后只有渲染相会跑
	_player.rotate_y(deg_to_rad(15.0))  # 模拟输入事件转动了视角
	var before := _camera_local(_player, _ball.global_position).distance_to(_hold_offset(_player))
	assert_gt(before, 0.1, "转 15° 后手持点应明显移动（实测 %.4f m），否则测不出东西" % before)

	await wait_process_frames(1)
	var after := _camera_local(_player, _ball.global_position).distance_to(_hold_offset(_player))
	assert_lt(after, before - 0.00001,
		"渲染相里球就该朝新视角移动（实测 %.4f → %.4f m）" % [before, after])


func test_held_ball_trails_while_walking_and_settles_after_stopping() -> void:
	# 用户要求：球按一定速度移向目标位置，不要固定在视角下面。
	# 所以走动时它应该稳定地拖在后面（有滞后但不会越落越远、也不该抖成残影），停下来再归位。
	# 探针跑在玩家 _process 之后 = 渲染器看到的状态。
	await _setup(Vector3(80, 1, 80))
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _ball), "按住左键应把球收进手里")
	_player.set_view_pitch(0.0)
	assert_true(await _wait_until_in_hand(_player, _ball), "视角放平后球应跟上")

	var probe := AlignmentProbe.new()
	probe.process_priority = 1000
	probe.ball = _ball
	probe.player = _player
	add_child_autofree(probe)

	Input.action_press("move_forward")
	await wait_process_frames(40)
	Input.action_release("move_forward")

	# 只看后半段（前半段是从 0 滞后爬到稳态的过程）
	var steady := probe.devs.slice(probe.devs.size() / 2)
	var walking_lag := _mean(steady)
	var walk_speed: float = _player.get("move_speed")
	assert_gt(walking_lag, 0.02,
		"走动时球应稳定地拖在后面（这正是「按一定速度移向目标」的观感），实测 %.3f m" % walking_lag)
	assert_lt(walking_lag, 0.4,
		"滞后要有上限，不能越落越远（实测 %.3f m）" % walking_lag)
	# 无头环境拿不到渲染插值（物理/渲染帧在这里是突发式的），所以这里只能钉住
	# "纹波不超过一个物理帧的玩家位移"；实机开了物理插值后应当远小于此。
	# 实机实测值由游戏内 F3 写进 platformer_diag.txt。
	var ripple := _max(steady) - _min(steady)
	assert_lt(ripple, walk_speed / 60.0 * 1.5,
		"滞后量的波动不应超过一个物理帧的位移（实测 %.4f m）" % ripple)
	assert_true(await _wait_until_in_hand(_player, _ball), "停下后球应自己归位到手持点")


## 残影排查的关键契约（实测结论，别再被"相机相位差"骗一次）：
## 渲染真正使用的相机变换 `get_camera_transform()` 必须与相机节点变换一致（相机插值被关掉了），
## 否则按节点变换摆好的球会被渲染到另一个画面上——那看起来就是残影。
## 144fps 探针实测两者差值恒为 0.000000m、手持点投影差 0.000px；这里钉成回归用例。
func test_ball_screen_position_matches_the_rendered_camera() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _ball), "按住左键应把球收进手里")

	var cam: Camera3D = _player.get_node("Camera3D")
	assert_almost_eq(cam.global_transform.origin.distance_to(cam.get_camera_transform().origin), 0.0, 0.0001,
		"渲染用的相机姿态必须等于节点姿态（相机 physics_interpolation_mode = OFF）")
	var offset: Vector3 = _player.get("hold_offset")
	var hold_px := cam.unproject_position(cam.get_camera_transform() * offset)
	var node_px := cam.unproject_position(cam.global_transform * offset)
	assert_lt(hold_px.distance_to(node_px), 0.5,
		"手持点的屏幕投影不该因为用哪个相机姿态而差出像素（实测算术差 %.3f px）" % hold_px.distance_to(node_px))
	var ball_px := cam.unproject_position(_ball.global_position)
	assert_lt(ball_px.distance_to(hold_px), maxf(1.0, get_viewport().get_visible_rect().size.y * 0.01),
		"球进手后应落在手持点的屏幕投影上（实测差 %.2f px）" % ball_px.distance_to(hold_px))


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
	_player.set_view_pitch(0.6)  # 抬头，射线打空
	assert_false(_player.try_grab())


func test_held_ball_sits_below_view_center() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _ball), "按住左键应把球收进手里")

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
	assert_true(await _wait_until_in_hand(_player, _ball), "按住左键应把球收进手里")
	var pos_before := _ball.global_position

	_player.rotate_y(PI / 2.0)  # 原地转身 90°
	assert_true(await _wait_until_in_hand(_player, _ball), "转身后球应跟上新的手持点")

	var offset := _hold_offset(_player)
	var local := _camera_local(_player, _ball.global_position)
	assert_almost_eq(local.distance_to(offset), 0.0, 0.02, "转身后球仍应停在视线中心下方")
	assert_gt(_ball.global_position.distance_to(pos_before), 0.3, "球的世界位置应跟着视角转")


func test_held_ball_does_not_fall_while_held() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _ball), "按住左键应把球收进手里")
	var y_after_grab := _ball.global_position.y
	await wait_physics_frames(60)
	assert_almost_eq(_ball.global_position.y, y_after_grab, 0.02, "手持期间不应下坠")


func test_release_drops_ball_and_resumes_physics() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _ball), "按住左键应把球收进手里")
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
		_player.set_view_pitch(pitch)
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

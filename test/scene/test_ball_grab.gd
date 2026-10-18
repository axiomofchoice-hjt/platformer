extends "res://test/scene_case.gd"

## 手持球的全部契约：抓取/放下、跟随语义、在画面里的位置、投影、零力接触、碰撞分层。
##
## 位置类断言用**精确轮廓**（_silhouette_bounds），而不是"球心夹角 + 角半径"：后者是方向圆锥的
## 极值、只对正对着屏幕边缘的方向成立，比真实渲染低 1~2 个百分点屏高（v0.2.19 记录过这笔错账）。

const BALL_DISTANCE := 1.5

## 真机窗口是 16:9（实机 burst 图 2560x1494 ≈ 1.714，比 16:9 略窄：水平视野小一点、右边更紧一点）。
## keep_aspect = KEEP_HEIGHT，所以垂直视野与宽高比无关，底边的判定不吃宽高比。
const WINDOW_ASPECT := 16.0 / 9.0


## 渲染相探针：process_priority = 1000 让它在玩家 _process **之后**采样，也就是渲染器看到的状态。
## 无头 GUT 里不能直接在用例里量：process_frame 信号是在节点 _process **之前**发出的，
## await wait_process_frames(1) 恢复时物理相刚结束、玩家还没重摆相机和球——那时量到的
## "球落后 0.0937m" 是相位差，不是玩家看到的东西（v0.2.12 记录的相位契约）。
class RenderPhaseProbe extends Node:
	var ball: RigidBody3D
	var player: CharacterBody3D
	var cam: Camera3D
	var offset := Vector3.ZERO
	var max_local_dev := 0.0
	var screen_px: Array[float] = []

	func _process(_delta: float) -> void:
		if ball == null or not is_instance_valid(ball) or player == null or cam == null:
			return
		var local: Vector3 = cam.global_transform.affine_inverse() * ball.global_position
		max_local_dev = maxf(max_local_dev, local.distance_to(offset))
		screen_px.append(cam.unproject_position(ball.global_position).distance_to(
			cam.unproject_position(cam.global_transform * offset)))


func after_each() -> void:
	# 防止某个用例中途失败导致"按住"状态泄漏到其它用例
	Input.action_release("grab")
	Input.action_release("move_forward")
	Input.action_release("jump")


# --- 夹具 ---------------------------------------------------------------------

## 地板 + 玩家站原点 + 球在正前方 1.5m 的地面上
func _setup(floor_size := Vector3(20, 1, 20)) -> void:
	_make_floor(floor_size)
	_spawn_player(Vector3(0, 0.05, 0))
	_spawn_ball(Vector3(0, 0, -BALL_DISTANCE))
	_ball.global_position.y = _ball_radius(_ball) + 0.02
	await wait_physics_frames(20)


## 拿起正前方的球：瞄准 -> 单击左键 -> 等它限速飞进手里
func _grab_ball() -> void:
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	assert_true(await _wait_until_in_hand(_player, _ball), "单击左键应把球拿起来")


## 再单击一次左键。空手时是拿起、手里有球时是精确放置（条件不满足就什么都不做），
## 所以这里只是制造一次新的"按下"事件，语义由用例自己判断。
func _click_again() -> void:
	Input.action_release("grab")
	Input.action_press("grab")


## 把球搬到远超 grab_range 的地方（z = -6），等物理稳定。两条"够不着"的用例共用。
func _move_ball_far_away() -> void:
	_ball.global_position = Vector3(0, _ball_radius(_ball) + 0.02, -6.0)
	await wait_physics_frames(3)


## 把球摆到「球心距相机 center_distance」处的地板上（水平距离由 _horizontal_distance_for 反算），
## 等物理稳定、瞄准之后返回实测的球心距离。两条 grab_range 边界用例共用，保证两边摆法一致。
func _place_ball_at_center_distance(center_distance: float) -> float:
	_ball.global_position = Vector3(0, _ball_radius(_ball) + 0.02,
		-_horizontal_distance_for(center_distance))
	await wait_physics_frames(3)
	_aim_at(_player, _ball.global_position)
	await wait_physics_frames(2)
	return (_ball.global_position
		- (_player.get_node("Camera3D") as Camera3D).global_position).length()


# --- 球的尺寸与静止 -----------------------------------------------------------

func test_ball_mesh_matches_collision_radius() -> void:
	# 视觉半径与碰撞半径必须一致，否则看起来会浮空/陷进地面；
	# 同时钉住设计尺寸：改球大小应是有意为之（v0.2.9 由 0.2 调大到 0.3m）
	var ball := _spawn_ball()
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
	assert_almost_eq(_ball.global_position.y, _ball_radius(_ball), 0.03, "球应贴地停在半径高度")


# --- 跟随语义（"按一定速度移向目标位置"）--------------------------------------

func test_hold_follow_is_a_fixed_speed_step() -> void:
	# 离得远 -> 一步恰好走 hold_follow_speed × delta（恒定速度）；
	# 离得近 -> 一阶滞后指数逼近：走得明显，但永远不"一帧贴到目标点上"
	await _setup()
	_aim_at(_player, _ball.global_position)
	assert_true(_player.try_grab())
	var speed: float = _player.get("hold_follow_speed")
	var target: Vector3 = _hold_offset(_player)

	_player._held_local = target + Vector3(5.0, 0.0, 0.0)  # 5m 外，一步到不了
	_player._follow_held(0.1)
	assert_almost_eq(_player.held_local_deviation(), 5.0 - speed * 0.1, 0.001,
		"远处一步应恰好走 speed×delta")

	var near := 0.05
	_player._held_local = target + Vector3(near, 0.0, 0.0)
	_player._follow_held(0.1)
	var left: float = _player.held_local_deviation()
	assert_lt(left, near * 0.5, "滞后应该让它明显朝目标走（实测剩余 %.4f m）" % left)
	assert_gt(left, 0.0, "不该一帧就贴到目标点上——那就回到「粘在视角下面」的效果了")
	# 局部偏移必须真的落到世界位置上，否则球只是内部状态在动
	assert_almost_eq(_ball.global_position.distance_to(_player.hold_point()), left, 0.001,
		"世界位置应当等于「相机变换 × 局部偏移」")


func test_grab_approach_is_speed_limited_not_a_teleport() -> void:
	# 用户要求"不要瞬移"。抓起 2m 外的球之后，第一帧只该走 hold_follow_speed × dt，
	# 而且要好几帧才到手里（这正是玩家要看到的"以固定速度飞过来"）。
	await _setup()
	var speed: float = _player.get("hold_follow_speed")
	_ball.global_position = _player.get_node("Camera3D").global_position + Vector3(0, 0, -2.0)
	_ball.linear_velocity = Vector3.ZERO
	await wait_physics_frames(1)
	Input.action_press("grab")  # 单击左键 = 拿起
	await wait_physics_frames(1)
	assert_true(_player.is_holding(), "单击左键应把正前方的球拿起来")
	_player.set_process(false)  # 之后由本用例显式驱动跟随，速度才量得准
	# 球在相机前 2m，手持点在相机右前下方：偏差 ≈ |(0.5, 0.38, -1.2)| ≈ 1.35m
	var start_dev: float = _player.held_local_deviation()
	assert_gt(start_dev, 1.0, "起步时球应离手持点很远（实测 %.3f m）" % start_dev)

	_player._follow_held(1.0 / 60.0)
	assert_almost_eq(_player.held_local_deviation(), start_dev - speed / 60.0, 0.01,
		"第一帧只该走 speed×dt（实测走到 %.4f m）" % _player.held_local_deviation())
	assert_gt(_player.held_local_deviation(), 0.1, "一帧不该走完全程（那就是瞬移）")
	_player.set_process(true)
	assert_true(await _wait_until_in_hand(_player, _ball), "球最终要飞进手里")


## 以固定 dt 显式驱动"转视角 + 跟随"（关掉真实 _process），返回转视角期间球在**相机坐标系**里的
## 最大偏差（m），结果可复现。设计上手持目标就存在于相机坐标系里，所以转视角不该让球离开手持点
## —— 这个值应当 ≈ 0（变大了就说明球又在画面里滑了，那正是用户看到的"残影"）。
func _max_local_dev_while_turning(omega_deg: float, frames: int) -> float:
	await _setup()
	await _grab_ball()
	_player.set_view_pitch(0.0)
	if not await _wait_until_in_hand(_player, _ball):
		assert_true(false, "视角放平后球没跟上")
		return -1.0

	_player.set_process(false)  # 只由下面显式驱动
	var omega := deg_to_rad(omega_deg)
	var dt := 1.0 / 60.0
	var max_dev := 0.0
	for i in frames:
		await wait_physics_frames(1)
		_player.rotate_y(omega * dt)
		_player._update_camera()  # 真实流程里这一步在 _process 里做
		_player._follow_held(dt)
		max_dev = maxf(max_dev, _player.held_local_deviation())
	print("      转视角 %.0f °/s（%d 帧 @60Hz）→ 画面内最大偏差 %.4f m" % [omega_deg, frames, max_dev])
	return max_dev


func test_turning_the_view_keeps_the_ball_pinned_to_the_view() -> void:
	# 用户反馈：拿起球转视角时球会瞬移/有残影。现在手持目标就是相机坐标系里的固定偏移，
	# 所以"转视角"根本不改变目标：球立刻就在新的手持点上，画面里没有位移。
	await _setup()
	await _grab_ball()

	# 先把视角放平：俯角下手持点离玩家中轴只有 0.44m，转 180° 的差别不够明显
	_player.set_view_pitch(0.0)
	assert_true(await _wait_until_in_hand(_player, _ball), "视角放平后球应跟上")

	_player.rotate_y(PI)  # 原地转身 180°
	_player._update_camera()
	assert_lt(_player.held_local_deviation(), 0.005,
		"转身不该让球离开手持点（实测偏差 %.4f m）" % _player.held_local_deviation())
	_player._follow_held(1.0 / 60.0)  # 渲染相里紧跟的一次跟随：把世界位置重算到新视角正前方
	assert_lt(_camera_local(_player, _ball.global_position).distance_to(_hold_offset(_player)), 0.005,
		"球的世界位置应该跟着到新视角的正前方")
	await wait_physics_frames(2)
	assert_lt(_player.held_local_deviation(), 0.005, "两个物理帧后仍然贴在手持点上")


func test_turning_does_not_drag_the_ball_across_the_screen() -> void:
	# 转视角 360°/s：球不该在画面里滑动。旧实现的目标在世界坐标里，实测会被拖出 0.111m
	# 的偏差（≈ 9% 屏高），那正是"残影"。
	var dev := await _max_local_dev_while_turning(360.0, 60)
	assert_lt(dev, 0.01, "转视角时球应始终贴在手持点上（实测最大偏差 %.4f m）" % dev)


func test_extreme_flick_does_not_drag_the_ball_across_the_screen() -> void:
	# 1800°/s 甩视角（切向需求 25 m/s，远超 hold_follow_speed=7）：位置由相机坐标系决定，
	# 所以球依然不动。旧实现在这里会被甩出 1.122m。
	var dev := await _max_local_dev_while_turning(1800.0, 30)
	assert_lt(dev, 0.01, "极快甩视角时球也不该离开手持点（实测最大偏差 %.4f m）" % dev)


func test_held_ball_follow_reacts_in_the_render_phase() -> void:
	# 鼠标转视角在输入事件里改，落在渲染帧之内、物理帧之间；抓起后球"飞进手里"这段赶路
	# 若只在物理相执行，高刷屏上球就会比视角慢一个物理帧、每帧被拽回去一次＝肉眼可见的重影。
	# 这里把物理处理关掉：物理相不发生时，球仍必须在渲染相里继续赶路。
	await _setup()
	await _grab_ball()

	_player._held_local = _hold_offset(_player) + Vector3(0.5, 0.0, 0.0)  # 人为制造"还在赶路"
	var before: float = _player.held_local_deviation()
	assert_almost_eq(before, 0.5, 0.001, "制造出的偏差应是 0.5m")

	_player.set_physics_process(false)  # 之后只有渲染相会跑
	await wait_process_frames(2)
	var after: float = _player.held_local_deviation()
	assert_lt(after, before - 0.00001,
		"渲染相里球就该继续朝手持点走（实测 %.4f → %.4f m）" % [before, after])
	assert_gt(after, 0.0, "两个渲染帧不该把 0.5m 走完（限速 7 m/s）")


func test_walking_keeps_the_held_ball_fixed_in_the_view() -> void:
	# 用户的核心抱怨（实机 burst 截图实测）：拿着球走动时球在画面里往上爬、还被屏幕底边切掉
	# ——当时球的视直径 57%→54% 屏高、中心 79%→74%，因为它被"拖"在相机后面（离相机更近）。
	# 现在目标在相机坐标系里，走动不改变目标：球在画面里必须纹丝不动。
	await _setup(Vector3(80, 1, 80))
	await _grab_ball()
	_player.set_view_pitch(0.0)
	assert_true(await _wait_until_in_hand(_player, _ball), "视角放平后球应跟上")

	var probe := RenderPhaseProbe.new()
	probe.process_priority = 1000
	probe.player = _player
	probe.ball = _ball
	probe.cam = _player.get_node("Camera3D")
	probe.offset = _hold_offset(_player)
	add_child_autofree(probe)

	Input.action_press("move_forward")
	await wait_process_frames(40)
	Input.action_release("move_forward")

	var viewport_height := get_viewport().get_visible_rect().size.y
	var worst_screen := _max(probe.screen_px)
	assert_gt(probe.screen_px.size(), 30, "探针应该采到样（实测 %d 个）" % probe.screen_px.size())
	assert_lt(probe.max_local_dev, 0.005,
		"走动时球不该在相机坐标系里滑走（实测渲染相最大 %.4f m）" % probe.max_local_dev)
	assert_lt(worst_screen, viewport_height * 0.01,
		"走动时球在画面上应纹丝不动（实测渲染相最大 %.2f px = 屏高的 %.2f%%）"
			% [worst_screen, 100.0 * worst_screen / viewport_height])


# --- 手动插值与"渲染用的相机"契约 ---------------------------------------------

## 渲染用的眼睛位置 = 两个物理快照按 Engine.get_physics_interpolation_fraction() 插值 + 眼高。
## 钉住"相机不再依赖引擎自带的物理插值 / get_global_transform_interpolated()"。
func test_camera_position_is_manually_interpolated_between_physics_snapshots() -> void:
	await _setup()
	var cam: Camera3D = _player.get_node("Camera3D")
	var eye_offset: Vector3 = _player.get("_eye_offset")
	var prev := Vector3(1.0, 2.0, 3.0)
	var curr := Vector3(1.0, 2.0, -5.0)
	_player._prev_physics_position = prev
	_player._curr_physics_position = curr
	_player.set_view_pitch(0.0)  # 内部会重摆相机

	var alpha := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var expect := prev.lerp(curr, alpha) + eye_offset
	assert_almost_eq(cam.global_position.distance_to(expect), 0.0, 0.001,
		"相机位置应是两个物理快照的插值（实测 %s，期望 %s）" % [cam.global_position, expect])
	assert_ne(cam.global_position, _player.global_position + eye_offset,
		"相机不该直接吸到当前物理位置上（那正是 60Hz 台阶）")


## 残影排查的关键契约（实测结论，别再被"相机相位差"骗一次）：
## 渲染真正使用的相机变换 `get_camera_transform()` 必须与相机节点变换一致（相机插值被关掉了），
## 否则按节点变换摆好的球会被渲染到另一个画面上——那看起来就是残影。
## 144fps 探针实测两者差值恒为 0.000000m、手持点投影差 0.000px；这里钉成回归用例。
func test_ball_screen_position_matches_the_rendered_camera() -> void:
	await _setup()
	await _grab_ball()

	var cam: Camera3D = _player.get_node("Camera3D")
	assert_almost_eq(cam.global_transform.origin.distance_to(cam.get_camera_transform().origin), 0.0, 0.0001,
		"渲染用的相机姿态必须等于节点姿态（相机 physics_interpolation_mode = OFF）")
	var offset: Vector3 = _hold_offset(_player)
	var hold_px := cam.unproject_position(cam.get_camera_transform() * offset)
	var node_px := cam.unproject_position(cam.global_transform * offset)
	assert_lt(hold_px.distance_to(node_px), 0.5,
		"手持点的屏幕投影不该因为用哪个相机姿态而差出像素（实测算术差 %.3f px）" % hold_px.distance_to(node_px))
	var ball_px := cam.unproject_position(_ball.global_position)
	assert_lt(ball_px.distance_to(hold_px), maxf(1.0, get_viewport().get_visible_rect().size.y * 0.01),
		"球进手后应落在手持点的屏幕投影上（实测差 %.2f px）" % ball_px.distance_to(hold_px))


# --- 抓取判定 -----------------------------------------------------------------

func test_try_grab_succeeds_when_aiming_at_ball() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	assert_true(_player.try_grab(), "瞄准球时应抓取成功")
	assert_true(_player.is_holding())
	assert_true(_ball.freeze, "抓取后应冻结物理，否则会抖动/掉落")


func test_try_grab_fails_when_ball_out_of_range() -> void:
	await _setup()
	await _move_ball_far_away()  # 远超出 grab_range
	_aim_at(_player, _ball.global_position)
	assert_false(_player.try_grab(), "超出抓取距离不应抓到")
	assert_false(_player.is_holding())


func test_try_grab_fails_when_aiming_at_nothing() -> void:
	await _setup()
	_player.set_view_pitch(0.6)  # 抬头，射线打空
	assert_false(_player.try_grab())


# --- 可拾取/可放置距离 = grab_range（v0.2.28）-----------------------------------

## 把「球心到相机的距离」换算成「球放在地板上时该离玩家多远」：
## 相机比球心高 dy，所以 水平距离² + dy² = 球心距离²。
## 用例一律按 grab_range 这个常量算位置，以后调距离不用改成用例里的魔数。
func _horizontal_distance_for(center_distance: float) -> float:
	var cam := _player.get_node("Camera3D") as Camera3D
	var dy := cam.global_position.y - _ball.global_position.y
	return sqrt(maxf(center_distance * center_distance - dy * dy, 0.01))


func test_grab_reaches_all_the_way_to_grab_range() -> void:
	# 「可拾取距离」就是 grab_range（射线长度就是它）。这条用例把边界钉在常量上：
	# 球心比 grab_range 近 0.5m 时必须能抓（球面沿射线还要近一个半径）
	await _setup()
	var reach: float = _player.grab_range
	var actual := await _place_ball_at_center_distance(reach - 0.5)
	assert_true(_ball.is_highlighted(), "够得着的球应给'可抓取'提示（球心距 %.2fm）" % actual)
	assert_true(_player.try_grab(), "球心距 %.2fm（grab_range %.2fm）应抓得到" % [actual, reach])


func test_grab_fails_just_outside_grab_range() -> void:
	# 另一侧：球心比 grab_range 远 0.7m（球面沿射线还远 0.4m）→ 射线够不着，既不该提亮也不该抓到
	await _setup()
	var reach: float = _player.grab_range
	var actual := await _place_ball_at_center_distance(reach + 0.7)
	assert_false(_ball.is_highlighted(), "超出 grab_range 的球不该给提示（球心距 %.2fm）" % actual)
	assert_false(_player.try_grab(), "球心距 %.2fm（grab_range %.2fm）不该抓得到" % [actual, reach])


# --- "可抓取"提亮提示（v0.2.22）------------------------------------------------

## 球体材质当前的漫反射色（提亮改的就是它）
func _ball_albedo() -> Color:
	var mesh := _ball.get_node("MeshInstance3D") as MeshInstance3D
	return (mesh.get_surface_override_material(0) as StandardMaterial3D).albedo_color


func test_aiming_at_a_grabbable_ball_highlights_it() -> void:
	await _setup()
	assert_false(_ball.is_highlighted(), "一开始准星没对着球，不该亮")
	_aim_at(_player, _ball.global_position)
	await wait_physics_frames(2)
	assert_true(_ball.is_highlighted(), "准星指着球、距离也在 grab_range 内，应给'可抓取'提示")
	assert_true(_ball_albedo().is_equal_approx(_ball.base_color().lightened(Ball.HIGHLIGHT_LIGHTEN)),
		"提示色应是原色的浅色（实测 %s vs 原色 %s）" % [_ball_albedo(), _ball.base_color()])


func test_looking_away_clears_the_highlight() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	await wait_physics_frames(2)
	assert_true(_ball.is_highlighted(), "先确认提示开着")

	_player.set_view_pitch(0.6)  # 抬头看天花板
	await wait_physics_frames(2)
	assert_false(_ball.is_highlighted(), "准星移开后提示应立刻消失")
	assert_true(_ball_albedo().is_equal_approx(_ball.base_color()), "颜色应还原成原色")


func test_out_of_range_ball_is_not_highlighted() -> void:
	await _setup()
	await _move_ball_far_away()  # 远超出 grab_range
	_aim_at(_player, _ball.global_position)
	await wait_physics_frames(2)
	assert_false(_ball.is_highlighted(), "超出抓取距离的球不可抓，不该给提示")


func test_ball_behind_a_wall_is_not_highlighted() -> void:
	# 射线先打到墙就停住了，压根碰不到球——"看得见但够不着/被挡住"都不算可抓取
	await _setup()
	_make_block(Vector3(0, 1.0, -1.0), Vector3(2, 2, 0.5))
	_ball.global_position = Vector3(0, _ball_radius(_ball) + 0.02, -2.0)
	await wait_physics_frames(5)
	_aim_at(_player, _ball.global_position)
	await wait_physics_frames(2)
	assert_false(_ball.is_highlighted(), "被墙挡住的球不可抓，不该给提示")


func test_held_ball_is_not_highlighted() -> void:
	# 球已经在手里就不再是"可抓取目标"，不该继续亮着（射线本来就打在它身上）
	await _setup()
	await _grab_ball()
	await wait_physics_frames(3)
	assert_true(_player.is_holding(), "先确认拿着球")
	assert_false(_ball.is_highlighted(), "手持期间不该给'可抓取'提示")
	assert_true(_ball_albedo().is_equal_approx(_ball.base_color()), "手持期间应是原色")


## 单击才是交互方式：按一下拿起/放置一次，一直按着不会反复触发，松开本身也不触发任何事
func test_holding_the_button_does_not_repeat_the_action() -> void:
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	await wait_physics_frames(3)
	assert_true(_player.is_holding(), "按一下就该把球拿起来")

	await wait_physics_frames(30)  # 一直按着
	assert_true(_player.is_holding(), "长按期间不该反复触发（抓起/放置都是单击语义）")

	Input.action_release("grab")  # 松开
	await wait_physics_frames(5)
	assert_true(_player.is_holding(), "松开左键本身不该做任何事——要再单击一次才放置")


# --- 球在画面里的位置 ---------------------------------------------------------

## 球在画面里的**精确**外接范围（屏幕宽/高的比例，0 = 左/上，1 = 右/下）。
##
## 球心在相机坐标 local（z<0 在身前）、半径 radius 时，轮廓是"过原点的切平面"与球面相切的那一圈。
## 上/下沿要极值化 y/(-z)（屏幕 y 比例 = 0.5 - 0.5·(y/(-z))/tan(半视野)），它的等值线是过原点、
## 斜率 k 的直线 py + k·pz = 0；与圆 (py-cy)²+(pz-cz)²=r² 相切即 |cy + k·cz| / √(1+k²) = r，
## 解出 k 的两个根，切点就是圆心到直线的垂足。左/右沿同理，换成 (x,z) 平面。
##
## 为什么不用"球心与视线的夹角 + asin(r/d)"：那是**方向圆锥**的极值，只对正对着屏幕边缘的方向成立；
## 透视下离相机更近的那半边会投得更低，实测差 1~2 个百分点屏高。v0.2.19 就是因此发现旧用例
## 一直在放过一个下沿切到 104.7% 屏高的球（旧算法算成 98%，"还有 1.6% 余量"）。
func _silhouette_bounds(local: Vector3, radius: float, cam: Camera3D) -> Dictionary:
	return _bounds_from_ratios(_tangent_ratios(local.y, local.z, radius),   # y/(-z) 的 [最小, 最大]
			_tangent_ratios(local.x, local.z, radius), cam)                 # x/(-z) 的 [最小, 最大]


## 把两个 [最小, 最大] 的 a/(-z) 比值换算成屏幕比例（0.5 ± 0.5·ratio/tan(半视野)）。
## 解析解与暴力对照两条路径共用它，所以"独立"的部分只剩上面算比值那一步。
func _bounds_from_ratios(ys: Array[float], xs: Array[float], cam: Camera3D) -> Dictionary:
	var half_v := deg_to_rad(cam.fov) * 0.5
	var half_h := atan(tan(half_v) * WINDOW_ASPECT)
	return {
		"left": 0.5 + 0.5 * xs[0] / tan(half_h),
		"right": 0.5 + 0.5 * xs[1] / tan(half_h),
		"top": 0.5 - 0.5 * ys[1] / tan(half_v),
		"bottom": 0.5 - 0.5 * ys[0] / tan(half_v),
	}


## 极值化 a/(-z)：过原点直线 pa + k·pz = 0 与圆 (pa-ca)²+(pz-cz)²=r² 相切，
## 返回两个切点上的 a/(-z)（从小到大）。ca、cz 是球心在 (a,z) 平面里的坐标。
func _tangent_ratios(ca: float, cz: float, radius: float) -> Array[float]:
	var coef := cz * cz - radius * radius
	var disc := radius * sqrt(maxf(ca * ca + cz * cz - radius * radius, 0.0))
	var ks: Array[float] = [(-ca * cz + disc) / coef, (-ca * cz - disc) / coef]
	var out: Array[float] = []
	for k: float in ks:
		var t := -(ca + k * cz) / (1.0 + k * k)   # 圆心到直线的垂足
		out.append((ca + t) / -(cz + t * k))
	out.sort()
	return out


## 暴力对照：在圆 (pa-ca)²+(pz-cz)²=r² 上采样求 a/(-z) 的极值（和 _tangent_ratios 走完全不同的算法）
func _brute_ratio(ca: float, cz: float, radius: float, steps := 4000) -> Array[float]:
	var lo := INF
	var hi := -INF
	for i in steps + 1:
		var angle := TAU * i / steps
		var pa := ca + radius * cos(angle)
		var pz := cz + radius * sin(angle)
		if pz >= -0.000001:
			continue
		var ratio := pa / -pz
		lo = minf(lo, ratio)
		hi = maxf(hi, ratio)
	return [lo, hi]


## 手持球在画面里的位置契约（用**精确轮廓**，见 _silhouette_bounds）。
## 历次取值：(0.38,-0.28,-0.8) → (0.50,-0.30,-0.8)（"再往右下一点"）→ (0.50,-0.38,-0.8)（"更下"），
## 屏幕中心 (67.4%,72.8%) → (72.9%,74.4%) → (72.9%,81.0%)（16:9）。
## 球的下沿**必然**在屏幕外（见 hold_offset 的注释：球太大太近，几何上躲不开；往下就是切得更多），
## 所以这里断言的不是"完整可见"，而是"整体落在右下角 + 右边不出画面 + 下沿被切的幅度不超过记录值"。
func test_held_ball_sits_in_the_bottom_right_corner_of_the_view() -> void:
	await _setup()
	await _grab_ball()

	var cam: Camera3D = _player.get_node("Camera3D")
	var local := _camera_local(_player, _ball.global_position)
	assert_almost_eq(local.distance_to(_hold_offset(_player)), 0.0, 0.01, "球应停在手持点上")

	var bounds := _silhouette_bounds(local, _ball_radius(_ball), cam)
	var half_v := deg_to_rad(cam.fov) * 0.5
	var half_h := atan(tan(half_v) * WINDOW_ASPECT)
	var center := Vector2(
		0.5 + 0.5 * (local.x / -local.z) / tan(half_h),
		0.5 - 0.5 * (local.y / -local.z) / tan(half_v))
	print("      球轮廓 屏 x[%.1f%%, %.1f%%] y[%.1f%%, %.1f%%]、球心 (%.1f%%, %.1f%%)（16:9，下沿出屏 %.1f%% 屏高）" % [
		100.0 * bounds.left, 100.0 * bounds.right, 100.0 * bounds.top, 100.0 * bounds.bottom,
		100.0 * center.x, 100.0 * center.y, 100.0 * (bounds.bottom - 1.0)])

	# 位置：整体在右下角，且不挡住画面中心的准星
	assert_gt(center.x, 0.70, "球心的水平位置应在画面右侧 70% 之外")
	assert_gt(center.y, 0.79, "球心的垂直位置应在画面下方 79% 之外（v0.2.20 实测 81.0%）")
	assert_gt(bounds.left, 0.55, "球应整体在右半边（不要把准星挡上）")
	assert_gt(bounds.top, 0.55, "球的上沿应在画面中线以下（v0.2.20 实测 56.4%）")

	# 右边缘必须留在画面内（真机窗口比 16:9 略窄，16:9 只是下限）
	assert_lt(bounds.right, 0.97, "球的右边缘不该出画面（实测到屏幕 %.1f%% 宽）" % (100.0 * bounds.right))

	# 下边缘：它必然越界（球太近太大），只约束"越界幅度"——v0.2.20 实测 115.6%（只看得到球的上面约 3/4）
	assert_gt(bounds.bottom, 1.0, "球的下沿应该压在屏幕底边之外，这才叫右下角")
	assert_lt(bounds.bottom, 1.17, "下沿出屏幅度不该超过记录值 115.6%%（实测 %.1f%%）" % (100.0 * bounds.bottom))


## _silhouette_bounds / _tangent_ratios 是手推的解析解（二次方程 + 垂足），容易被符号坑掉；
## 这里用"在球面圆上暴力采样求极值"这条完全不同的路径对照，两者必须一致到 0.1% 屏高以内。
func test_silhouette_bounds_match_brute_force_projection() -> void:
	await _setup()
	var cam: Camera3D = _player.get_node("Camera3D")
	var radius := _ball_radius(_ball)
	for local: Vector3 in [
			Vector3(0.50, -0.38, -0.8),      # 设计值
			Vector3(0.0, -0.25, -0.8),       # 正下方（旧的 v0.2.16 手持位）
			Vector3(-0.6, 0.45, -1.3),       # 左上、远一点
			Vector3(0.1, -0.05, -0.45)]:     # 几乎贴脸（角半径很大）
		var bounds := _silhouette_bounds(local, radius, cam)
		var brute := _bounds_from_ratios(_brute_ratio(local.y, local.z, radius),
				_brute_ratio(local.x, local.z, radius), cam)
		for key: String in brute:
			assert_almost_eq(bounds[key], brute[key], 0.001,
				"local=%s 的 %s 沿：解析解 %.5f vs 暴力采样 %.5f" % [local, key, bounds[key], brute[key]])


func test_held_ball_follows_view_direction() -> void:
	await _setup()
	await _grab_ball()
	var pos_before := _ball.global_position

	_player.rotate_y(PI / 2.0)  # 原地转身 90°
	assert_true(await _wait_until_in_hand(_player, _ball), "转身后球应跟上新的手持点")

	var offset := _hold_offset(_player)
	var local := _camera_local(_player, _ball.global_position)
	assert_almost_eq(local.distance_to(offset), 0.0, 0.02, "转身后球仍应停在视线中心下方")
	assert_gt(_ball.global_position.distance_to(pos_before), 0.3, "球的世界位置应跟着视角转")


func test_held_ball_does_not_fall_while_held() -> void:
	await _setup()
	await _grab_ball()
	var y_after_grab := _ball.global_position.y
	await wait_physics_frames(60)
	assert_almost_eq(_ball.global_position.y, y_after_grab, 0.02, "手持期间不应下坠")


# --- 投影 ---------------------------------------------------------------------

func test_held_ball_casts_no_shadow_while_held() -> void:
	# 回归（用户实测反馈）：走动时"球周围/下方有块深色影子跟着，像阴影残留"。
	# 球离眼睛仅约 0.5m，它的投影会以同样的速度扫过地面，而球自己挡住大半、只露边缘。
	# 手持期间必须关掉球的投影，松手后还原（落回世界里的球影子有用）。
	await _setup()
	var mesh := _ball.get_node("MeshInstance3D") as MeshInstance3D
	assert_gt(mesh.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"球默认应投影，否则这个用例测不出东西")

	_aim_at(_player, _ball.global_position)
	assert_true(_player.try_grab())
	assert_eq(mesh.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "手持期间球不应投影")

	_player.release()
	assert_gt(mesh.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "松手后应恢复球的投影")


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


# --- 放下 ---------------------------------------------------------------------

func test_release_drops_ball_and_resumes_physics() -> void:
	await _setup()
	await _grab_ball()
	var held_y := _ball.global_position.y

	# 左键现在在手持时是"精确放置"，所以这里直接调放下原语（它就是 _detach 的入口）
	_player.release()
	await wait_physics_frames(3)
	assert_false(_player.is_holding(), "release() 应把球放出去")
	assert_false(_ball.freeze, "放下后应恢复物理模拟")

	await wait_physics_frames(60)
	assert_lt(_ball.global_position.y, held_y - 0.2, "放下后球应往下掉")


func test_release_does_not_leave_the_ball_asleep_in_midair() -> void:
	# 用户报告：有一次放下时球悬空、且复现不了。最像的机制是"放下后刚体还是睡眠状态"：
	# 睡眠刚体不积分重力，而直接写 linear_velocity 也不会唤醒它（Godot 里只有冲量/力会），
	# 于是球会挂在半空一动不动。所以放下时必须显式唤醒。
	await _setup(Vector3(80, 1, 80))
	await wait_physics_frames(180)  # 让球在地面上静止一会儿
	print("      拿起前 sleeping=%s" % _ball.sleeping)

	await _grab_ball()
	await wait_physics_frames(60)
	print("      手持中 sleeping=%s freeze=%s" % [_ball.sleeping, _ball.freeze])

	# 抬到空中再放：如果球还睡着，就会原样挂在半空
	_player.global_position = Vector3(0, 2.5, 0)
	await wait_physics_frames(20)
	var drop_pos := _ball.global_position
	assert_gt(drop_pos.y, 1.0, "放下点应在空中（实测 y=%.2f）" % drop_pos.y)

	_player.release()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "应已放下")
	print("      放下瞬间 sleeping=%s freeze=%s linear_velocity=%s" % [
		_ball.sleeping, _ball.freeze, _ball.linear_velocity])
	assert_false(_ball.sleeping, "放下后必须醒着，否则球会悬在空中（这就是用户看到的现象）")

	await wait_physics_frames(120)
	assert_almost_eq(_ball.global_position.y, _ball_radius(_ball), 0.05,
		"放下后球应落到地面（放下时 y=%.2f，3 秒后 y=%.3f）" % [drop_pos.y, _ball.global_position.y])


## 按某种姿势拿起球、再原地松手放下，等 4 秒后返回球静止时的高度（每个姿势必须是独立用例，
## 因为 _setup 加进来的东西要到用例结束才会被 autofree 掉，同一个用例里连跑多组会互相抢射线）。
## 走的是 release() 原语（左键在手持时已经是"精确放置"，见文件末尾那一节）。
func _release_in_pose(scenario: String) -> float:
	await _grab_ball()
	match scenario:
		"walking":
			Input.action_press("move_forward")
			await wait_physics_frames(30)
		"jumping":
			Input.action_press("jump")
			await wait_physics_frames(2)
		"looking_down":
			_player.set_view_pitch(-1.4)
			await wait_physics_frames(20)
	_player.release()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "%s: 应已放下" % scenario)
	assert_false(_ball.freeze, "%s: 放下后必须解除冻结" % scenario)
	Input.action_release("move_forward")
	Input.action_release("jump")
	await wait_physics_frames(240)
	return _ball.global_position.y


func test_release_falls_when_standing_still() -> void:
	await _setup(Vector3(80, 1, 80))
	var resting_y: float = await _release_in_pose("still")
	assert_almost_eq(resting_y, _ball_radius(_ball), 0.06,
		"静止放下后球应落地（实测 y=%.3f，半径 %.2f）" % [resting_y, _ball_radius(_ball)])


func test_release_falls_while_walking() -> void:
	await _setup(Vector3(80, 1, 80))
	var resting_y: float = await _release_in_pose("walking")
	assert_almost_eq(resting_y, _ball_radius(_ball), 0.06, "走动中放下后球应落地（实测 y=%.3f）" % resting_y)


func test_release_falls_when_dropped_mid_jump() -> void:
	await _setup(Vector3(80, 1, 80))
	var resting_y: float = await _release_in_pose("jumping")
	assert_almost_eq(resting_y, _ball_radius(_ball), 0.06,
		"跳起瞬间放下（球会继承向上的速度）后也该落回地面（实测 y=%.3f）" % resting_y)


func test_release_falls_when_looking_down() -> void:
	# 低头时手持点会转进玩家胶囊体里，放下瞬间球与玩家重叠——这条路径最容易出怪状态
	await _setup(Vector3(80, 1, 80))
	var resting_y: float = await _release_in_pose("looking_down")
	assert_almost_eq(resting_y, _ball_radius(_ball), 0.06, "低头放下后球应落地（实测 y=%.3f）" % resting_y)


## 拿起球后把视角压到接近垂直向下：手持点会转进玩家胶囊体内部（返回此时的重叠间隙）
func _grab_and_look_down() -> float:
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	for i in 120:
		if _player.is_holding() and _player.held_local_deviation() < 0.02:
			break
		await wait_physics_frames(1)
	assert_true(_player.is_holding(), "应先拿起球")
	_player.set_view_pitch(deg_to_rad(-85.0))
	await wait_physics_frames(20)
	assert_lt(_camera_local(_player, _ball.global_position).distance_to(_hold_offset(_player)), 0.05,
		"低头后球应仍贴在手持点上（此时它在胶囊体内部）")
	return _capsule_gap(_player, _ball)


## 球面与玩家胶囊体之间的间隙（负值 = 重叠）
func _capsule_gap(player: CharacterBody3D, ball: RigidBody3D) -> float:
	var shape_node: CollisionShape3D = player.get_node("CollisionShape3D")
	var capsule := shape_node.shape as CapsuleShape3D
	var center := shape_node.global_position
	var half := maxf(capsule.height * 0.5 - capsule.radius, 0.0)
	var closest := Geometry3D.get_closest_point_to_segment(
		ball.global_position, center + Vector3(0, -half, 0), center + Vector3(0, half, 0))
	return (ball.global_position - closest).length() - (capsule.radius + _ball_radius(ball))


func test_release_moves_the_ball_out_of_the_player_capsule() -> void:
	# 用户报告"有一次放下球时球悬空"。根因：低头 85° 时手持点落在玩家胶囊体内部，手持期间这一对
	# 碰撞被豁免，放下瞬间豁免取消，球和胶囊体一开始就是重叠的——物理引擎只能靠穿透恢复把它挤出去，
	# 实测 30 次里有 2 次反而把它整个困在胶囊体里，球停在半空一动不动。
	# 所以 release() 必须在放下当帧就把球挪到胶囊体之外。这条用例直接量当帧状态（确定性）。
	await _setup()
	var gap_before: float = await _grab_and_look_down()
	assert_lt(gap_before, 0.0,
		"低头 85° 时手持点本来就落在玩家胶囊体里（实测间隙 %.3f m），用例才测得到东西" % gap_before)

	_player.release()  # 直接调用，好在同一帧里量结果
	var gap_after := _capsule_gap(_player, _ball)
	assert_gt(gap_after + 0.02, 0.0,
		"release() 必须当帧就把球挪出胶囊体（实测间隙 %.3f → %.3f m）" % [gap_before, gap_after])


func test_release_while_looking_straight_down_does_not_leave_a_floating_ball() -> void:
	# 端到端：低头放下后 3 秒，球必须落在地面上（或有支撑），不能停在半空
	await _setup()
	await _grab_and_look_down()

	_player.release()
	await wait_physics_frames(3)
	assert_false(_player.is_holding(), "应已放下")

	await wait_physics_frames(180)
	var resting := _ball.global_position
	var query := PhysicsRayQueryParameters3D.create(resting, resting + Vector3(0, -0.4, 0))
	query.exclude = [_ball.get_rid()]
	var supported := not _ball.get_world_3d().direct_space_state.intersect_ray(query).is_empty()
	assert_true(supported or absf(resting.y - _ball_radius(_ball)) < 0.06,
		"放下后球应落地（实测 y=%.3f 有支撑=%s）" % [resting.y, supported])


# --- 精确放置（手持时单击左键）------------------------------------------------

## 先拿起球（夹具内部会把视角对准球），再把俯角摆到想测的角度。
## 顺序不能反：_grab_ball 里的 _aim_at 会覆盖俯角。
func _grab_and_pitch(pitch: float) -> void:
	await _grab_ball()
	_player.set_view_pitch(pitch)
	await wait_physics_frames(2)


func test_clicking_while_holding_places_the_ball_on_the_floor_ahead() -> void:
	# 视线压低 45°：落点 = 射线与地面的交点 + 法线（向上）× 球半径，球正好贴在地面上
	await _setup()
	await _grab_and_pitch(deg_to_rad(-45.0))
	var eye_y := (_player.get_node("Camera3D") as Camera3D).global_position.y

	_click_again()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "手持时单击左键应把球放到准星所指的表面上")
	assert_false(_ball.freeze, "放置后应恢复物理")
	assert_almost_eq(_ball.global_position.y, _ball_radius(_ball) + 0.04, 0.05,
		"球心应停在「地面 + 球半径 + 余量」处（实测 y=%.3f）" % _ball.global_position.y)
	assert_almost_eq(_ball.global_position.z, -eye_y, 0.25,
		"45° 俯角下射线水平前进约一个眼高（实测 z=%.2f，眼高 %.2f）" % [_ball.global_position.z, eye_y])

	await wait_physics_frames(60)
	assert_almost_eq(_ball.global_position.y, _ball_radius(_ball), 0.06, "放置后球应在地面上静止")


func test_clicking_while_holding_places_the_ball_against_a_wall() -> void:
	# 正前方的墙（近侧墙面 z = -1.75）：水平视线打在墙上，球心离墙面一个球半径
	await _setup()
	_make_block(Vector3(0, 2.0, -2.0), Vector3(4, 4, 0.5))
	await wait_physics_frames(2)
	await _grab_and_pitch(0.0)
	var eye_y := (_player.get_node("Camera3D") as Camera3D).global_position.y

	_click_again()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "墙上也该能放")
	assert_almost_eq(_ball.global_position.z, -1.75 + _ball_radius(_ball) + 0.04, 0.06,
		"球心应离墙面一个球半径（实测 z=%.3f）" % _ball.global_position.z)
	assert_almost_eq(_ball.global_position.y, eye_y, 0.1,
		"落点应正对视线（实测 y=%.2f，眼高 %.2f）" % [_ball.global_position.y, eye_y])


func test_placing_reaches_far_surfaces_within_grab_range() -> void:
	# 「可放置距离」与「可拾取距离」是同一个 grab_range（放置直接复用抓取射线）。
	# 正前方立一堵远墙（近侧面离相机 grab_range - 1m），水平视线打上去，球应贴到那个面上
	await _setup()
	var reach: float = _player.grab_range
	var wall_front := -(reach - 1.0)
	_make_block(Vector3(0, 2.0, wall_front - 0.25), Vector3(4, 4, 0.5))
	await wait_physics_frames(2)
	await _grab_and_pitch(0.0)
	assert_true(_preview().visible,
		"%.2fm 处的墙面在 grab_range %.2fm 之内，应显示预览框" % [-wall_front, reach])

	_click_again()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "grab_range 内的远处墙面也应放得下去")
	assert_almost_eq(_ball.global_position.z, wall_front + _ball_radius(_ball) + 0.04, 0.06,
		"球心应离远墙面一个球半径（实测 z=%.3f）" % _ball.global_position.z)


func test_place_does_nothing_when_the_view_hits_nothing_in_range() -> void:
	# 抬头看天：射线打空 → 前提①不满足 → 球留在手里（不是"放失败就把球丢了"）
	await _setup()
	await _grab_and_pitch(0.6)
	_click_again()
	await wait_physics_frames(2)
	assert_true(_player.is_holding(), "视线打空时不该把球放出去")
	assert_true(_ball.freeze, "球应仍被冻结在手里")


func test_place_does_nothing_when_the_spot_is_occupied() -> void:
	# 前提②：落点处的球不能和别的物体重叠。这里瞄准地板、但落点正好抵着一堵**悬空**的墙根，
	# 球放下去会嵌进墙里 → 不该放。
	# 墙必须悬空（底面 y=0.17，比球心 0.34 低一点）：若墙一直落到地面，射线会先打到墙面本身，
	# 落点就变成"离墙面一个球半径"（合法的贴墙放置），根本测不到"嵌进墙里"这条。
	await _setup()
	await _grab_ball()
	_make_block(Vector3(0, 2.17, -1.1), Vector3(4, 4, 1))  # 近侧墙面 z = -0.6、底面 y = 0.17
	_player.set_view_pitch(deg_to_rad(-70.0))              # 射线从墙下穿过、打在地板上 z ≈ -0.61
	await wait_physics_frames(2)

	_click_again()
	await wait_physics_frames(2)
	assert_true(_player.is_holding(), "落点会嵌进墙里时不该把球放出去")


func test_place_does_nothing_when_the_ball_would_overlap_the_player() -> void:
	# 前提③：低头看自己脚下——落点就在玩家胶囊体里，不该放（否则球会卡在腿里）
	await _setup()
	await _grab_and_pitch(deg_to_rad(-89.0))
	_click_again()
	await wait_physics_frames(2)
	assert_true(_player.is_holding(), "落点在玩家胶囊体里时不该把球放出去")


# --- 放置预览（"球框架"：经线 + 赤道）------------------------------------------

func _preview() -> PlacementPreview:
	return _player.get_node("PlacementPreview") as PlacementPreview


func test_preview_is_an_equator_plus_meridians() -> void:
	await _setup()
	var preview := _preview()
	assert_not_null(preview, "玩家场景里应挂着放置预览")
	assert_eq(preview.sphere_node().get_child_count(), PlacementPreview.MERIDIAN_COUNT + 1,
		"球框架 = 1 条赤道 + MERIDIAN_COUNT 条经线")

	var normals := preview.plane_normals()
	var equator_count := 0
	var meridian_count := 0
	for i in normals.size():
		assert_almost_eq(normals[i].length(), 1.0, 0.0001, "第 %d 个法线应是单位向量" % i)
		# 赤道：平面法线跟 Y 轴平行；经线：平面过 Y 轴 ⇒ 法线跟 Y 轴垂直。
		# 两者之外就是 v0.2.25 那种"斜的"大圆，用户嫌挤，不该再出现。
		var along_y := absf(normals[i].dot(Vector3.UP))
		if is_equal_approx(along_y, 1.0):
			equator_count += 1
		else:
			assert_almost_eq(along_y, 0.0, 0.0001,
				"第 %d 个大圆既不是赤道也不是经线（法线与 Y 轴夹角不对）" % i)
			meridian_count += 1
		for j in range(i + 1, normals.size()):
			# 法线方向平行 = 两个大圆重合，那就白建了
			assert_lt(absf(normals[i].dot(normals[j])), 0.999,
				"第 %d、%d 个大圆不该重合/平行（实测 |点积| %.4f）" % [i, j, absf(normals[i].dot(normals[j]))])
	assert_eq(equator_count, 1, "赤道应只有 1 条")
	assert_eq(meridian_count, PlacementPreview.MERIDIAN_COUNT, "经线条数应与设计一致")


func test_preview_shows_at_the_landing_spot_while_holding() -> void:
	await _setup()
	await _grab_and_pitch(deg_to_rad(-45.0))
	var preview := _preview()
	assert_true(preview.visible, "落点合法时应该显示球框架")
	assert_false(preview.box_node().visible, "手里是球时应画线框球，不是线框方块")
	assert_almost_eq(preview.sphere_node().scale.x, _ball_radius(_ball), 0.001, "框的半径应等于球半径")
	var frame_pos := preview.sphere_node().global_position

	# 框架的位置就是球真正落下去的位置。只等 1 帧：落点是"贴着表面再抬 0.04m"，
	# 球一接管物理就开始掉这 0.04m，多等一帧量到的就是下落位移而不是落点
	# （v0.2.33 把球的重力对齐到玩家的 24 m/s² 之后，2 帧就掉 0.02m，正好压到容差上）。
	_click_again()
	await wait_physics_frames(1)
	assert_false(_player.is_holding(), "应已放置")
	assert_almost_eq(_ball.global_position.distance_to(frame_pos), 0.0, 0.02,
		"球应该落在框里（框 %s，球 %s）" % [frame_pos, _ball.global_position])
	assert_false(preview.visible, "放下后手里没球了，框架应消失")


func test_preview_hides_when_the_landing_spot_is_invalid() -> void:
	await _setup()
	await _grab_and_pitch(0.6)          # 打空
	assert_false(_preview().visible, "视线打空时不该显示球框架")

	await _grab_and_pitch(deg_to_rad(-89.0))  # 落点在玩家胶囊体里
	assert_false(_preview().visible, "落点和玩家重叠时不该显示球框架")


func test_preview_hides_when_not_holding() -> void:
	await _setup()
	assert_false(_preview().visible, "空手时不该显示球框架")
	_aim_at(_player, _ball.global_position)
	await wait_physics_frames(2)
	assert_false(_preview().visible, "只是瞄准球（还没拿起来）时也不该显示球框架")


func test_placed_ball_is_awake_and_rests_on_the_ground() -> void:
	# 放置走的是同一个 _detach：球必须醒着交回物理，否则会挂在半空（v0.2.18 的回归点）
	await _setup(Vector3(80, 1, 80))
	await wait_physics_frames(60)  # 让球在地面上静止一会儿
	await _grab_and_pitch(deg_to_rad(-45.0))

	_click_again()
	await wait_physics_frames(2)
	assert_false(_player.is_holding(), "应已放置")
	assert_false(_ball.sleeping, "放置后必须醒着")
	await wait_physics_frames(120)
	assert_almost_eq(_ball.global_position.y, _ball_radius(_ball), 0.06, "放置后球应贴在地面上")


# --- 关卡里的球 ---------------------------------------------------------------

func test_chamber_contains_one_ball() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var balls := 0
	for child in chamber.get_children():
		if child is Ball:
			balls += 1
	assert_eq(balls, 1, "关卡里应有 1 个球")


func test_grab_ball_in_level() -> void:
	# 端到端：走到球旁边 -> 瞄准 -> 单击左键抓起
	var chamber := _spawn_chamber()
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


# --- 手持期间的碰撞豁免 -------------------------------------------------------

func test_looking_down_while_holding_does_not_push_player_back() -> void:
	# 回归：低头时手持点绕相机会转到玩家身下/身后，正好落进玩家胶囊体。此时冻结的球若仍与玩家
	# 碰撞，move_and_slide 会检测到穿插并把玩家顶开——实测被顶退 25m 并从地板挤下去 4.2m。
	# 穿插深度随俯角变化，所以扫一遍俯角，别只测一个角度。
	await _setup()
	_aim_at(_player, _ball.global_position)
	Input.action_press("grab")
	await wait_physics_frames(3)
	assert_true(_player.is_holding())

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


# --- 推动与分层 ---------------------------------------------------------------

## 玩家质量 0（v0.2.55）：走过去撞球，球纹丝不动，玩家被它挡住。
func test_walking_into_the_ball_does_not_move_it() -> void:
	await _setup()
	var z0 := _ball.global_position.z
	await _walk_forward()
	assert_almost_eq(_ball.global_position.z, z0, 0.02,
		"玩家对球不施加任何力（球位移 %.4f m）" % (_ball.global_position.z - z0))
	assert_gt(_player.global_position.z, -1.0,
		"玩家应被球挡住（实测 z=%.3f）" % _player.global_position.z)


## 球放在（橙色）方块顶面时同样：玩家走上去撞它，球不动。
func test_walking_into_the_ball_on_a_block_does_not_move_it() -> void:
	_make_floor()
	_make_block(Vector3(0, 0.5, -2.5), Vector3(4, 1, 4))  # 顶面 y=1.0
	_spawn_player(Vector3(0, 1.05, -1.5))
	_spawn_ball(Vector3(0, 0, -3.5))
	_ball.global_position.y = 1.0 + _ball_radius(_ball) + 0.02
	await wait_physics_frames(45)
	assert_true(_player.is_on_floor(), "玩家应先站到方块顶面")
	assert_almost_eq(_ball.global_position.y, 1.0 + _ball_radius(_ball), 0.05, "球应停在方块顶面")

	var z0 := _ball.global_position.z
	await _walk_forward()
	assert_almost_eq(_ball.global_position.z, z0, 0.02,
		"玩家对球不施加任何力（球位移 %.4f m）" % (_ball.global_position.z - z0))
	assert_gt(_player.global_position.z, -3.0,
		"玩家应被球挡住（实测 z=%.3f）" % _player.global_position.z)


func test_standing_still_against_ball_does_not_push_it() -> void:
	_make_floor()
	_spawn_ball(Vector3(0, 0, -1.5))
	_ball.global_position.y = _ball_radius(_ball) + 0.02
	_spawn_player(Vector3(0, 0.05, -1.5))
	# 正好贴在球面上（球心 -1.5，间距 = 玩家胶囊半径 + 球半径 + 一点余量）
	_player.global_position.z = -1.5 + _player_radius(_player) + _ball_radius(_ball) + 0.01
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
	_spawn_player(Vector3(0, 0.05, 0))
	_spawn_ball(Vector3(0, 0, -1.5))
	_ball.global_position.y = _ball_radius(_ball) + 0.02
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

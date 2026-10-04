extends "res://test/scene_case.gd"

## 关卡里那颗拴在方块上的球（v0.2.37）：**不能拿**、绳长不会被拉长、**但能松弛**（绳子只能拉
## 不能推）、绳子视觉是会弯的多段圆柱，而且依然能被玩家撞开。
##
## 实测基准（探针 build/.tmp-check/probe_rope_game.gd，60Hz，绳长 2.4m、球质量 1kg）：
##   静止：球心离锚点 2.4000m、模拟总长 2.4000m、偏离直线 0.0000m（绷直就是直线）
##   甩起来（60° 摆幅初速 10.73 m/s）240 帧：球心最远 **2.4000m（超出 +0.000%）**
##   朝锚点给 6 m/s：球心最近到 **1.70m**（绳松了 0.7m）、绳子最大弯曲 **0.295m**、总长 2.4192m
##
## 与 v0.2.35 的刚性连杆的差别就在第三行：关节会把球钉在 2.4m（永远靠不近），
## 所以"松弛"这条用例是把两种实现分开的判据——换回 PinJoint3D 它必红。
##
## 另一条（v0.2.35 的事故记录）现在换了形态：拴住的球仍然**不能拿**。抓取是每物理帧直接摆
## 位置，会和绳约束抢同一个刚体（球被摆到手里、约束每步又把它拉回球面，来回抖）。

## 绳子绝不能被拉长：夹一点点数值余量（实测摆动中 +0.000%）
const ROPE_STRETCH_LIMIT := 1.001
## 绳子的模拟总长允许的误差上限（32 轮迭代实测松弛时 +0.8%，留一倍余量）
const ROPE_SIM_LENGTH_TOLERANCE := 0.03
## 摆幅 60° 的初速：sqrt(2·g·L·(1−cos60°))，用能量的口径给一个确定的激励
const SWING_ANGLE := 60.0
## 朝锚点的冲量（m/s）：球的重力是 24 m/s²，6 m/s 能升 0.75m，足够让绳子明显松下来
const INWARD_IMPULSE_SPEED := 6.0


func _tether(chamber: Node3D) -> TetherBall:
	return chamber.find_child("TetherBall", true, false) as TetherBall


func _tether_ball(chamber: Node3D) -> Ball:
	return _tether(chamber).get_node("Ball") as Ball


## 绳子的视觉段（场景里那根单位圆柱是第一段，其余由它复制出来，名字 Rope2..RopeN）
func _rope_segments(tether: TetherBall) -> Array[MeshInstance3D]:
	var segments: Array[MeshInstance3D] = []
	for child in tether.get_children():
		if child is MeshInstance3D:
			segments.append(child as MeshInstance3D)
	return segments


## 绳子视觉相对"锚点→球心"这条直线的最大偏离（= 屏幕上看到的弯曲幅度）
## 绳子视觉相对"锚点→球心"这条直线的最大偏离（= 屏幕上看到的弯曲幅度）。
## 量的是每段的**中点**：两端的段为了盖住接缝会朝外多伸 rope_radius，那一截本来就该落在
## 直线的延长线之外，把它量进去的话"笔直"也会被判成弯的（实测恒等于 rope_radius）。
func _rope_bend(tether: TetherBall, anchor: Vector3, ball: Ball) -> float:
	var axis := ball.global_position - anchor
	var worst := 0.0
	for segment in _rope_segments(tether):
		var center := segment.global_transform.origin
		var t := (center - anchor).dot(axis) / axis.length_squared()
		worst = maxf(worst, center.distance_to(anchor + axis * t))
	return worst


## 把玩家摆到拴球正前方（+z 一侧 1.7m，面朝 -z 正对它），速度清零
func _stand_in_front_of_tether(anchor: Vector3) -> void:
	_player.global_position = Vector3(anchor.x, 0.95, anchor.z + 1.7)
	_player.rotation.y = 0.0
	_player.velocity = Vector3.ZERO


## 球的有效重力 = 项目默认重力 × 球的 gravity_scale（不写死 24，改重力参数时这条跟着走）
func _effective_gravity(ball: Ball) -> float:
	return float(ProjectSettings.get_setting("physics/3d/default_gravity")) * ball.gravity_scale


func test_tethered_ball_is_not_in_the_grabbable_group() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var ball := _tether_ball(chamber)
	assert_false(ball.grabbable, "拴住的球必须是 grabbable = false")
	assert_false(ball.is_in_group(Ball.GROUP),
		"不可抓取的球不该在可抓取组里——全项目就靠这一个组判定能不能拿")
	# 关卡里的可抓取球应当仍然只有玩家出生点那颗
	assert_eq(get_tree().get_nodes_in_group(Ball.GROUP).size(), 1,
		"关卡里可抓取的球应该还是只有 1 颗")


func test_aiming_at_the_tethered_ball_neither_highlights_nor_grabs_it() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var tether := _tether(chamber)
	var ball := _tether_ball(chamber)
	_stand_in_front_of_tether(tether.global_position)
	await wait_physics_frames(2)
	_aim_at(_player, ball.global_position)
	await wait_physics_frames(2)
	assert_false(ball.is_highlighted(), "不可抓取的球不该被提亮（否则就是'看着能拿、按下去没反应'）")
	assert_false(_player.try_grab(), "对着拴住的球按抓取不该拿起来")
	assert_false(_player.is_holding())


## 上一条的对照：同样的站位、同样的瞄准方式，普通球必须还能拿起来。
## 没有这条的话，"拿不起来"也可能是站位/瞄准写错了而不是 grabbable 生效了。
func test_the_same_setup_still_grabs_a_normal_ball() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var anchor := _tether(chamber).global_position
	# 摆在同一视线上、离玩家 0.8m（> 两者半径之和 0.6m，别摆进玩家胶囊体里）
	_ball.global_position = Vector3(anchor.x, 1.3, anchor.z + 0.9)
	_ball.linear_velocity = Vector3.ZERO
	_stand_in_front_of_tether(anchor)
	await wait_physics_frames(2)
	_aim_at(_player, _ball.global_position)
	await wait_physics_frames(2)
	assert_true(_player.try_grab(), "同样的几何下普通球必须还能抓起来")
	assert_true(_ball.freeze)


## 静止吊着：球停在绳长尽头、不自己荡，绳子是**笔直**的一条（绷直就是直线）
func test_taut_rope_hangs_still_and_straight() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(3)
	var tether := _tether(chamber)
	var anchor := tether.global_position
	var ball := _tether_ball(chamber)
	var rope_length := anchor.distance_to(ball.global_position)
	assert_almost_eq(tether.rope_length, rope_length, 0.001,
		"绳长就是场景里摆好的锚点→球心距离，只有这一处定义")
	var lo := INF
	var hi := 0.0
	for i in 180:
		await wait_physics_frames(1)
		var distance := anchor.distance_to(ball.global_position)
		lo = minf(lo, distance)
		hi = maxf(hi, distance)
	assert_almost_eq(lo, rope_length, 0.01, "吊着不动时球应精确停在绳长尽头")
	assert_almost_eq(hi, rope_length, 0.01)
	assert_lt(ball.linear_velocity.length(), 0.05, "从静止摆好的球应该一直静止（不会自己荡起来）")
	var horizontal := Vector2(ball.global_position.x - anchor.x,
			ball.global_position.z - anchor.z).length()
	assert_lt(horizontal, 0.01, "球应停在锚点正下方")
	assert_lt(_rope_bend(tether, anchor, ball), 0.01, "绷直的绳子必须是一条直线，不能有肚子")


## 绳子只能拉：摆起来时球心离锚点任何时候都不许超过绳长（旧关节的实测是 +2.98% 的伸缩）
func test_swinging_tether_never_stretches_the_rope() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(3)
	var tether := _tether(chamber)
	var anchor := tether.global_position
	var ball := _tether_ball(chamber)
	var rope_length := tether.rope_length
	# 用冲量给初速（抓取/瞬移会和约束抢刚体，见文件头）
	var launch := sqrt(2.0 * _effective_gravity(ball) * rope_length
			* (1.0 - cos(deg_to_rad(SWING_ANGLE))))
	ball.apply_central_impulse(Vector3(launch * ball.mass, 0.0, 0.0))
	var lo := INF
	var hi := 0.0
	var peak := 0.0
	for i in 180:
		await wait_physics_frames(1)
		var distance := anchor.distance_to(ball.global_position)
		lo = minf(lo, distance)
		hi = maxf(hi, distance)
		peak = maxf(peak, ball.linear_velocity.length())
	assert_gt(peak, launch * 0.85, "给这么一下，球应该真的荡起来")
	assert_lt(peak, launch * 1.02, "绳约束不该给球注入能量")
	assert_lte(hi, rope_length * ROPE_STRETCH_LIMIT,
		"绳子不能被拉长（实测摆动中超出 +0.000%）")
	assert_gte(lo, rope_length - 0.02, "60° 摆幅全程张力为正，绳子不该松")
	# 模拟出来的绳子总长也必须 ≈ 绳长（拉长了就说明约束没解开）
	assert_almost_eq(tether.simulated_rope_length(), rope_length, ROPE_SIM_LENGTH_TOLERANCE)


## 这是"绳子"和 v0.2.35 那个刚性连杆的分界线：球被顶向锚点时，绳子必须松下来。
## 关节会把球钉在半径 L 的球面上（lo 恒等于 L），所以这条用例换回 PinJoint3D 立刻红。
func test_rope_goes_slack_when_the_ball_moves_toward_the_anchor() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(3)
	var tether := _tether(chamber)
	var anchor := tether.global_position
	var ball := _tether_ball(chamber)
	var rope_length := tether.rope_length
	# 正下方朝锚点给一记冲量（球的重力是 24，6 m/s 能升 0.75m）
	ball.apply_central_impulse(Vector3(0.0, INWARD_IMPULSE_SPEED * ball.mass, 0.0))
	var closest := INF
	var max_bend := 0.0
	var max_speed := 0.0
	for i in 240:
		await wait_physics_frames(1)
		closest = minf(closest, anchor.distance_to(ball.global_position))
		max_bend = maxf(max_bend, _rope_bend(tether, anchor, ball))
		max_speed = maxf(max_speed, ball.linear_velocity.length())
	assert_lt(closest, rope_length * 0.85,
		"球应该真的朝锚点去了、绳子松掉（实测最近 1.70m / 绳长 2.4m）")
	assert_gt(max_bend, 0.1, "松掉的绳子必须垂下来弯成一条弧（实测最大弯曲 0.295m）")
	assert_lt(max_speed, ball.max_speed + 0.001, "松弛再绷紧也不该把球甩飞（速度在上限内）")
	assert_almost_eq(tether.simulated_rope_length(), rope_length, ROPE_SIM_LENGTH_TOLERANCE,
		"松下来的是形状：总长仍必须 ≈ 绳长")


## 绳子的视觉：ROPE_SEGMENTS 段单位圆柱（模板 + 复制），粗细 = rope_radius，
## 首段从锚点起、末段到球心止，每段两端各叠 rope_radius（接缝不露缺口）。
func test_rope_visual_is_segments_of_the_right_thickness() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(3)
	var tether := _tether(chamber)
	var anchor := tether.global_position
	var ball := _tether_ball(chamber)
	await wait_physics_frames(30)
	var segments := _rope_segments(tether)
	assert_eq(segments.size(), TetherBall.ROPE_SEGMENTS, "绳子视觉的段数应等于 ROPE_SEGMENTS")

	var visual_length := 0.0
	for segment in segments:
		assert_almost_eq(segment.global_transform.basis.x.length(), tether.rope_radius, 0.0001,
			"每段的粗细都应由 rope_radius 决定")
		visual_length += segment.global_transform.basis.y.length()
	assert_almost_eq(visual_length,
		anchor.distance_to(ball.global_position) + tether.rope_radius * 2.0 * segments.size(),
		0.05, "把每段两端各叠 rope_radius 之后，总长应等于'锚点→球心'加那些重叠")
	# 首段的上端在锚点上（多伸的 rope_radius 扎进横臂里）、末段的下端在球心下方
	var first := segments[0]
	var last := segments[segments.size() - 1]
	assert_lt((first.global_transform * Vector3(0.0, -0.5, 0.0) - anchor).length(), 0.05,
		"第一段的上端应在锚点附近（多伸的 rope_radius 扎进横臂里）")
	assert_lt((last.global_transform * Vector3(0.0, 0.5, 0.0)
			- ball.global_position).length(), 0.05, "最后一段的下端应落在球心附近（多伸的 rope_radius 扎进球里）")


func test_player_can_still_push_the_tethered_ball() -> void:
	# 拴住 ≠ 钉死：球还是刚体，玩家走过去的推动（player_controller._push_rigid_bodies）照样有效
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var anchor := _tether(chamber).global_position
	var ball := _tether_ball(chamber)
	var start := ball.global_position
	var rope_length := anchor.distance_to(start)
	_stand_in_front_of_tether(anchor)
	await wait_physics_frames(5)
	_aim_at(_player, ball.global_position)
	Input.action_press("move_forward")
	await wait_physics_frames(120)
	Input.action_release("move_forward")
	assert_gt(start.distance_to(ball.global_position), 0.3,
		"玩家撞上去，拴住的球应该真的被撞开（v0.2.35 实测位移 1.8m）")
	assert_lte(anchor.distance_to(ball.global_position), rope_length * ROPE_STRETCH_LIMIT,
		"被撞开之后绳子也拉不长")

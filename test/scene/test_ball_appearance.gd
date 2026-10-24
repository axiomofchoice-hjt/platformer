extends "res://test/scene_case.gd"

## 球的外观与状态契约。
##
## 球离眼睛只有 0.8m，场景里只有一盏方向光（v0.2.68 起是太阳；原 4 盏点光已默认关闭）
## + 很弱的环境光（白色，energy 0.3），朝玩家那一面仍然偏暗（v0.2.67 在 4 盏点光下实测
## 最暗处亮度 0.10、中位 0.43）。材质里那点自发光（0.15）把暗面顶起来，免得走动时那块
## 暗面在球面上扫过被当成"残影"。材质定义在 scenes/ball.tscn，这里只钉住它没被删掉。

## 球半径（球心静止时的高度）
const REST_Y := 0.3


func _make_ball(pos := Vector3(0, 0.5, 0)) -> Ball:
	return _spawn_ball(pos) as Ball


## 场景里的球体材质（surface_material_override/0）
func _surface_material(ball: Ball) -> StandardMaterial3D:
	var mesh := ball.get_node("MeshInstance3D") as MeshInstance3D
	assert_not_null(mesh, "球场景里应有 MeshInstance3D")
	return mesh.get_surface_override_material(0) as StandardMaterial3D


func test_material_lifts_the_dark_side_with_emission() -> void:
	var material := _surface_material(_make_ball())
	assert_not_null(material, "球体应该带 surface_material_override/0 上的 StandardMaterial3D")
	assert_true(material.emission_enabled, "自发光必须开着：否则球朝向玩家的背光面近乎全黑，走动时那块暗面会扫成残影")
	assert_gt(material.emission_energy_multiplier, 0.0, "自发光强度要大于 0，否则等于没开")
	# 自发光颜色默认是黑色，只开开关不设颜色等于没开
	assert_gt(material.emission.r + material.emission.g + material.emission.b, 0.0, "自发光颜色不能是黑色的")


func test_ball_is_in_the_grabbable_group_and_never_sleeps() -> void:
	var ball := _make_ball()
	assert_true(ball.is_in_group(Ball.GROUP), "玩家靠这个组找可抓取物体")
	# 睡眠刚体不积分重力、写 velocity 也唤不醒，是"放下后球悬在半空"的成因之一（CHANGELOG v0.2.18）
	assert_false(ball.can_sleep, "球不该睡眠")


# --- "可抓取"提亮提示 ---------------------------------------------------------

func test_highlight_lightens_to_a_lighter_shade_of_the_same_color() -> void:
	var ball := _make_ball()
	var material := _surface_material(ball)
	var base := ball.base_color()

	ball.set_highlighted(true)
	assert_true(ball.is_highlighted())
	var expect := base.lightened(Ball.HIGHLIGHT_LIGHTEN)
	assert_true(material.albedo_color.is_equal_approx(expect),
		"提亮色应是原色的浅色 %s（实测 %s）" % [expect, material.albedo_color])
	assert_gt(material.albedo_color.get_luminance(), base.get_luminance(), "提亮后必须更浅")
	assert_true(material.emission.is_equal_approx(material.albedo_color),
		"自发光颜色必须跟着本体走（场景里的不变量），否则提亮后自发光会留在原来的深色上")

	ball.set_highlighted(false)
	assert_false(ball.is_highlighted())
	assert_true(material.albedo_color.is_equal_approx(base), "关掉提示要还原成原色")


func test_highlight_is_idempotent_and_does_not_leak_to_another_ball() -> void:
	var first := _make_ball(Vector3(0, 0.5, 0))
	var second := _make_ball(Vector3(2, 0.5, 0))
	var second_material := _surface_material(second)

	first.set_highlighted(true)
	first.set_highlighted(true)  # 每物理帧都会调一次，重复调用不该改变结果
	assert_true(first.is_highlighted())
	assert_false(second.is_highlighted(), "提亮只该作用在准星指着的那一颗球上")
	assert_true(second_material.albedo_color.is_equal_approx(second.base_color()),
		"另一颗球的颜色不该被改动（材质必须是每颗球独立的副本）")


# --- 阻尼：只在接触时衰减（v0.2.32）---------------------------------------------
#
# 两条独立契约，缺一不可：① 飞行中一点速度都不能掉；② 碰到东西必须真的掉速。
# 只断言"属性等于常量"两条都抓不到（引擎那对旋钮写 0 但 mode 是 COMBINE 时，
# 项目默认的 0.1 会偷偷加回来，属性断言照样通过）。

func test_ball_keeps_its_speed_in_flight() -> void:
	# v0.2.30 的 linear_damp 是**全程**生效的，等于给球加了空气阻力：被抛出/掉下平台后
	# 球会在半路掉速（实测 1 秒只剩 60.5%），而玩家（CharacterBody3D）本来就不吃阻尼。
	# 这里在高空给它一个水平初速（不接触任何东西），量 1 秒后的剩余速度。
	var ball := _make_ball(Vector3(0, 80, 0))
	ball.linear_velocity = Vector3(10, 0, 0)
	ball.angular_velocity = Vector3(0, 8, 0)
	await wait_physics_frames(1)
	var v0 := Vector2(ball.linear_velocity.x, ball.linear_velocity.z).length()
	var w0 := ball.angular_velocity.length()
	await wait_physics_frames(60)
	var v1 := Vector2(ball.linear_velocity.x, ball.linear_velocity.z).length()
	var w1 := ball.angular_velocity.length()

	assert_almost_eq(v1 / v0, 1.0, 0.01,
		"1 秒后水平速度应一点不掉（v0.2.30 的全称阻尼会掉到 60.5%%，实测 %.3f）" % (v1 / v0))
	assert_almost_eq(w1 / w0, 1.0, 0.01,
		"角速度同样不掉（实测 %.3f）——球在空中不该自己减速旋转" % (w1 / w0))


func test_ball_engine_damping_is_off_and_replaces_the_project_default() -> void:
	# 衰减已经搬到 _integrate_forces 里按接触施加，引擎那对旋钮必须归零。
	# 还要 REPLACE 而不是 COMBINE：0 值配 COMBINE 会把项目里的
	# physics/3d/default_linear_damp(0.1) 加回来，球又变成空中掉速。
	var ball := _make_ball()
	assert_eq(ball.linear_damp_mode, RigidBody3D.DAMP_MODE_REPLACE)
	assert_eq(ball.angular_damp_mode, RigidBody3D.DAMP_MODE_REPLACE)
	assert_almost_eq(ball.linear_damp, 0.0, 0.001)
	assert_almost_eq(ball.angular_damp, 0.0, 0.001)


func test_ball_rolls_to_a_stop_on_the_ground() -> void:
	# 接触阻尼的第一条契约：在地上推一下要停下来。
	# 对照组把 contact_damp 归零——只断言"最后速度很小"抓不到阻尼没生效，
	# 球和地面的摩擦自己也会减速（实测无阻尼时 5m/s 推出仍能滑 50 多米）。
	# 这条同时钉住接触检测本身：max_contacts_reported 忘了设时 get_contact_count()
	# 恒为 0，整套阻尼静默失效，这里会变成"对照组和实验组一样快"。
	_make_floor(Vector3(120, 1, 8))
	var damped := _make_ball(Vector3(0, REST_Y, -2))
	var drifting := _make_ball(Vector3(0, REST_Y, 2))
	drifting.contact_damp = 0.0
	damped.linear_velocity = Vector3(5, 0, 0)
	drifting.linear_velocity = Vector3(5, 0, 0)

	await wait_physics_frames(120)
	var damped_v := Vector2(damped.linear_velocity.x, damped.linear_velocity.z).length()
	var drift_v := Vector2(drifting.linear_velocity.x, drifting.linear_velocity.z).length()
	assert_lt(damped_v, drift_v * 0.7,
		"接触阻尼必须真的吃掉水平速度（2s 后 %.3f，无阻尼对照组 %.3f）" % [damped_v, drift_v])

	# 而且要真的停住，不是"比对照组慢一点"
	await wait_physics_frames(600)
	var stopped := Vector2(damped.linear_velocity.x, damped.linear_velocity.z).length()
	assert_lt(stopped, 0.2, "推一下之后应在几秒内停住（实测 %.3f m/s，从 x=0 滑到 x=%.2f）" % [
		stopped, damped.global_position.x])


func test_ball_impact_eats_vertical_speed_once_per_touch() -> void:
	# 撞击阻尼：每次接触的**第一帧**把垂直速度乘 impact_keep。
	# 这里量的是**回弹瞬间的垂直速度**（速度由负转正的那一帧，读到的就是求解器反弹后的速度）——
	# 比值应当**正好**是 impact_keep。不量回弹高度是因为"逐帧采样到的最高点"比连续顶点高
	# v·Δt/2，这个偏差对小回弹占比很大：重力对齐玩家（24 m/s²）后量高度会得到 0.352 而不是 0.25，
	# 而高度比的物理期望本来是 impact_keep²。测速度没有这个采样偏差。
	_make_floor(Vector3(40, 1, 8))
	var soft := _make_ball(Vector3(-3, REST_Y + 1.0, 0))
	soft.impact_keep = 0.5
	var hard := _make_ball(Vector3(3, REST_Y + 1.0, 0))
	hard.impact_keep = 1.0

	# 两颗球同时开始下落，必须一帧一帧地同时量（先量完一颗再量另一颗会错过它的第一次回弹）
	var balls: Array[Ball] = [soft, hard]
	var speeds := await _first_rebound_speeds(balls, 240)
	assert_gt(speeds[1], 1.0, "对照组应正常弹起（实测 %.3f m/s）" % speeds[1])
	assert_almost_eq(speeds[0] / speeds[1], 0.5, 0.03,
		"回弹速率比应正好是 impact_keep=0.5（实测 %.3f：%.3f vs %.3f m/s）" % [
			speeds[0] / speeds[1], speeds[0], speeds[1]])


## 每颗球各自第一次回弹的垂直速度（速度由负转正的那一帧）；同时跟踪多颗球。
##
## 这里刻意直连 `get_tree().physics_frame` 而不用 GUT 的 `wait_physics_frames(1)`：后者的
## awaiter 是 `_elapsed_frames > _wait` 才放行，实际比请求多推进一帧，采样点会落到反弹的**下一帧**，
## 而那一帧已经扣掉一个重力步（球重力 24 → 0.4 m/s），比值从 0.5 变成 0.433（实测）。
func _first_rebound_speeds(balls: Array[Ball], frames: int) -> Array[float]:
	var speeds: Array[float] = []
	var prev: Array[float] = []
	var pending: Array[bool] = []
	for i in balls.size():
		speeds.append(0.0)
		prev.append(0.0)
		pending.append(true)
	for f in frames:
		await get_tree().physics_frame
		for i in balls.size():
			var vy := balls[i].linear_velocity.y
			if pending[i] and vy > 0.0 and prev[i] <= 0.0:
				pending[i] = false
				speeds[i] = vy
			prev[i] = vy
		if not pending.has(true):   # 全部球都收到第一次回弹了
			break
	return speeds


# --- 重力：与玩家一致（v0.2.33；v0.2.65 起项目默认重力就是玩家的 24）--------------

func test_ball_gravity_matches_the_player() -> void:
	# v0.2.65：项目默认重力就是玩家的 24 m/s²，道具不再按比值缩放。
	# 这条钉住"世界只有一个重力来源"：项目默认值必须等于玩家 gravity，球必须是 1.0。
	var player := _spawn_player()
	var world_gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
	var ball := _make_ball()
	assert_almost_eq(world_gravity, float(player.get("gravity")), 0.01,
		"项目默认重力 %.2f 应等于玩家 gravity %.2f（否则同一个房间两套重力）" % [
			world_gravity, float(player.get("gravity"))])
	assert_almost_eq(ball.gravity_scale, 1.0, 0.01,
		"道具不再需要逐体缩放（实测 %.4f）" % ball.gravity_scale)
	assert_almost_eq(world_gravity * ball.gravity_scale, float(player.get("gravity")), 0.01,
		"球感受到的有效重力必须与玩家一致")


func test_ball_falls_at_the_same_rate_as_the_player() -> void:
	# 行为版：同一高度同时放手，玩家（自己在代码里积分 gravity）与球（走项目默认重力）
	# 必须同速下落——这是"世界自洽"真正对外可见的形式。
	# 只断言属性等于常量抓不到这个：以前球是 1g、玩家 2.45g，同样 0.5s 玩家落 2.90m、
	# 球只落 1.18m（差 1.72m），而屏幕上看不出任何异常。
	var player := _spawn_player(Vector3(0, 40, 0))
	var ball := _make_ball(Vector3(6, 40, 0))
	await wait_physics_frames(2)
	var player_y := player.global_position.y
	var ball_y := ball.global_position.y
	await wait_physics_frames(30)
	var player_fall := player_y - player.global_position.y
	var ball_fall := ball_y - ball.global_position.y
	assert_almost_eq(ball_fall, player_fall, 0.05,
		"同样 30 帧（0.5s）里玩家落 %.4fm、球落 %.4fm，必须一致" % [player_fall, ball_fall])
	assert_almost_eq(ball.linear_velocity.y, player.velocity.y, 0.1,
		"末速也要一致（玩家 %.2f、球 %.2f）" % [player.velocity.y, ball.linear_velocity.y])


# --- 速度上限（安全网，v0.2.34）--------------------------------------------------

func test_ball_speed_is_capped() -> void:
	# 和玩家的 max_fall_speed 是同一类保护：位置被挤住/吃到异常冲量时速度不能无限涨。
	# 这里直接给一个荒唐的初速（200 m/s），一帧之后必须已经被截到上限。
	# 放在高空避免撞到任何东西（上限只在 _integrate_forces 里施加，撞到东西会掩盖它）。
	var ball := _make_ball(Vector3(0, 400, 0))
	var cap: float = ball.max_speed
	ball.linear_velocity = Vector3(0, -200, 0)
	await wait_physics_frames(1)
	assert_almost_eq(ball.linear_velocity.length(), cap, 0.01,
		"线速度应被 max_speed=%.1f 截住（实测 %.3f）" % [cap, ball.linear_velocity.length()])
	# 斜向：截的是速度**长度**而不是某一根轴。截完这一帧重力还会把 y 拉低 0.4，
	# 于是下一帧读到的长度已经低于上限、不再触发截断（实测 29.77），这是对的。
	ball.linear_velocity = Vector3(300, 300, 300)
	await wait_physics_frames(1)
	var diagonal := ball.linear_velocity.length()
	assert_lte(diagonal, cap + 0.01, "斜向速度不能超过上限（实测 %.3f）" % diagonal)
	assert_gt(diagonal, cap - 1.0,
		"但也不该被削掉远超一帧重力的量（实测 %.3f）" % diagonal)


func test_ball_speed_cap_leaves_headroom() -> void:
	# 上限必须高于关卡里真能跌出来的最大速度（用原房间净高 8m 当保守上界、球的重力与玩家
	# 同为 24 m/s²；v0.2.68 露天平地的最高可见点 4.1m），否则它就是削手感的隐藏旋钮而不是安全网。
	var ball := _make_ball()
	var world_gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
	var reachable := sqrt(2.0 * world_gravity * ball.gravity_scale * 8.0)
	assert_gt(ball.max_speed, reachable * 1.2,
		"上限 %.1f 应至少比关卡内可达的 %.1f m/s 高 20%%" % [ball.max_speed, reachable])

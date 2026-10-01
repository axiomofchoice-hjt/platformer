extends GutTest

## 球的外观与状态契约。
##
## 球离眼睛只有 0.8m，场景里只有 4 盏天花板点光、没有环境光，所以球朝玩家那一面偏暗
## （实测最暗处亮度 0.10、中位 0.43）。材质里那点自发光（0.15）把暗面顶起来，免得走动时
## 那块暗面在球面上扫过被当成"残影"。材质定义在 scenes/ball.tscn，这里只钉住它没被删掉。

const BallScene := preload("res://scenes/ball.tscn")


func _make_ball(pos := Vector3(0, 0.5, 0)) -> Ball:
	var ball := BallScene.instantiate() as Ball
	add_child_autofree(ball)
	ball.global_position = pos
	return ball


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
	# 睡眠刚体不积分重力、写 velocity 也唤不醒，是"放下后球悬在半空"的成因之一（GDD v0.2.18）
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


# --- 阻尼（v0.2.30）------------------------------------------------------------

func test_ball_damping_slows_it_down_in_flight() -> void:
	# 球被推一下之后要滑多久，是手感的一部分（v0.2.30 把阻尼由引擎默认的 0.1 调到 0.5）。
	# 这里在高空给它一个水平初速（不接触任何东西），量 1 秒后的剩余速度，钉住 e^(-damp·t)。
	# 只断言"属性等于常量"是抓不到阻尼有没有生效的——比如 mode 写成 COMBINE 就会变成
	# 0.1 + 0.5 = 0.6，而属性断言照样通过。
	var ball := _make_ball(Vector3(0, 80, 0))
	ball.linear_velocity = Vector3(10, 0, 0)
	ball.angular_velocity = Vector3(0, 8, 0)
	await wait_physics_frames(1)
	var v0 := Vector2(ball.linear_velocity.x, ball.linear_velocity.z).length()
	var w0 := ball.angular_velocity.length()
	await wait_physics_frames(60)
	var v1 := Vector2(ball.linear_velocity.x, ball.linear_velocity.z).length()
	var w1 := ball.angular_velocity.length()

	assert_almost_eq(v1 / v0, exp(-ball.damp), 0.02,
		"1 秒后水平速度应剩 e^(-damp)=%.3f（实测 %.3f）" % [exp(-ball.damp), v1 / v0])
	assert_almost_eq(w1 / w0, exp(-ball.damp), 0.02,
		"角速度同样按 e^(-damp) 衰减（实测 %.3f）" % (w1 / w0))


func test_ball_damping_replaces_the_project_default() -> void:
	# REPLACE 而不是 COMBINE：否则实际生效的是 项目默认(0.1) + 旋钮值，
	# 旋钮上写 0.5 实际却是 0.6（刻度表就对不上了）。
	var ball := _make_ball()
	assert_eq(ball.linear_damp_mode, RigidBody3D.DAMP_MODE_REPLACE)
	assert_eq(ball.angular_damp_mode, RigidBody3D.DAMP_MODE_REPLACE)
	assert_almost_eq(ball.linear_damp, ball.damp, 0.001)
	assert_almost_eq(ball.angular_damp, ball.damp, 0.001)
	assert_gt(ball.damp, 0.1, "应比引擎默认的 0.1 更黏（v0.2.30 的调参意图）")

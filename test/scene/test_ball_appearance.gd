extends GutTest

## 球的外观用例：手持球离眼睛只有 0.8m，场景里只有 4 盏天花板点光、没有环境光，
## 所以球朝玩家那面几乎全黑（实测最暗处亮度 0.10、中位 0.43）。走动/转视角时球相对灯的位置
## 一直在变，那块暗面会在球面上扫过，看起来就是"残影"。这里把"球必须有自发光"钉住，
## 防止以后有人把它删掉又不明所以。

const BallScene := preload("res://scenes/ball.tscn")


func _make_ball() -> Ball:
	var ball := BallScene.instantiate() as Ball
	add_child_autofree(ball)
	ball.global_position = Vector3(0, 0.5, 0)
	return ball


func test_ball_material_has_emission_to_lift_the_dark_side() -> void:
	var ball := _make_ball()
	var material := ball.surface_material()
	assert_not_null(material, "球体应该带 surface_material_override/0 上的 StandardMaterial3D")
	assert_true(material.emission_enabled, "自发光必须开着：否则球朝向玩家的背光面近乎全黑，走动时那块暗面会扫成残影")
	assert_gt(material.emission_energy_multiplier, 0.0, "自发光强度要大于 0，否则等于没开")
	# 自发光颜色默认是黑色，只开开关不设颜色等于没开
	assert_gt(material.emission.r + material.emission.g + material.emission.b, 0.0, "自发光颜色不能是黑色的")


func test_default_emission_is_the_documented_step() -> void:
	var ball := _make_ball()
	assert_almost_eq(ball.emission_energy(), float(Ball.EMISSION_STEPS[Ball.DEFAULT_EMISSION_STEP]),
		0.0001, "默认档位应与 EMISSION_STEPS[DEFAULT_EMISSION_STEP] 一致")


func test_emission_can_be_turned_off_and_restored() -> void:
	var ball := _make_ball()
	var original := ball.emission_energy()
	ball.set_emission_energy(0.0)
	assert_almost_eq(ball.emission_energy(), 0.0, 0.0001)
	assert_false(ball.surface_material().emission_enabled, "0 档要真的关掉自发光（游戏内 F4 用它对照原始外观）")
	ball.set_emission_energy(original)
	assert_almost_eq(ball.emission_energy(), original, 0.0001)
	assert_true(ball.surface_material().emission_enabled)


func test_cycle_emission_walks_the_steps_and_wraps_around() -> void:
	var ball := _make_ball()
	var start := ball.emission_energy()
	var seen: Array[float] = []
	for i in Ball.EMISSION_STEPS.size():
		var value := ball.cycle_emission()
		assert_almost_eq(ball.emission_energy(), value, 0.0001, "cycle_emission 的返回值必须等于材质里实际生效的值")
		seen.append(value)
	assert_almost_eq(ball.emission_energy(), start, 0.0001, "轮换一圈应回到起始档")
	for step in Ball.EMISSION_STEPS:
		assert_true(seen.has(float(step)), "档位 %s 应该在轮换里出现" % step)


func test_emission_steps_have_an_off_level_and_a_lifting_level() -> void:
	assert_true(Ball.EMISSION_STEPS.has(0.0), "要有一档'关'用来与原始外观对照")
	var lifted := false
	for step in Ball.EMISSION_STEPS:
		if float(step) >= 0.1:
			lifted = true
	assert_true(lifted, "至少要有一档明显抬亮暗面的值")

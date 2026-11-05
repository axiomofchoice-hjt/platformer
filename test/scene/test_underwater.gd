extends "res://test/scene_case.gd"

## 水下渲染（v0.2.90，用户要求「做水下渲染」）。
##
## 这些用例不依赖关卡：Water + WorldEnvironment + Camera3D + UnderwaterEffect，直接钉住
## ① 相机在水面以下且池内 → 覆盖层打开、Environment 的雾被打开并调成青蓝色；
## ② 相机在水面以上 / 池外（即使 y 很低）→ 不触发；
## ③ 回到水面以上 → 雾逐项恢复原值（不能把整个场景的雾永久改掉）。
## 关卡里的 3m 深池、池内爬梯、玩家落水后的相机位置由 test_chamber_01 钉。


func _make_rig() -> Dictionary:
	var water := Water.new()
	water.size = Vector2(4.0, 3.0)
	water.position = Vector3(0.0, 2.0, 0.0)
	add_child_autofree(water)

	var env := Environment.new()
	env.fog_enabled = false
	env.fog_density = 0.01
	env.fog_light_color = Color(0.5, 0.55, 0.6)
	env.fog_sky_affect = 0.25
	var world := WorldEnvironment.new()
	world.environment = env
	add_child_autofree(world)

	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 3.0, 0.0)
	add_child_autofree(cam)
	cam.current = true

	var effect := UnderwaterEffect.new()
	effect.water = water
	effect.world_environment = world
	add_child_autofree(effect)
	return {"water": water, "env": env, "camera": cam, "effect": effect}


## 相机在水面以下 + 池内 → 打开；水面以上 / 池外 → 关闭。
func test_the_underwater_effect_turns_on_only_below_the_surface_inside_the_pool() -> void:
	var rig := _make_rig()
	var camera: Camera3D = rig["camera"]
	var effect: UnderwaterEffect = rig["effect"]
	var env: Environment = rig["env"]

	await wait_process_frames(2)
	assert_false(effect.is_active(), "开局相机在水面上，水下效果应关闭")
	assert_false(effect.overlay().visible, "关闭时覆盖层不可见")
	assert_false(env.fog_enabled, "关闭时不应改场景的雾")

	# 水面以下、池子中心：打开
	camera.global_position = Vector3(0.0, 1.0, 0.0)
	await wait_process_frames(2)
	assert_true(effect.is_active(), "相机在池内水面以下应打开水下效果")
	assert_true(effect.overlay().visible, "打开时覆盖层可见")
	assert_true(env.fog_enabled, "打开时应启用场景雾")
	assert_almost_eq(env.fog_density, UnderwaterEffect.FOG_DENSITY, 0.001, "水下雾密度")
	assert_almost_eq(env.fog_light_color.r, UnderwaterEffect.FOG_COLOR.r, 0.001, "水下雾色 R")
	assert_almost_eq(env.fog_light_color.g, UnderwaterEffect.FOG_COLOR.g, 0.001, "水下雾色 G")
	assert_almost_eq(env.fog_light_color.b, UnderwaterEffect.FOG_COLOR.b, 0.001, "水下雾色 B")
	assert_almost_eq(env.fog_sky_affect, 1.0, 0.001, "水下天空也应被雾盖住")

	var overlay := effect.overlay()
	assert_not_null(overlay.material, "覆盖层应有材质")
	if overlay.material is ShaderMaterial:
		var shader := (overlay.material as ShaderMaterial).shader
		assert_not_null(shader, "覆盖层应挂 shader")
		if shader != null:
			assert_true(shader.code.contains("TIME"), "水下焦散仍应随 TIME 动")
			assert_true(shader.code.contains("hint_screen_texture"),
				"覆盖层应取已经画好的 3D 画面做颜色/扭曲")

	# 水面以下但在池外（池子 x∈[-2,2]）：不能打开
	camera.global_position = Vector3(10.0, 1.0, 0.0)
	await wait_process_frames(2)
	assert_false(effect.is_active(), "水面以下但在池外不应触发（否则压低镜头就整屏变蓝）")
	assert_false(overlay.visible)

	# 回到水面以上：关闭并恢复 Environment
	camera.global_position = Vector3(0.0, 1.0, 0.0)
	await wait_process_frames(2)
	assert_true(effect.is_active(), "先回到水下")
	camera.global_position = Vector3(0.0, 3.0, 0.0)
	await wait_process_frames(2)
	assert_false(effect.is_active(), "回到水面以上应关闭")
	assert_false(overlay.visible, "关闭时覆盖层应隐藏")
	assert_false(env.fog_enabled, "离开水面应恢复原来的 fog_enabled")
	assert_almost_eq(env.fog_density, 0.01, 0.001, "离开水面应恢复原来的雾密度")
	assert_almost_eq(env.fog_light_color.r, 0.5, 0.001, "离开水面应恢复原来的雾色")
	assert_almost_eq(env.fog_sky_affect, 0.25, 0.001, "离开水面应恢复原来的天空雾影响")


## 用户连续反馈「水里视角扭曲太大了」「还是晃」：屏幕折射默认关闭。
## 0.0006（1600 宽约 1.4px）仍被感知，所以 v0.2.92 把 wobble 定为 0.0；
## 水下只保留青蓝吸收/雾/焦散/暗角。要恢复一点水感可调到 0.0004~0.0006。
func test_the_underwater_screen_warp_is_off_by_default() -> void:
	var rig := _make_rig()
	var effect: UnderwaterEffect = rig["effect"]
	await wait_process_frames(2)
	var overlay := effect.overlay()
	assert_not_null(overlay.material, "覆盖层应有材质")
	if overlay.material is ShaderMaterial:
		var shader := (overlay.material as ShaderMaterial).shader
		assert_not_null(shader, "覆盖层应挂 shader")
		if shader != null:
			var wobble := _shader_float_default(shader.code, "wobble")
			assert_eq(wobble, 0.0, "水下屏幕折射应默认关闭，镜头不再被整屏晃动")


## 没有显式传 water / world_environment 时，按 Water.GROUP 和父节点下的 WorldEnvironment 找。
func test_the_effect_can_find_the_water_and_environment_by_itself() -> void:
	var water := Water.new()
	water.size = Vector2(4.0, 3.0)
	water.position = Vector3(0.0, 2.0, 0.0)
	add_child_autofree(water)
	var world := WorldEnvironment.new()
	world.name = "WorldEnvironment"
	world.environment = Environment.new()
	add_child_autofree(world)
	var effect := UnderwaterEffect.new()
	add_child_autofree(effect)
	await wait_process_frames(2)
	assert_true(is_instance_valid(effect.water), "应能按组找到 Water")
	assert_eq(effect.environment(), world.environment, "应能按父节点下的 WorldEnvironment 找到 Environment")


## 从 shader 源码里读一个 float uniform 的默认值（例如 `uniform float wobble ... = 0.0006;`）。
## 读不到时返回 -1，让用例直接变红。
func _shader_float_default(code: String, uniform_name: String) -> float:
	var re := RegEx.new()
	if re.compile("uniform\\s+float\\s+" + uniform_name + "\\b[^=]*=\\s*([0-9.]+)") != OK:
		return -1.0
	var found := re.search(code)
	if found == null:
		return -1.0
	return float(found.get_string(1))


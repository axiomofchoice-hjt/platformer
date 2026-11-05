extends "res://test/scene_case.gd"

## 关卡（chamber_01）的生成结果契约：地形、光照、玻璃、可站立平台。

## 用户要求"扩大地面"后的实际尺寸。故意不引用 `ChamberScript.GROUND_SIZE`：
## 否则把常量改回 20 时用例会跟着一起变，测不出"地面又缩回去了"。
const EXPECTED_GROUND_SIZE := 60.0
const PlayerScript := preload("res://scripts/player_controller.gd")


func test_chamber_generates_terrain_bodies() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var bodies := 0
	for child in chamber.get_children():
		if child is StaticBody3D:
			bodies += 1
	assert_gte(bodies, 15)


func test_floor_exists_and_player_stands_on_it() -> void:
	_spawn_chamber_with_player()
	await wait_physics_frames(40)
	assert_true(_player.is_on_floor())


## 左上角必须有版本号，且它显示的就是 project.godot 里那一个（v0.2.58 加）。
## 这条用例挡的是"版本号写死在两个地方、各说各的"——实机反馈时它是我唯一的依据。
## 道具记录器（v0.2.59，v0.2.64 起从 F3 挪到 F4，v0.2.76 再挪到 **F5**）：开 → 跑几帧 → 关，文件里要有 18 列的表头和数据行。
## 它是排查"道具被玩家推动/转动"唯一的实机证据来源，坏了就等于又回到靠猜。
func test_the_prop_recorder_writes_a_csv() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(5)
	var dev := chamber.get_node("DevTools") as DevTools
	dev.toggle_record()
	var path: String = dev._record_path
	assert_ne(path, "", "记录器应给出文件路径")
	await wait_physics_frames(5)
	dev.toggle_record()
	var file := FileAccess.open(path, FileAccess.READ)
	assert_not_null(file, "记录文件应可读（%s）" % path)
	if file == null:
		return
	var header := file.get_csv_line()
	assert_eq(header.size(), 18, "表头应有 18 列（frame/name/位姿/速度/玩家位置）")
	assert_eq(header[1], "name")
	var rows := 0
	while not file.eof_reached():
		var line := file.get_csv_line()
		if line.size() >= 18 and line[0] != "":
			rows += 1
	assert_gt(rows, 0, "至少应写进一帧数据（实测 %d 行）" % rows)


func test_the_version_label_shows_the_project_version() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var label := chamber.get_node_or_null("VersionLabel/Label") as Label
	assert_not_null(label, "左上角应显示版本号（区分实机跑的是哪个包）")
	assert_eq(label.text, "v" + str(ProjectSettings.get_setting("application/config/version")),
		"版本号应与 project.godot 的 application/config/version 一致")


## 光照（v0.2.68）：房间改成露天平地后，主光是场景里的那盏太阳。
## 但用户要求"原来的光源逻辑不要删"：4 盏角落点光默认不生成，手动调用 `_build_lights()`
## 仍应能原样建出来（4 盏、每盏都投影）——这条用例同时钉住"默认是阳光"和"旧逻辑还活着"。
func test_sunlight_is_the_default_and_the_old_corner_lights_can_still_be_rebuilt() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var omnis := 0
	var suns: Array[DirectionalLight3D] = []
	for child in chamber.get_children():
		if child is OmniLight3D:
			omnis += 1
		elif child is DirectionalLight3D:
			suns.append(child as DirectionalLight3D)
	assert_eq(omnis, 0, "默认照明模式应是阳光：不应再生成 4 盏室内点光")
	assert_eq(suns.size(), 1, "关卡里应有且只有一盏太阳")
	if not suns.is_empty():
		assert_true(suns[0].shadow_enabled, "太阳应投影，平地上才看得出光的方向")
	assert_false(ChamberScript.INTERIOR_LIGHTS_ENABLED, "默认应是阳光模式（true 才回到室内点光）")
	assert_eq(ChamberScript.LIGHT_CORNERS.size(), 4, "原 4 盏角落点光的位置数据应保留")

	chamber._build_lights()
	var rebuilt := 0
	for child in chamber.get_children():
		if child is OmniLight3D:
			rebuilt += 1
			assert_true((child as OmniLight3D).shadow_enabled, "重建的点光应保持原来的投影设置")
	assert_eq(rebuilt - omnis, ChamberScript.LIGHT_CORNERS.size(),
		"原来的光源逻辑应仍能用：手动调用应再建出 4 盏角落点光")


## v0.2.68：房间改成露天平地，随后用户要求"去掉隐形墙，扩大地面"。
## 现在只有 60×60 的可见地面（v0.2.88 起被水池切成四块）：没有天花板、没有墙，
## 也没有任何隐形碰撞。走出边缘会掉下去（复位由 test_falling_off_the_ground_returns_to_the_spawn 钉住）。
func test_the_open_ground_is_large_and_has_no_invisible_walls() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var bodiless := 0
	var grounds := 0
	var ground_area := 0.0
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	var tallest_visible := 0.0
	for child in chamber.get_children():
		if not (child is StaticBody3D):
			continue
		var mesh := child.get_node_or_null("Mesh") as MeshInstance3D
		if mesh == null:
			bodiless += 1
			continue
		var box := mesh.mesh as BoxMesh
		if box == null:
			continue
		tallest_visible = maxf(tallest_visible, child.position.y + box.size.y * 0.5)
		if absf(child.position.y + box.size.y * 0.5) < 0.001:
			grounds += 1
			ground_area += box.size.x * box.size.z
			min_x = minf(min_x, child.position.x - box.size.x * 0.5)
			max_x = maxf(max_x, child.position.x + box.size.x * 0.5)
			min_z = minf(min_z, child.position.z - box.size.z * 0.5)
			max_z = maxf(max_z, child.position.z + box.size.z * 0.5)
	var edge := EXPECTED_GROUND_SIZE * 0.5
	var hole := ChamberScript.water_inner_size()
	assert_eq(bodiless, 0, "四边的隐形碰撞墙应已全部去掉")
	assert_eq(grounds, 4, "水池把 60×60 地面切成四块")
	assert_almost_eq(ground_area, EXPECTED_GROUND_SIZE * EXPECTED_GROUND_SIZE - hole.x * hole.y,
		0.01, "四块地板的面积之和应等于 60×60 减去水池洞口")
	assert_almost_eq(min_x, -edge, 0.001, "地面的西边界")
	assert_almost_eq(max_x, edge, 0.001, "地面的东边界")
	assert_almost_eq(min_z, -edge, 0.001, "地面的北边界")
	assert_almost_eq(max_z, edge, 0.001, "地面的南边界")
	assert_lt(tallest_visible, 5.0,
		"不该再留下 8m 高的可见墙/天花板（关卡里最高的可见几何是 4.1m 的拴球横臂）")


## v0.2.68 补：用户实机反馈"v0.2.68 仍看到白色墙/天花板"——那不是几何，是 Environment
## 的**纯白底色**（background_mode = 纯色）在视觉上充当了白墙/白天花板。改成程序化天空后，
## 抬头是蓝天、远处有地平线，一眼就能看出是在室外。这条用例把"必须有天空"钉住。
func test_the_open_ground_has_a_sky_background() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var world := chamber.get_node_or_null("WorldEnvironment") as WorldEnvironment
	assert_not_null(world, "关卡里应有 WorldEnvironment")
	if world == null:
		return
	var env := world.environment
	assert_not_null(env, "WorldEnvironment 应带 Environment")
	if env == null:
		return
	assert_eq(env.background_mode, Environment.BG_SKY,
		"露天平地应使用天空背景；纯白底色会被当成白墙/白天花板")
	assert_not_null(env.sky, "天空资源不能为空")
	if env.sky == null:
		return
	assert_true(env.sky.sky_material is ProceduralSkyMaterial, "应使用程序化天空")


## v0.2.68：去掉隐形墙后，走出 60×60 地面会一直下落；掉到 y < -10 应自动回出生点，
## 不判失败、不弹失败层（否则走出边缘就是永久卡死）。
func test_falling_off_the_ground_returns_to_the_spawn() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(10)
	_player.global_position = Vector3(0.0, -20.0, 0.0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(30)
	assert_almost_eq(_player.global_position.x, -8.0, 0.05,
		"掉出地面后 x 应回到出生点（实测 %.3f）" % _player.global_position.x)
	assert_almost_eq(_player.global_position.z, 0.0, 0.05,
		"掉出地面后 z 应回到出生点（实测 %.3f）" % _player.global_position.z)
	assert_almost_eq(_player.global_position.y, 0.0, 0.1,
		"应落在出生点地面（实测 %.3f）" % _player.global_position.y)
	assert_false(chamber.is_player_dead(), "掉出地面不是被夹住，不该判失败")


func test_jumpable_platform_top_is_reachable() -> void:
	_spawn_chamber_with_player()
	await wait_physics_frames(5)
	_player.global_position = Vector3(4, 1.2, 0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(30)
	assert_lt(absf(_player.global_position.y - 1.0), 0.1)
	assert_true(_player.is_on_floor())


func test_glass_is_clear_and_casts_no_shadow() -> void:
	# 玻璃要够透明，且不能投实心阴影——投阴影会把它挡住的画面压暗，看起来像不透明
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var glass := 0
	for child in chamber.get_children():
		if not (child is StaticBody3D):
			continue
		var mesh := child.get_child(0) as MeshInstance3D
		if mesh == null or mesh.mesh == null:
			continue
		var mat := mesh.mesh.material as StandardMaterial3D
		if mat == null or mat.albedo_color.a >= 1.0:
			continue
		glass += 1
		assert_lt(mat.albedo_color.a, 0.25, "%s 应足够透明" % child.name)
		assert_eq(mat.transparency, BaseMaterial3D.TRANSPARENCY_ALPHA)
		assert_eq(mesh.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"%s 不应投实心阴影" % child.name)
	assert_gte(glass, 3, "关卡里应有 3 块玻璃")


func test_terrain_surfaces_carry_the_bounce_material() -> void:
	# 弹性由**表面**提供（球自身恢复系数是 0，见 chamber_01.gd 的 TERRAIN_BOUNCE）：
	# 每块非弹跳地形都要带这份材质，且与球自身相加后 < 1.0——Godot 是双方相加再夹到 1，
	# 两边都非零就会变成完全弹性（v0.2.29 修的"球在弹跳方块上永远弹不停"就是这个）。
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var ball := BallScene.instantiate() as RigidBody3D
	add_child_autofree(ball)
	var ball_bounce := 0.0
	if ball.physics_material_override != null:
		ball_bounce = ball.physics_material_override.bounce

	var checked := 0
	var pads := 0
	for child in chamber.get_children():
		if not (child is StaticBody3D):
			continue
		if child is BounceBlock:
			pads += 1
			continue  # 弹跳方块自带材质，由 test_bounce_block 管
		checked += 1
		var material := (child as StaticBody3D).physics_material_override
		assert_not_null(material, "%s 应带地形物理材质" % child.name)
		if material == null:
			continue  # 断言不会中断用例，缺材质时别再解引用
		assert_almost_eq(material.bounce, ChamberScript.TERRAIN_BOUNCE, 0.001,
			"%s 的恢复系数应是 TERRAIN_BOUNCE" % child.name)
		assert_lt(ball_bounce + material.bounce, 1.0,
			"%s 与球相加后应 < 1.0，否则球弹不停" % child.name)
	assert_gte(checked, 15, "关卡里应有足够多的白盒表面")
	assert_gte(pads, 2, "关卡里应有 2 块弹跳方块")


func test_wedged_player_does_not_accumulate_unbounded_speed() -> void:
	# 回归（v0.2.34）：玩家被塞进"玻璃柱↔橙色平台"那条 0.5m 死缝时会被楔住——move_and_slide()
	# 取消全部位移（含竖直方向），但 velocity.y 每帧仍被重力加下去、无人清零，实测 120 帧累积到
	# −48 m/s，一旦解楔就会以这个速度砸出去。上限（player_controller.max_fall_speed）负责把它按住。
	#
	# 注意这条缝**玩家走不进去也掉不进去**（见 docs/known-issues/2026-08-18-narrow-gap-low-jump.md），
	# 这里是把玩家直接放进缝心造出那个状态；所以本用例只钉"速度不会失控"，不钉"卡住"本身——
	# 以后若把这条缝填掉，玩家不再被楔住、速度自然也在上限内，用例照样通过。
	_spawn_chamber_with_player()
	await wait_physics_frames(2)
	_player.global_position = Vector3(1.75, 0.05, -1.0)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(120)
	var cap: float = _player.get("max_fall_speed")
	assert_gte(_player.velocity.y, -cap - 0.01,
		"楔住时下坠速度应被上限按住（上限 %.1f，实测 %.3f）" % [cap, _player.velocity.y])
	# 反向对照：没有上限的话这里会读到 −47.6 左右（见 CHANGELOG v0.2.34 的实测）
	assert_gt(cap, 20.0, "上限应高于关卡内可达的最大下坠速率，否则会削到正常跌落")


## F3 调试读数（v0.2.64，起因：实机看到 GPU 40%、问"正常吗"，答案必须有实机数字支撑）。
## 这条用例钉的是"按 F3 真的能看到读数"，而且读数里必须有那几项——少一项，实机就没法判断
## 是 GPU 在填像素（帧时间 >> CPU 时间）还是场景太复杂（draw call 上千）。
func test_f3_toggles_the_debug_readout() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var dev := chamber.get_node("DevTools") as DevTools
	var label := chamber.get_node_or_null("VersionLabel/DebugLabel") as Label
	assert_not_null(label, "调试读数面板应挂在 VersionLabel 层里（与版本号同一个 CanvasLayer）")
	if label == null:
		return
	assert_false(label.visible, "默认不该显示（不能白占着画面）")

	dev.toggle_debug()
	assert_true(label.visible, "按 F3 应显示读数")
	var text := label.text
	assert_true(text.contains("FPS"), "读数里应有 FPS：%s" % text)
	assert_true(text.contains("CPU"), "读数里应有 CPU 帧时间（判断卡在哪一侧）：%s" % text)
	assert_true(text.contains("draw"), "读数里应有每帧 draw call：%s" % text)
	assert_true(text.contains("图元"), "读数里应有图元数：%s" % text)
	assert_true(text.contains("MB"), "读数里应有显存：%s" % text)
	assert_true(text.contains("窗口"), "读数里应有实际渲染的窗口像素数：%s" % text)
	# 投影 pass 数：这是"40% GPU 花在哪"的那笔账。v0.2.68 起是阳光模式：
	# 0 盏点光 + 1 盏太阳 × 4 级 PSSM = 4 pass（v0.2.67 及之前是 4×6 + 4 = 28）
	assert_true(text.contains("太阳×4 级 = 4 pass"),
		"读数里应有每帧投影 pass 数（阳光模式实测应为 4）：%s" % text)
	# 记录状态行（F5）必须让开，否则两行字会叠在一起
	assert_gte(dev._record_label.position.y, 100.0, "记录状态行应让开读数面板")

	dev.toggle_debug()
	assert_false(label.visible, "再按 F3 应收起")
	assert_almost_eq(dev._record_label.position.y, 26.0, 0.001, "收起后记录状态行回到原位")


## 按键分工（v0.2.64 分流、v0.2.76 把记录键挪到 F5）：F3 = 调试读数、F5 = 道具记录，F4 空出来。
## 这条挡的是"记录器还挂在 F3/F4 上"或者两个键接到同一个函数——那会让实机一边看读数一边意外开始写 CSV。
## F4 那三行是 v0.2.76 新加的：换键最容易出的错是"新键接上了、旧键忘了拆"。
func test_f3_reads_f5_records_and_f4_is_dead() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var dev := chamber.get_node("DevTools") as DevTools

	chamber._unhandled_input(_key_event(KEY_F4))
	assert_null(dev._record, "F4 不该再开始记录（v0.2.76 起记录在 F5）")
	assert_eq(dev._record_path, "", "F4 不该给出记录文件路径")
	assert_false(dev._debug_visible, "F4 也不该变成读数键")

	chamber._unhandled_input(_key_event(KEY_F3))
	assert_null(dev._record, "F3 不该再开始记录")
	assert_eq(dev._record_path, "", "F3 不该给出记录文件路径")
	assert_true(dev._debug_visible, "F3 应打开调试读数")

	chamber._unhandled_input(_key_event(KEY_F5))
	assert_not_null(dev._record, "F5 应开始记录")
	var path: String = dev._record_path
	# 画面上那行提示是给实机用的（窗口版看不到控制台），键名必须跟着改，否则写着 F4 却要按 F5
	assert_true(dev._record_label.text.contains("F5"), "记录中的提示应写 F5：%s" % dev._record_label.text)
	await wait_physics_frames(4)
	chamber._unhandled_input(_key_event(KEY_F5))
	assert_null(dev._record, "再按 F5 应停止记录")
	assert_gt(dev._record_frame, 0, "记录期间应至少写进一帧（实测 %d）" % dev._record_frame)
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)  # 别把用例写出来的 CSV 留在工作区里


func _key_event(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	return event


## 钩索的固定悬挂点（v0.2.74）：关卡里摆 `GRAPPLE_ANCHOR_POSITIONS` 那 5 个环，
## 位置/可见性/入组都对，而且**站在出生点抬头正好 3 个在 14m 的范围内**——
## 少于 3 个，「取视角夹角最小」这条规则就没东西可选；多到 5 个，站在哪儿都一样。
## 另外钉住"锚点在 7m 以上"：玩家身高 1.8m、跳高 1.27m，挂低了会撞头。
func test_the_level_has_five_grapple_anchors_and_three_are_in_range_from_spawn() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(30)
	var anchors := get_tree().get_nodes_in_group(GrappleAnchor.GROUP)
	assert_eq(anchors.size(), 5, "关卡应摆 5 个固定悬挂点")
	var positions: Array[Vector3] = []
	for node in anchors:
		var anchor := node as GrappleAnchor
		assert_not_null(anchor, "组里只应有 GrappleAnchor")
		if anchor == null:
			continue
		assert_gt(anchor.global_position.y, 7.0,
			"锚点应在 7m 以上（玩家身高 1.8m + 跳高 1.27m，挂低了会撞头）")
		assert_true(anchor.get_node_or_null("Ring") is MeshInstance3D,
			"每个锚点都要有一个看得见的环（%s 没有）" % anchor.name)
		positions.append(anchor.global_position)

	for expected in ChamberScript.GRAPPLE_ANCHOR_POSITIONS:
		var found := false
		for actual in positions:
			if actual.distance_to(expected) < 1e-3:
				found = true
		assert_true(found, "缺少位置 %s 的锚点" % expected)

	# 出生点（脚踩地面）的绳扣 → 每个锚点的距离：正好 3 个在 14m 以内
	var pivot: Vector3 = _player.rope_pivot()
	var reachable := 0
	var distances := ""
	for actual in positions:
		var distance := actual.distance_to(pivot)
		if distance <= 14.0:
			reachable += 1
		distances += "%.2f " % distance
	assert_eq(reachable, 3,
		"开局应有 3 个锚点在 14m 内（实测距出生点：%s）" % distances)
	assert_not_null(_player.find_grapple_anchor(),
		"出生点按下右键应能挂上一个锚点")
	# 挂上的那个必须是离视线夹角最小的：开局视线朝 -Z（北），三个够得着的锚点里
	# ④ (-3.5, 7.5, -7) 在正前方偏左（夹角 47°），① (-8, 8, -3) 几乎在头顶（65°），
	# ② (0, 9, 0) 正东（90°）——所以该选 ④，不是"最近的那个"。
	var chosen: GrappleAnchor = _player.find_grapple_anchor()
	if chosen == null:
		return
	assert_almost_eq(chosen.global_position.distance_to(Vector3(-3.5, 7.5, -7.0)), 0.0, 1e-3,
		"出生点视线里夹角最小的是 ④（实测选中 %s）" % chosen.global_position)
	assert_true(_player.try_grapple(), "出生点右键应真的挂得上")
	assert_almost_eq(_player.grapple_anchor().distance_to(chosen.global_position), 0.0, 1e-4,
		"绳子应连到选中的那个锚点")
	_player.release_grapple()


## 水池（v0.2.87 静态；v0.2.88 加深；v0.2.90 挖到 3m 做水下渲染）：关卡里必须真的有水，
## 而且水位在几何之间——池底顶面 < 水面 < 池沿顶面。水面本身没有碰撞、CPU 没有每帧逻辑
## 这件事由 test_water.gd 单独钉；这里钉的是"池子真的摆出来了、尺寸/池壁/爬梯对得上"。
func test_the_level_has_a_deep_water_pool_with_rim_walls_and_ladder() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var water := chamber.get_node_or_null("Water") as Water
	assert_not_null(water, "关卡里应有 Water 节点")
	if water == null:
		return
	assert_not_null(water.surface(), "Water 应真的建出水面网格")

	var basin := chamber.get_node_or_null("WaterBasin") as StaticBody3D
	assert_not_null(basin, "水池应有池底 WaterBasin（玩家/道具站在它上面）")
	var rims: Array[StaticBody3D] = []
	for side in ["North", "South", "West", "East"]:
		var rim := chamber.get_node_or_null("WaterRim_" + side) as StaticBody3D
		assert_not_null(rim, "水池缺少 %s 段池沿" % side)
		if rim != null:
			rims.append(rim)
	assert_eq(rims.size(), 4, "水池应有四段池沿（南北通长、东西补中间）")

	# 尺寸关系：内沿 = 外沿 − 两侧池沿；水面盖住内沿；池底顶面低于水面、水面低于池沿顶面
	var inner := ChamberScript.water_inner_size()
	assert_almost_eq(water.size.x, inner.x, 0.001, "水面宽度应等于池子内沿")
	assert_almost_eq(water.size.y, inner.y, 0.001, "水面深度应等于池子内沿")
	assert_almost_eq(water.global_position.x, ChamberScript.WATER_CENTER.x, 0.001,
		"水面应在池子中心（x）")
	assert_almost_eq(water.global_position.z, ChamberScript.WATER_CENTER.z, 0.001,
		"水面应在池子中心（z）")
	assert_almost_eq(water.global_position.y, ChamberScript.WATER_SURFACE_Y, 0.001,
		"水面高度应是 WATER_SURFACE_Y")

	var basin_mesh := basin.get_node("Mesh") as MeshInstance3D
	var basin_box := basin_mesh.mesh as BoxMesh
	var basin_top := basin.position.y + basin_box.size.y * 0.5
	assert_almost_eq(basin_top, ChamberScript.WATER_BASIN_TOP, 0.001, "池底顶面高度")
	assert_almost_eq(basin_box.size.y, ChamberScript.WATER_BASIN_THICKNESS, 0.001,
		"池底厚度")
	assert_lt(basin_top, 0.0, "池底应在地面以下（挖深）")
	assert_lt(basin_top, water.global_position.y, "池底必须在水面之下，否则水就悬空了")
	assert_almost_eq(water.global_position.y - basin_top, 3.0, 0.001,
		"水深应是 3.00m（v0.2.88 是 0.60m；v0.2.90 为了让相机能入水加深）")
	for rim in rims:
		var rim_mesh := rim.get_node("Mesh") as MeshInstance3D
		var rim_box := rim_mesh.mesh as BoxMesh
		var rim_top := rim.position.y + rim_box.size.y * 0.5
		assert_almost_eq(rim_top, ChamberScript.WATER_RIM_HEIGHT, 0.001,
			"%s 的顶面高度" % rim.name)
		assert_lt(water.global_position.y, rim_top,
			"水面必须低于池沿顶面，否则看起来像水漫出来（%s）" % rim.name)

	# 池壁：地面只有 0.5m 厚，下面 2.28m 必须由四块 WaterWall_* 填成有碰撞的井壁。
	# 顶面 = -0.50（地板底面），底面 = 池底顶面；不能留缝，玩家不能横着走进地板下方。
	for side in ["North", "South", "West", "East"]:
		var wall := chamber.get_node_or_null("WaterWall_" + side) as StaticBody3D
		assert_not_null(wall, "3m 深池缺少 %s 段池壁" % side)
		if wall == null:
			continue
		var wall_mesh := wall.get_node("Mesh") as MeshInstance3D
		var wall_box := wall_mesh.mesh as BoxMesh
		var wall_top := wall.position.y + wall_box.size.y * 0.5
		var wall_bottom := wall.position.y - wall_box.size.y * 0.5
		assert_almost_eq(wall_top, -ChamberScript.FLOOR_THICKNESS, 0.001,
			"%s 顶面应接地板底面" % wall.name)
		assert_almost_eq(wall_bottom, ChamberScript.WATER_BASIN_TOP, 0.001,
			"%s 底面应接池底" % wall.name)

	# 池内爬梯：北壁、从池底到池沿顶面，朝池内（南）一侧可爬。
	var ladder := chamber.get_node_or_null("PoolLadder") as Ladder
	assert_not_null(ladder, "3m 深池应有一架池内爬梯，玩家才出得来")
	if ladder != null:
		assert_almost_eq(ladder.bottom_y(), ChamberScript.WATER_BASIN_TOP, 0.001,
			"爬梯底应在池底")
		assert_almost_eq(ladder.top_y(), ChamberScript.WATER_RIM_HEIGHT, 0.001,
			"爬梯顶应到池沿顶面")
		assert_almost_eq(ladder.outward(), Vector3(0.0, 0.0, 1.0), Vector3(0.001, 0.001, 0.001),
			"北壁的爬梯应朝池内（南，+Z）")
		assert_almost_eq(ladder.width, ChamberScript.WATER_LADDER_WIDTH, 0.001, "爬梯宽度")

	# 地面在水池内沿确实挖空了：从池子中心往下打射线，第一块实体应是池底（-2.78），
	# 而不是 y=0 的地板。
	var from := Vector3(ChamberScript.WATER_CENTER.x, 2.0, ChamberScript.WATER_CENTER.z)
	var to := Vector3(from.x, -4.0, from.z)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	var hit := chamber.get_world_3d().direct_space_state.intersect_ray(query)
	assert_false(hit.is_empty(), "池子中心往下应打到池底")
	if not hit.is_empty():
		assert_almost_eq(hit.position.y, ChamberScript.WATER_BASIN_TOP, 0.01,
			"池子中心应是洞口：射线应打到池底 %.2f，而不是地面 y=0（实测 %.3f）"
			% [ChamberScript.WATER_BASIN_TOP, hit.position.y])

	# 池壁真的挡人：在水下高度（y=-1.5，地板以下）往东打射线，应打到 WaterWall_East
	# 的内表面 x=-10.25，而不是穿到地板下面的空腔里。
	var side_from := Vector3(ChamberScript.WATER_CENTER.x, -1.5, ChamberScript.WATER_CENTER.z)
	var side_to := Vector3(ChamberScript.WATER_CENTER.x + 10.0, -1.5, ChamberScript.WATER_CENTER.z)
	var side_query := PhysicsRayQueryParameters3D.create(side_from, side_to, 1)
	var side_hit := chamber.get_world_3d().direct_space_state.intersect_ray(side_query)
	assert_false(side_hit.is_empty(), "水下往东应被池壁挡住")
	if not side_hit.is_empty():
		assert_eq(side_hit.collider.name, "WaterWall_East", "挡住的应是东侧池壁")
		assert_almost_eq(side_hit.position.x,
			ChamberScript.WATER_CENTER.x + inner.x * 0.5, 0.01,
			"东池壁内表面应和洞口边缘齐平")

	# 水在最里面：池沿不能盖到水面上（内沿面积 > 0）
	assert_gt(inner.x, 0.0, "池子内沿宽度应大于 0")
	assert_gt(inner.y, 0.0, "池子内沿深度应大于 0")


## 游泳与水下（v0.2.93）：3m 深的池子不再是"穿过水面站到池底"——玩家会浮在水面
## （脚底在水面下 SWIM_FLOAT_DEPTH，镜头高出水面 0.27m）；按住 Shift 下潜到镜头入水后，
## `UnderwaterEffect` 打开，松开 Shift 浮回水面后关闭。爬出池沿的动作见 test_swimming.gd。
func test_a_player_dropped_into_the_pool_floats_and_dives_underwater() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(2)
	var center := ChamberScript.WATER_CENTER
	_player.global_position = Vector3(center.x, 2.0, center.z)
	_player.velocity = Vector3.ZERO
	await wait_physics_frames(150)
	var water := chamber.get_node("Water") as Water
	var float_feet := water.surface_y() - PlayerScript.SWIM_FLOAT_DEPTH
	assert_true(_player.is_swimming(), "掉进池子后应进入游泳状态")
	assert_false(_player.is_on_floor(), "浮在水面时脚下没有地板")
	assert_almost_eq(_player.global_position.y, float_feet, 0.10,
		"玩家应浮在水面下 %.2fm，而不是站在池底（实测 %.3f）"
		% [PlayerScript.SWIM_FLOAT_DEPTH, _player.global_position.y])
	assert_gt(_player.global_position.y, ChamberScript.WATER_BASIN_TOP + 0.5,
		"玩家应浮起来，池底 -2.78m 不再是落脚点")
	var camera := _player.get_node("Camera3D") as Camera3D
	assert_not_null(camera, "玩家应有相机")
	if camera != null:
		assert_gt(camera.global_position.y, water.surface_y(),
			"浮在水面时镜头应高出水面（眼高 1.62m）")
	await wait_process_frames(2)
	var effect := chamber.get_node_or_null("Underwater") as UnderwaterEffect
	assert_not_null(effect, "关卡里应有 Underwater 节点")
	if effect != null:
		assert_false(effect.is_active(), "浮在水面、镜头在水上时水下效果应关闭")

	# 按住 Shift 下潜：镜头入水 -> 水下效果打开
	Input.action_press("climb_hold")
	await wait_physics_frames(30)
	Input.action_release("climb_hold")
	if camera != null:
		assert_lt(camera.global_position.y, water.surface_y(), "下潜后镜头应低于水面")
	await wait_process_frames(2)
	if effect != null:
		assert_true(effect.is_active(), "镜头在水下时水下效果应自动打开")
		assert_not_null(effect.overlay(), "水下效果应有全屏覆盖层")
		if effect.overlay() != null:
			assert_true(effect.overlay().visible, "水下时覆盖层应可见")

	# 松开 Shift：浮力送回水面，效果关闭
	await wait_physics_frames(180)
	assert_almost_eq(_player.global_position.y, float_feet, 0.12,
		"松开 Shift 后应浮回水面（实测 %.3f）" % _player.global_position.y)
	if camera != null:
		assert_gt(camera.global_position.y, water.surface_y(), "浮回水面后镜头应回到水上")
	await wait_process_frames(2)
	if effect != null:
		assert_false(effect.is_active(), "回到水面后水下效果应关闭")
	assert_false(chamber.is_player_dead(), "落进水池并游泳不是失败")

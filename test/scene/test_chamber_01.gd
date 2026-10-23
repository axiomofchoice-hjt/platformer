extends "res://test/scene_case.gd"

## 关卡（chamber_01）的生成结果契约：地形、光照、玻璃、可站立平台。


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
## 道具记录器（v0.2.59，v0.2.64 起从 F3 挪到 F4）：开 → 跑几帧 → 关，文件里要有 18 列的表头和数据行。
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


func test_chamber_has_interior_lights() -> void:
	var chamber := _spawn_chamber()
	await wait_physics_frames(2)
	var omnis := 0
	var shadows := 0
	for child in chamber.get_children():
		if child is OmniLight3D:
			omnis += 1
			if child.shadow_enabled:
				shadows += 1
	assert_gte(omnis, 2)
	assert_eq(shadows, omnis)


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
	# 投影 pass 数：这是"40% GPU 花在哪"的那笔账（4 盏点光 × 6 面 + 太阳 4 级 = 28）
	assert_true(text.contains("28 pass"), "读数里应有每帧投影 pass 数（实测应为 28）：%s" % text)
	# 记录状态行（F4）必须让开，否则两行字会叠在一起
	assert_gte(dev._record_label.position.y, 100.0, "记录状态行应让开读数面板")

	dev.toggle_debug()
	assert_false(label.visible, "再按 F3 应收起")
	assert_almost_eq(dev._record_label.position.y, 26.0, 0.001, "收起后记录状态行回到原位")


## 按键分工（v0.2.64）：F3 = 调试读数、F4 = 道具记录。这条挡的是"记录器还挂在 F3 上"
## 或者两个键接到同一个函数——那会让实机一边看读数一边意外开始写 CSV。
func test_f3_no_longer_records_and_f4_does() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	var dev := chamber.get_node("DevTools") as DevTools

	chamber._unhandled_input(_key_event(KEY_F3))
	assert_null(dev._record, "F3 不该再开始记录")
	assert_eq(dev._record_path, "", "F3 不该给出记录文件路径")
	assert_true(dev._debug_visible, "F3 应打开调试读数")

	chamber._unhandled_input(_key_event(KEY_F4))
	assert_not_null(dev._record, "F4 应开始记录")
	var path: String = dev._record_path
	await wait_physics_frames(4)
	chamber._unhandled_input(_key_event(KEY_F4))
	assert_null(dev._record, "再按 F4 应停止记录")
	assert_gt(dev._record_frame, 0, "记录期间应至少写进一帧（实测 %d）" % dev._record_frame)
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)  # 别把用例写出来的 CSV 留在工作区里


func _key_event(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	return event

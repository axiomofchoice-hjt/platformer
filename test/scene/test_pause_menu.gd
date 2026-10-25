extends "res://test/scene_case.gd"

## 暂停菜单（v0.2.75）：游戏里按 **Esc** → 世界暂停、画面压暗、冒出「返回游戏 / 退出游戏」两个按钮、
## **鼠标光标放出来**；再按一次 Esc（或点「返回游戏」）回到游戏，鼠标重新被捕获。
##
## 这里钉住的是**行为**，不是排版：
## ① Esc 一次开、再一次关；开着的时候树是真的暂停了（玩家不动、刚体也不掉）；
## ② 暂停后玩家收不到输入（视角不再转），返回游戏后又能转——这是"光标真的交出来了"的可见后果；
## ③ 两个按钮的文字/数量、压暗层的颜色与铺满、按钮在压暗层之上；
## ④ 「返回游戏」= 关闭菜单（真的点一下鼠标，不是直接调函数）；
## ⑤ 「退出游戏」只**发** `quit_requested`，由关卡接到 `SceneTree.quit`（用例不去按它，
##    否则会把测试进程退掉）；F12 只在菜单开着时由菜单代收并转发；
## ⑥ 暂停时准星收起（准星本来在压暗层下面，再配一个可见光标很怪）；
## ⑦ 界面按视口高度相对 720p 等比缩放；⑧ 全局默认字体是带中文字形的 SystemFont
##    （真渲染第一次拍下来时按钮是四排豆腐块，见 CHANGELOG v0.2.75）。
##
## 鼠标模式本身：无头环境没有窗口，`Input.mouse_mode` 设成 CAPTURED 会被引擎忽略（读回来还是
## VISIBLE），所以"关闭时恢复捕获"用子类覆写 `_apply_mouse_mode()` 来验；真正的 `Input.mouse_mode`
## 读数在带窗口的探针里量（见 CHANGELOG v0.2.75 的"真渲染/窗口核对"）。

## 记录菜单要求过的鼠标模式（true = 放出光标，false = 重新捕获）
class MouseSpy extends PauseMenu:
	var requested: Array[bool] = []

	func _apply_mouse_mode(visible: bool) -> void:
		requested.append(visible)


## 失败层的 layer（chamber_01 的 FailOverlay）。暂停菜单必须画在它上面：死亡画面上照样能按 Esc
const FAIL_OVERLAY_LAYER := 20
## 项目设计分辨率（project.godot 的 window/size/viewport_*）。
## **无头环境的窗口默认只有 64×64**（项目设置里的尺寸不生效），260×56 的按钮会有一半落在视口外、
## 鼠标点不到——在"点按钮"的用例里必须显式把窗口调成设计尺寸，否则测的是布局 bug 而不是点击。
const DESIGN_SIZE := Vector2i(1280, 720)

var _window_size_before := Vector2i.ZERO


func before_each() -> void:
	_window_size_before = get_window().size
	get_window().size = DESIGN_SIZE


func after_each() -> void:
	# 兜底：用例万一在"暂停"状态里失败，后面的用例会全部收不到输入
	get_tree().paused = false
	Input.action_release("move_forward")
	Input.action_release("jump")
	get_window().size = _window_size_before


## 按一次 Esc（真实的 `InputEventKey`：菜单走 `_unhandled_input` + 内置动作 `ui_cancel`）
func _send_escape(pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.physical_keycode = KEY_ESCAPE
	event.pressed = pressed
	Input.parse_input_event(event)


## 按一下 Esc（按下 + 松开）。松开也要发：`is_action_pressed` 只认按下那一沿
func _tap_escape() -> void:
	_send_escape(true)
	_send_escape(false)


## 按一下 F12（真实的 `InputEventKey`）
func _send_f12() -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_F12
	event.physical_keycode = KEY_F12
	event.pressed = true
	Input.parse_input_event(event)
	var release := InputEventKey.new()
	release.keycode = KEY_F12
	release.physical_keycode = KEY_F12
	release.pressed = false
	Input.parse_input_event(release)


## 用**真实鼠标事件**点按钮中心（验证按钮真的能点到：压暗层不挡、布局在它上面）
func _click(button: Button) -> void:
	var at := button.get_global_rect().get_center()
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)


## 关卡 + 它 _ready 里建好的暂停菜单
func _spawn_chamber_with_menu() -> Array:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(3)
	return [chamber, chamber.get_node("PauseMenu") as PauseMenu]


func test_the_game_starts_unpaused_with_no_menu_on_screen() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	assert_false(get_tree().paused, "开局不该是暂停的")
	assert_false(menu.is_open())
	assert_false(menu.dim_rect().visible, "压暗层开局应是隐藏的")
	assert_eq(menu.process_mode, Node.PROCESS_MODE_ALWAYS,
		"菜单必须 ALWAYS：树暂停后只有它还收得到输入（否则再按 Esc 没人接）")


func test_escape_pauses_the_game_and_shows_two_buttons() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	_tap_escape()
	await wait_physics_frames(2)

	assert_true(menu.is_open(), "Esc 应打开暂停菜单")
	assert_true(get_tree().paused, "Esc 应把世界暂停")
	assert_true(menu.dim_rect().visible, "应出现压暗层")
	assert_true(menu.resume_button().is_visible_in_tree(), "「返回游戏」应看得见")
	assert_true(menu.quit_button().is_visible_in_tree(), "「退出游戏」应看得见")
	assert_eq(menu.resume_button().text, "返回游戏")
	assert_eq(menu.quit_button().text, "退出游戏")
	assert_eq(menu.dim_rect().find_children("*", "Button", true, false).size(), 2,
		"菜单里应正好两个按钮（不多不少）")


func test_escape_again_returns_to_the_game() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	_tap_escape()
	await wait_physics_frames(2)
	assert_true(get_tree().paused)

	_tap_escape()
	await wait_physics_frames(2)
	assert_false(menu.is_open(), "再按一次 Esc 应返回游戏")
	assert_false(get_tree().paused, "返回游戏后世界应重新跑起来")
	assert_false(menu.dim_rect().visible, "返回游戏后压暗层应收起")


## 只发"松开"不能开菜单/关菜单：`is_action_pressed` 只认按下那一沿
func test_only_the_press_edge_toggles_the_menu() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	_send_escape(false)
	await wait_physics_frames(2)
	assert_false(menu.is_open(), "松开的输入事件不该打开菜单")

	_tap_escape()
	await wait_physics_frames(2)
	_send_escape(false)
	await wait_physics_frames(2)
	assert_true(menu.is_open(), "开着的时候只发松开的输入事件不该关掉它")


func test_the_world_stops_while_the_menu_is_open() -> void:
	var pair := await _spawn_chamber_with_menu()
	var chamber: Node3D = pair[0]
	await wait_physics_frames(20)
	_tap_escape()
	await wait_physics_frames(2)

	var player_position := _player.global_position
	var ball: RigidBody3D = chamber.get_node("Ball")
	var ball_position := ball.global_position
	# 玩家按着方向键 + 球此时还在往下掉：暂停后两个都不该动
	Input.action_press("move_forward")
	await wait_physics_frames(30)
	Input.action_release("move_forward")

	assert_almost_eq(_player.global_position.distance_to(player_position), 0.0, 0.0001,
		"暂停时玩家不该被方向键推动")
	assert_almost_eq(ball.global_position.distance_to(ball_position), 0.0, 0.0001,
		"暂停时刚体也不该继续模拟（球这时还在下落的半空中）")


## "鼠标交出来了"的可观察后果：暂停时鼠标不再转视角，返回游戏后又转
func test_the_view_freezes_while_paused_and_rotates_again_after_resuming() -> void:
	await _spawn_chamber_with_menu()
	await wait_physics_frames(10)
	_tap_escape()
	await wait_physics_frames(2)

	var yaw := _player.rotation.y
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(300.0, 0.0)
	Input.parse_input_event(motion)
	await wait_physics_frames(2)
	assert_almost_eq(_player.rotation.y, yaw, 0.0001, "暂停时鼠标不该再转视角")

	_tap_escape()
	await wait_physics_frames(2)
	Input.parse_input_event(motion)
	await wait_physics_frames(2)
	assert_ne(_player.rotation.y, yaw, "返回游戏后鼠标应重新能转视角")


func test_the_dim_layer_covers_the_whole_view_and_is_translucent_black() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	_tap_escape()
	# 布局是延迟计算的，等两帧才拿得到真实 size
	await wait_process_frames(2)

	var dim := menu.dim_rect()
	var view := dim.get_viewport_rect().size
	assert_almost_eq(dim.size.x, view.x, 0.5, "压暗层应铺满视口宽度")
	assert_almost_eq(dim.size.y, view.y, 0.5, "压暗层应铺满视口高度")
	assert_almost_eq(dim.color.r, 0.0, 0.001)
	assert_almost_eq(dim.color.g, 0.0, 0.001)
	assert_almost_eq(dim.color.b, 0.0, 0.001)
	assert_between(dim.color.a, 0.4, 0.85, "压暗程度应在「看得见轮廓」与「明显变暗」之间")
	assert_eq(dim.mouse_filter, Control.MOUSE_FILTER_STOP, "点压暗层空白处不该漏给世界")
	assert_eq(dim.get_node("Center").mouse_filter, Control.MOUSE_FILTER_IGNORE,
		"居中容器自己不吃鼠标，按钮才点得到")


## 界面按视口高度相对 720p 等比缩放（与准星同一条规则）：最大化窗口下按钮不该只占屏宽几个百分点。
func test_the_menu_scales_with_the_view_height() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	assert_almost_eq(menu.ui_scale(), 1.0, 0.001, "720p 下应是 1:1")
	_tap_escape()
	await wait_process_frames(2)
	assert_eq(menu.resume_button().get_theme_font_size("font_size"), 28)
	assert_eq(menu.resume_button().custom_minimum_size, Vector2(260.0, 56.0))

	get_window().size = Vector2i(2560, 1440)
	await wait_process_frames(2)
	assert_almost_eq(menu.ui_scale(), 2.0, 0.001, "1440p 下应放大一倍（上限也是 2.0）")
	assert_eq(menu.resume_button().get_theme_font_size("font_size"), 56)
	assert_eq(menu.resume_button().custom_minimum_size, Vector2(520.0, 112.0))

	get_window().size = Vector2i(1280, 300)
	await wait_process_frames(2)
	assert_almost_eq(menu.ui_scale(), 0.75, 0.001, "矮窗口下应缩到下限 0.75")
	assert_eq(menu.resume_button().get_theme_font_size("font_size"), 21)


func test_the_buttons_are_drawn_above_the_dim_layer() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	_tap_escape()
	await wait_process_frames(2)

	var dim := menu.dim_rect()
	# 同一棵树里的绘制顺序 = 兄弟/父子顺序：按钮必须排在压暗层**后面**（画在上面）
	assert_eq(menu.resume_button().get_parent(), menu.quit_button().get_parent(),
		"两个按钮应在同一个按钮组里")
	var node: Node = menu.resume_button().get_parent()
	while node != null and node != dim:
		node = node.get_parent()
	assert_eq(node, dim, "按钮组应挂在压暗层里（隐藏压暗层就一起隐藏，且画在它上面）")
	assert_true(menu.resume_button().get_index() < menu.quit_button().get_index(),
		"「返回游戏」在上、「退出游戏」在下")


func test_the_resume_button_returns_to_the_game() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	_tap_escape()
	await wait_process_frames(2)
	assert_true(get_tree().paused)

	_click(menu.resume_button())
	await wait_physics_frames(2)
	assert_false(menu.is_open(), "点「返回游戏」应关掉菜单")
	assert_false(get_tree().paused, "点「返回游戏」应恢复世界")


## 键盘也能用：打开时「返回游戏」自动拿到焦点，回车（`ui_accept`）就是"返回游戏"
func test_enter_resumes_because_the_resume_button_has_focus() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	_tap_escape()
	await wait_process_frames(2)
	assert_true(menu.resume_button().has_focus(), "打开时焦点应落在「返回游戏」")

	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.physical_keycode = KEY_ENTER
		event.pressed = pressed
		Input.parse_input_event(event)
	await wait_physics_frames(2)
	assert_false(menu.is_open(), "回车应等于点「返回游戏」")
	assert_false(get_tree().paused)


func test_the_quit_button_only_raises_a_request() -> void:
	# 独立的一份菜单（不挂在关卡上）：没有接收方，所以点它不会把测试进程退掉
	var menu := MouseSpy.new()
	add_child_autofree(menu)
	var requests := [0]
	menu.quit_requested.connect(func() -> void: requests[0] += 1)
	menu.open()
	await wait_process_frames(2)
	assert_true(menu.is_open())

	_click(menu.quit_button())
	await wait_physics_frames(2)
	assert_eq(requests[0], 1, "点「退出游戏」应正好发一次退出请求")
	assert_true(menu.is_open(), "退出请求发出后菜单不该自己消失（退不退由接收方决定）")
	menu.close()


func test_the_menu_asks_for_a_visible_mouse_and_captures_it_again() -> void:
	var menu := MouseSpy.new()
	add_child_autofree(menu)
	menu.open()
	menu.close()
	assert_eq(menu.requested, [true, false] as Array[bool],
		"打开时应要求放出光标（否则按钮点不到）、关闭时应要求重新捕获")


func test_the_level_wires_the_quit_request_to_the_tree() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	var connections := menu.quit_requested.get_connections()
	assert_eq(connections.size(), 1, "「退出游戏」应正好接到一处（关卡的 SceneTree.quit）")
	var callable: Callable = connections[0]["callable"]
	assert_eq(callable.get_object(), get_tree(), "退出的接收方应是 SceneTree")
	assert_eq(callable.get_method(), "quit", "退出的接收方法应是 quit()")


## 暂停时 F12 还能截图（树暂停后关卡的 `_unhandled_input` 不再被调用，由菜单代收）
func test_f12_is_relayed_while_the_menu_is_open() -> void:
	var menu := PauseMenu.new()
	add_child_autofree(menu)
	var shots := [0]
	menu.screenshot_requested.connect(func() -> void: shots[0] += 1)
	# 关着时不代收（这个键归关卡）
	_send_f12()
	await wait_physics_frames(2)
	assert_eq(shots[0], 0, "菜单关着时不该由菜单转发 F12（关卡自己截，否则一张变两张）")

	menu.open()
	await wait_physics_frames(2)
	_send_f12()
	await wait_physics_frames(2)
	assert_eq(shots[0], 1, "菜单开着时 F12 应转发一次截图请求")
	menu.close()


func test_the_level_wires_f12_to_the_screenshot_tool() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	var connections := menu.screenshot_requested.get_connections()
	assert_eq(connections.size(), 1, "F12 转发应正好接到一处（DevTools.save_screenshot）")
	var callable: Callable = connections[0]["callable"]
	assert_eq(callable.get_method(), "save_screenshot", "接收方法应是 DevTools.save_screenshot")


## 界面中文必须真的能显示：真渲染第一次拍下来时按钮是四排豆腐块（Godot 内置字体没有中文字形）。
## 这条钉住"全局默认字体是那个带中文的 SystemFont"，删掉 project.godot 里的设置就会红。
func test_the_ui_font_covers_chinese() -> void:
	var path := str(ProjectSettings.get_setting("gui/theme/custom_font", ""))
	assert_eq(path, "res://scenes/ui/ui_font.tres", "界面默认字体必须指向 scenes/ui/ui_font.tres")
	var font := load(path) as Font
	assert_not_null(font, "字体资源应能载入")
	if font == null:
		return
	assert_true(font is SystemFont, "用系统字体（Windows = 微软雅黑），不把 8MB 字体打进包")
	var system_font := font as SystemFont
	assert_true(system_font.font_names.has("Microsoft YaHei"),
		"候选名里必须有 Windows 一定有的微软雅黑（%s）" % [system_font.font_names])
	assert_true(system_font.allow_system_fallback, "缺字要逐字回退到系统字体，而不是显示豆腐块")

	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	assert_true(menu.resume_button().get_theme_font("font") is SystemFont,
		"按钮实际用的就该是这个 SystemFont")


func test_the_crosshair_is_hidden_while_paused() -> void:
	await _spawn_chamber_with_menu()
	var hud := _player.get_node("HUD") as CanvasLayer
	assert_true(hud.visible)

	_tap_escape()
	await wait_physics_frames(2)
	assert_false(hud.visible, "暂停界面里不该留着准星（鼠标已经出来了）")

	_tap_escape()
	await wait_physics_frames(2)
	assert_true(hud.visible, "返回游戏后准星应原样放回")


func test_the_menu_is_above_the_failure_overlay() -> void:
	var pair := await _spawn_chamber_with_menu()
	var menu: PauseMenu = pair[1]
	assert_eq(menu.layer, PauseMenu.LAYER)
	assert_gt(menu.layer, FAIL_OVERLAY_LAYER,
		"暂停菜单要画在失败层之上：死亡画面上也能按 Esc 叫出菜单")


func test_escape_works_on_the_failure_screen() -> void:
	var chamber := _spawn_chamber_with_player()
	await wait_physics_frames(20)
	var crate: RigidBody3D = chamber.get_node("Crate")
	crate.global_position = _player.global_position + Vector3(0.0, 3.5, 0.0)
	crate.linear_velocity = Vector3.ZERO
	crate.angular_velocity = Vector3.ZERO
	await wait_physics_frames(150)
	assert_true(chamber.is_player_dead(), "先确认已经判死（否则测的是活人）")

	var menu := chamber.get_node("PauseMenu") as PauseMenu
	_tap_escape()
	await wait_physics_frames(2)
	assert_true(menu.is_open(), "失败画面上按 Esc 也应能暂停")
	assert_true(get_tree().paused)

	_tap_escape()
	await wait_physics_frames(2)
	assert_false(menu.is_open(), "再按一次应回到（已经失败的）游戏画面")
	assert_false(get_tree().paused)

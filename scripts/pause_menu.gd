class_name PauseMenu
extends CanvasLayer

## 暂停菜单（v0.2.75）：游戏里按 **Esc** 把世界暂停、画面压暗、给出「返回游戏 / 退出游戏」两个按钮，
## 同时**把鼠标放出来**——不放光标就一个按钮都点不到，菜单等于没有。
##
## 为什么是 `CanvasLayer` 而不是 `Control`：它要盖在玩家的 `HUD`（准星，CanvasLayer 1）和关卡的
## 失败层（layer 20）之上，`layer` 号是这件事最直接的表达（本层 `LAYER = 30`）。
##
## 为什么 `process_mode = ALWAYS`：`get_tree().paused = true` 之后，继承模式的节点（玩家、关卡、
## 开发工具）全部停摆，**只有 ALWAYS 的节点还收得到输入**。这个菜单必须自己活着，否则"再按一次
## Esc 返回"就没人接了——暂停就成了死局。按钮和压暗层都在本节点下，跟着一起活着。
##
## 暂停/鼠标/界面状态全部在**这里**管，关卡只接四个信号：`opened` / `closed`（藏准星）、
## `quit_requested`（接到 `SceneTree.quit`）、`screenshot_requested`（接到 `DevTools.save_screenshot`）。
## 菜单**不自己调** `quit()`：谁挂上它谁决定"退出"的含义，用例也就能验证"点了按钮会发信号"
## 而不必真的把测试进程退掉。

## 打开（世界已经暂停、压暗层与按钮已显示、鼠标已放出）
signal opened
## 关闭（世界已恢复、界面已隐藏、鼠标已重新捕获）
signal closed
## 点了「退出游戏」。默认没有接收方时什么都不发生（本作由 chamber_01 接到 `SceneTree.quit`）。
signal quit_requested
## 菜单开着时按了 F12（截图）。树暂停后关卡的 `_unhandled_input` 不再被调用，而"菜单长这样，
## 截一张"恰好是唯一截不到的画面，所以由唯一还活着的节点代收，关卡把它接到 `DevTools.save_screenshot()`。
signal screenshot_requested

## 画在哪一层：玩家准星是 1、关卡失败层是 20，暂停菜单要在两者之上
const LAYER := 30
## 压暗程度：0.62 时白盒地板（#F2F2F2）还看得出轮廓，但一眼就知道"游戏停了"
const DIM_COLOR := Color(0.0, 0.0, 0.0, 0.62)
const BUTTON_FONT_SIZE := 28
## 按钮尺寸按 720p 设计（项目设计分辨率 1280×720）；再小就不好点，再大就挤满画面
const BUTTON_MIN_SIZE := Vector2(260.0, 56.0)
const BUTTON_SEPARATION := 24
## 与准星（crosshair.gd）同一条缩放规则：按视口高度相对 720p 等比放大，上下限也一样。
## 窗口是最大化的，1440p/4K 屏上不缩就等于按钮只占屏宽的几个百分点。
const REFERENCE_HEIGHT := 720.0
const MIN_SCALE := 0.75
const MAX_SCALE := 2.0

var _open := false
var _dim: ColorRect
var _buttons: VBoxContainer
var _resume: Button
var _quit: Button


func _ready() -> void:
	# 树暂停后只有 ALWAYS 的节点还会收到输入（见文件头）
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = LAYER
	_build()
	# 初始状态：压暗层隐藏、世界照跑、鼠标保持玩家那边的捕获状态（不在这里碰鼠标）
	_apply_open_state(false)


## 打开暂停菜单：暂停世界 → 显示压暗层与按钮 → 放出鼠标 → 焦点落到「返回游戏」（键盘也能直接回车）。
## 已经打开时什么都不做（连着按两次 Esc 只会走 `toggle()` 一个来回，不会重复发信号）。
func open() -> void:
	if _open:
		return
	_open = true
	_apply_open_state(true)
	# 视口可能在菜单关着的时候被改过（最大化的窗口被拖动/换分辨率），打开时按当前尺寸重算一遍
	_apply_ui_scale()
	get_tree().paused = true
	_apply_mouse_mode(true)
	_resume.grab_focus()
	opened.emit()


## 关闭：恢复世界 → 隐藏界面 → 重新捕获鼠标（第一人称视角要继续转）。
func close() -> void:
	if not _open:
		return
	_open = false
	_resume.release_focus()
	_apply_open_state(false)
	get_tree().paused = false
	_apply_mouse_mode(false)
	closed.emit()


func toggle() -> void:
	if _open:
		close()
	else:
		open()


func is_open() -> bool:
	return _open


func resume_button() -> Button:
	return _resume


func quit_button() -> Button:
	return _quit


func dim_rect() -> ColorRect:
	return _dim


## Esc（Godot 内置动作 `ui_cancel` 的默认绑定，不自己加输入动作）开关菜单。
## 关着时按 = 打开；开着时按 = 返回游戏。事件吃掉，免得同一次按键再被别的节点当成别的动作。
##
## F12 只在菜单**开着**的时候代收（关着时由关卡自己截，不能一次截两张）。
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		toggle()
		return
	if not _open:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_F12:
		screenshot_requested.emit()


func _build() -> void:
	_dim = ColorRect.new()
	_dim.name = "Dim"
	_dim.color = DIM_COLOR
	# 吃掉压暗层上的点击：暂停时按钮以外的地方点下去什么都不该发生
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_dim)

	# 居中容器自己不吃鼠标（空白处要落到 Dim 上，按钮才不会被它挡住）
	var center := CenterContainer.new()
	center.name = "Center"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.add_child(center)

	_buttons = VBoxContainer.new()
	_buttons.name = "Buttons"
	center.add_child(_buttons)

	_resume = _make_button("ResumeButton", "返回游戏")
	_resume.pressed.connect(_on_resume_pressed)
	_buttons.add_child(_resume)

	_quit = _make_button("QuitButton", "退出游戏")
	_quit.pressed.connect(_on_quit_pressed)
	_buttons.add_child(_quit)

	# 视口尺寸变了（最大化/换分辨率）就重算按钮大小，开着的菜单也跟着变
	get_viewport().size_changed.connect(_apply_ui_scale)
	_apply_ui_scale()


func _make_button(node_name: String, label: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = label
	# 键盘可用：打开时「返回游戏」拿到焦点，Tab/方向键能在两个按钮之间走
	button.focus_mode = Control.FOCUS_ALL
	return button


## 相对 720p 的界面缩放系数（与 crosshair.gd 的 `ui_scale()` 同一条规则）
func ui_scale() -> float:
	return clampf(get_viewport().get_visible_rect().size.y / REFERENCE_HEIGHT, MIN_SCALE, MAX_SCALE)


## 把字号、按钮尺寸、间距一起乘上 `ui_scale()`：三样必须同比例，否则字会顶出按钮、
## 或者按钮大得离谱。字号取整（渲染字号是整数），尺寸/间距保持浮点。
func _apply_ui_scale() -> void:
	var s := ui_scale()
	for button in [_resume, _quit]:
		button.add_theme_font_size_override("font_size", int(round(BUTTON_FONT_SIZE * s)))
		button.custom_minimum_size = BUTTON_MIN_SIZE * s
	_buttons.add_theme_constant_override("separation", int(round(BUTTON_SEPARATION * s)))


## 界面显隐只动 `Dim`（Control）而不是 `CanvasLayer.visible`：Control 的隐藏会连带把整棵子树的
## 绘制与鼠标拾取一起关掉，语义最直接；本层本来也只有这一个子树。
func _apply_open_state(shown: bool) -> void:
	_dim.visible = shown


## 打开时放出光标（`MOUSE_MODE_VISIBLE`）、关闭时重新捕获（`MOUSE_MODE_CAPTURED`）。
##
## 单独一个函数是为了**可测**：无头环境（GUT/CI）没有窗口，`Input.mouse_mode` 设成 CAPTURED
## 会被引擎忽略、读回来还是 VISIBLE，所以"关闭时恢复了捕获"只能靠子类覆写这里来验证；
## 真正的 `Input.mouse_mode` 读数用带窗口的探针量（见 CHANGELOG v0.2.75）。
func _apply_mouse_mode(visible: bool) -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if visible else Input.MOUSE_MODE_CAPTURED


func _on_resume_pressed() -> void:
	close()


func _on_quit_pressed() -> void:
	quit_requested.emit()

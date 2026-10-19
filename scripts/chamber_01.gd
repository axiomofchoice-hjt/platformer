extends Node3D

## 白盒试炼场。场景文件里只放玩家、球、方块、环境光和太阳，其余几何体全部在这里用代码生成。
##
## F12 = 把当前画面存成 platformer_shot_N.png（无头环境看不到画面，实机留证只能靠它）。
## F4 = 把场上每个刚体道具**每物理帧**的位姿/速度写进 exe 同目录的 CSV（v0.2.59；
## v0.2.64 起从 F3 挪到 F4，F3 让给调试读数）。F3 = 左上角调试读数面板（v0.2.64）。
## 起因：用户报"绿块上的方块能被推动/转动"，但脚本化场景（21 组）都量不出推力——只能用实机数据。
## v0.2.21 删掉了排查"深色残影"期间临时加的 F1~F4（灯光投影开关 / 球隐藏 / 5 秒诊断记录 /
## 自发光档位轮换）：结论早已定案（见 CHANGELOG v0.2.16），而"球在画面里到底在哪"现在由
## test_ball_grab.gd 的精确轮廓用例在无头环境里自动算，不再需要实机记录。需要时从 git 历史取回。

const WHITE := Color(0.949, 0.949, 0.949)
const ORANGE := Color(1.0, 0.596, 0.0)
const BLUE := Color(0.13, 0.588, 0.953)
const GLASS := Color(0.6, 0.9, 1.0, 0.15)
const GREEN := Color(0.298, 0.686, 0.314)

const WALL_THICKNESS := 0.5
const ROOM_HALF := 10.0
const ROOM_HEIGHT := 8.0

## 白盒表面（地板/墙/平台/柱子/玻璃）的恢复系数，也就是球撞这些面时的弹性。
##
## Godot 的恢复系数是"碰撞双方**相加**再夹到 1"（实测：刚体 0.4 ⊕ 方块 0.3 → 0.70；
## 取最大值的规则会得到 0.40）。所以弹性统一放在**表面**上、刚体自身留 0：
##   球撞白盒 = 0.0 + 0.5 = 0.5，球撞弹跳方块 = 0.0 + 0.95 = 0.95。
## v0.2.29 之前球自己写着 bounce = 0.5，与弹跳方块的 0.95 相加 = 1.45 → 夹成 1.0 完全弹性，
## 球落到绿色方块上永远弹个不停（GDD 写的"逐次衰减并最终静止"不成立）。
const TERRAIN_BOUNCE := 0.5

## 4 盏天花板角落点光（主力照明；另有场景里的一盏太阳与 0.3 的白色环境光）
const LIGHT_CORNERS: Array[Vector3] = [
	Vector3(-6.5, 6.8, -6.5),
	Vector3(6.5, 6.8, -6.5),
	Vector3(-6.5, 6.8, 6.5),
	Vector3(6.5, 6.8, 6.5),
]

## 拴在方块上的球（v0.2.35）：球是"不能拿"的那种（ball.gd 的 grabbable = false），
## 用一根**只能拉不能推的绳子**（v0.2.37）拴在横臂末端。见 scripts/tether_ball.gd 的实测刻度。
const TETHER_BALL_SCENE := preload("res://scenes/tether_ball.tscn")

var _materials: Dictionary[String, StandardMaterial3D] = {}
var _block_index := 0
var _shot_index := 0


## 白盒表面的物理材质（摩擦沿用默认值 1.0，与弹跳方块一致）。做成静态工厂是为了让
## test/scene_case.gd 的测试地板用同一份定义，免得 0.5 这个数在两个地方各写一遍、各自漂。
static func terrain_physics_material() -> PhysicsMaterial:
	var material := PhysicsMaterial.new()
	material.bounce = TERRAIN_BOUNCE
	material.friction = 1.0
	return material


func _ready() -> void:
	_sync_physics_to_display()
	_build_room()
	_build_platforms()
	_build_ramps()
	_build_pillars()
	_build_glass()
	_build_bounce_pads()
	_build_tether_ball()
	_build_lights()
	_build_version_label()
	_watch_player()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.keycode == KEY_F12:
		_save_screenshot()
	elif key.keycode == KEY_F3:
		_toggle_debug()
	elif key.keycode == KEY_F4:
		_toggle_record()
	elif key.keycode == KEY_R and _player_dead:
		get_tree().reload_current_scene()


## 记录时长上限（秒）：到点自动停，免得忘了关把文件写大。
const RECORD_SECONDS := 30.0
## 记录中的刚体道具（开始记录时抓一次；中途新生成的道具不会进来，够用）
var _record_bodies: Array[RigidBody3D] = []
var _record: FileAccess
var _record_frame := 0
var _record_path := ""
var _record_label: Label
## 记录状态行的剩余显示帧数（停止后把"已保存 xxx.csv"留 4 秒）
var _record_status_left := 0


## F4：开始/停止记录（v0.2.64 之前是 F3）。写的是**物理帧**（与渲染帧无关），每行一个道具：
## frame, name, px,py,pz, qx,qy,qz,qw, vx,vy,vz, wx,wy,wz, player_x,player_y,player_z
## 位置/四元数/线速度/角速度都是世界空间的，直接看角速度那一列就知道"什么时候开始转、绕哪个轴"。
func _toggle_record() -> void:
	if _record != null:
		_record.close()
		_record = null
		print("F4 记录结束：%s（%d 帧）" % [_record_path, _record_frame])
		if _record_label != null:
			_record_label.text = "已保存 %s（%d 帧，F4 再录）" % [
				_record_path.get_file(), _record_frame]
			_record_status_left = 240
		return
	_record_path = OS.get_executable_path().get_base_dir().path_join(
		"platformer_props_%d.csv" % Time.get_unix_time_from_system())
	_record = FileAccess.open(_record_path, FileAccess.WRITE)
	if _record == null:
		_record_path = OS.get_user_data_dir().path_join("platformer_props.csv")
		_record = FileAccess.open(_record_path, FileAccess.WRITE)
		if _record == null:
			print("F4 记录失败：写不了文件（%s）" % _record_path)
			return
	_record.store_csv_line(PackedStringArray(["frame", "name", "px", "py", "pz",
		"qx", "qy", "qz", "qw", "vx", "vy", "vz", "wx", "wy", "wz",
		"player_x", "player_y", "player_z"]))
	_record_bodies.clear()
	for child in find_children("*", "RigidBody3D", true, false):
		_record_bodies.append(child as RigidBody3D)
	_record_frame = 0
	print("F4 记录开始：%s（%d 个刚体道具，最多 %.0f 秒）" % [
		_record_path, _record_bodies.size(), RECORD_SECONDS])
	if _record_label != null:
		_record_label.text = "● 记录中（F4 停止）"


func _physics_process(_delta: float) -> void:
	if _record_status_left > 0:
		_record_status_left -= 1
		if _record_status_left == 0 and _record == null and _record_label != null:
			_record_label.text = ""
	if _record == null:
		return
	_record_frame += 1
	var player_pos := Vector3.ZERO
	var player := get_node_or_null("Player") as Node3D
	if player != null:
		player_pos = player.global_position
	for body in _record_bodies:
		if not is_instance_valid(body):
			continue
		var xform := body.global_transform
		var q := xform.basis.get_rotation_quaternion()
		var v := body.linear_velocity
		var w := body.angular_velocity
		_record.store_csv_line(PackedStringArray([
			str(_record_frame), str(body.name),
			"%.6f" % xform.origin.x, "%.6f" % xform.origin.y, "%.6f" % xform.origin.z,
			"%.6f" % q.x, "%.6f" % q.y, "%.6f" % q.z, "%.6f" % q.w,
			"%.6f" % v.x, "%.6f" % v.y, "%.6f" % v.z,
			"%.6f" % w.x, "%.6f" % w.y, "%.6f" % w.z,
			"%.6f" % player_pos.x, "%.6f" % player_pos.y, "%.6f" % player_pos.z]))
	if _record_frame >= int(RECORD_SECONDS * Engine.physics_ticks_per_second):
		print("F4 记录达到 %.0f 秒上限，自动停止" % RECORD_SECONDS)
		_toggle_record()


## 让物理和渲染同步：物理频率直接取显示器刷新率（拿不到就保持项目里的 60Hz）。
## 这样正常情况下每个渲染帧正好推进一个物理帧，相机手动插值的 alpha 接近 1：既不会多出
## 一帧延迟，也不存在"60Hz 物理 vs 144Hz 渲染"的错位。
## 无头环境（测试/CI）拿不到刷新率，保持 60Hz，物理相关用例的期望值才稳定可复现。
func _sync_physics_to_display() -> void:
	var refresh := DisplayServer.screen_get_refresh_rate()
	if refresh < 30.0:
		return
	var ticks := clampi(int(round(refresh)), 30, 240)
	if ticks == Engine.physics_ticks_per_second:
		return
	Engine.physics_ticks_per_second = ticks
	print("物理频率 = %d Hz（显示器 %.2f Hz）" % [ticks, refresh])


# --- 几何体生成 ---------------------------------------------------------------

## 生成一个白盒方块：静态碰撞体 + 同尺寸的视觉网格。bounce = true 时换成弹跳方块。
func _spawn_block(pos: Vector3, size: Vector3, color: Color,
		bounce := false, rot := Vector3.ZERO) -> StaticBody3D:
	var body: StaticBody3D = BounceBlock.new() if bounce else StaticBody3D.new()
	_block_index += 1
	body.name = "%s_%d" % ["BouncePad" if bounce else "Box", _block_index]
	body.position = pos
	body.rotation = rot
	# 弹性由表面提供（刚体自身恢复系数是 0，见 TERRAIN_BOUNCE）。弹跳方块不在这里设：
	# BounceBlock._ready() 会按自己的 bounce_factor 覆盖 physics_material_override。
	if not bounce:
		body.physics_material_override = terrain_physics_material()

	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	box.material = _material(color)
	mesh.mesh = box
	# 半透明方块（玻璃）不投实心阴影：否则它会把挡住的画面压暗，看起来像不透明
	if color.a < 1.0:
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape

	body.add_child(mesh)
	body.add_child(collision)
	add_child(body)
	return body


## 同色方块共用一份材质（玻璃额外要透明度 + 低粗糙度）
func _material(color: Color) -> StandardMaterial3D:
	var key := color.to_html()
	if not _materials.has(key):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		if color.a < 1.0:
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			mat.roughness = 0.1
		_materials[key] = mat
	return _materials[key]


func _build_room() -> void:
	var t := WALL_THICKNESS
	var h := ROOM_HEIGHT
	var r := ROOM_HALF
	_spawn_block(Vector3(0, -t / 2.0, 0), Vector3(r * 2.0, t, r * 2.0), WHITE)  # 地板
	_spawn_block(Vector3(0, h / 2.0, -r), Vector3(r * 2.0, h, t), WHITE)  # 北墙
	_spawn_block(Vector3(0, h / 2.0, r), Vector3(r * 2.0, h, t), WHITE)  # 南墙
	_spawn_block(Vector3(-r, h / 2.0, 0), Vector3(t, h, r * 2.0), WHITE)  # 西墙
	_spawn_block(Vector3(r, h / 2.0, 0), Vector3(t, h, r * 2.0), WHITE)  # 东墙
	_spawn_block(Vector3(0, h, 0), Vector3(r * 2.0, t, r * 2.0), WHITE)  # 天花板


func _build_platforms() -> void:
	_spawn_block(Vector3(-6.0, 0.25, 1.5), Vector3(3, 0.5, 3), ORANGE)
	_spawn_block(Vector3(-6.0, 0.75, -1.5), Vector3(3, 0.5, 3), ORANGE)
	_spawn_block(Vector3(4.0, 0.5, 0), Vector3(4, 1, 4), ORANGE)
	_spawn_block(Vector3(0.0, 0.4, 3.0), Vector3(2.5, 0.8, 2.5), ORANGE)


func _build_ramps() -> void:
	_spawn_block(Vector3(-6.0, 0.08, 5.5), Vector3(3, 0.3, 3), ORANGE, false, Vector3(-0.15, 0, 0))
	_spawn_block(Vector3(6.0, 0.35, -4.0), Vector3(3.2, 0.3, 3), ORANGE, false, Vector3(0.0, 0, 0.2))


func _build_pillars() -> void:
	_spawn_block(Vector3(-3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), BLUE)
	_spawn_block(Vector3(3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), BLUE)
	_spawn_block(Vector3(-3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), BLUE)
	_spawn_block(Vector3(3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), BLUE)
	_spawn_block(Vector3(-3.0, 1.25, 8.2), Vector3(5, 2.5, 0.4), BLUE)
	_spawn_block(Vector3(8.2, 1.25, -3.0), Vector3(0.4, 2.5, 5), BLUE)


func _build_glass() -> void:
	for x in [-1.0, 0.0, 1.0]:
		_spawn_block(Vector3(x, 0.5, -1.0), Vector3(1, 1, 1), GLASS)


## 放在空地上，四周留出 > 玩家直径(0.6m) 的余量，避免卡缝
func _build_bounce_pads() -> void:
	_spawn_block(Vector3(0.0, 0.15, -6.0), Vector3(3, 0.3, 3), GREEN, true)
	_spawn_block(Vector3(7.5, 0.15, 6.0), Vector3(3, 0.3, 3), GREEN, true)


## 拴在方块上的球（v0.2.35）。从西侧柱子（中心 -3.5,2,-5、顶面 y=4）的顶端伸出一根横臂
## （方块 0.4×0.4×2.6，臂底 y=3.7），球用 2.4m 的绳拴在横臂末端 → **球心悬在 (-3.5, 1.3, -2.6)**。
##
## 为什么必须挂在"伸出去的臂"上、而不是直接挂柱子顶：绳子的锚点在方块上时球是**垂直吊在
## 锚点正下方**的，挂柱子顶中心的话球整个落在柱子内部（柱子 y∈[0,4] 是实心的），开局第一帧
## 就会被穿透恢复挤飞。挂横臂末端，球下方就是空地。
##
## 低位（球心 1.3m，球体范围 1.0~1.6m）是刻意的：玩家站在地上时胶囊体占 y∈[0,1.8]，
## 走路正好用胸口撞到它，能看着它荡起来。但**撞不开**它：v0.2.55 起玩家对道具零作用力，
## 球是被绳子拉住、靠自己的动量摆动的。球在 x=-3.5 这一列、z=-2.6，底下没有别的几何。
func _build_tether_ball() -> void:
	var arm := _spawn_block(Vector3(-3.5, 3.9, -3.7), Vector3(0.4, 0.4, 2.6), BLUE)
	var tether: TetherBall = TETHER_BALL_SCENE.instantiate()
	# 位置必须在 add_child 之前设好：TetherBall._ready() 会用**当时的**全局位置当锚点、并据此取绳长
	tether.position = Vector3(0.0, -0.2, 1.1)
	arm.add_child(tether)


## 左上角的版本号（v0.2.58 起）。实机反馈时必须能一眼确认"跑的是哪个包"——之前只能靠猜
## （用户报的"绿块上的方块能推动/转动"在当前代码里复现不出来，而症状与 v0.2.52 的手写推力
## 一模一样，见 CHANGELOG v0.2.58）。版本号的唯一来源是 project.godot 的
## `application/config/version`，这里只负责显示；导出包里同一个字符串也在。
func _build_version_label() -> void:
	var version := str(ProjectSettings.get_setting("application/config/version", "?"))
	print("platformer v%s" % version)
	var layer := CanvasLayer.new()
	layer.name = "VersionLabel"
	var label := Label.new()
	label.name = "Label"
	label.text = "v%s" % version
	label.position = Vector2(10.0, 6.0)
	label.add_theme_font_size_override("font_size", 14)
	# 关卡主色是 #F2F2F2：深灰半透明在白墙上看得见、又不抢视线（准星在画面中心）
	label.add_theme_color_override("font_color", Color(0.25, 0.25, 0.25, 0.6))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(label)
	# 记录状态行（F4，v0.2.64 起）：开着的时候红字提示，停止后显示文件名、4 秒后淡出
	_record_label = Label.new()
	_record_label.name = "RecordLabel"
	_record_label.position = Vector2(10.0, 26.0)
	_record_label.add_theme_font_size_override("font_size", 12)
	_record_label.add_theme_color_override("font_color", Color(0.6, 0.1, 0.1, 0.8))
	_record_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_record_label)
	# 调试读数面板（F3，v0.2.64）：默认隐藏；5 行、12px，紧贴版本号下面
	_debug_label = Label.new()
	_debug_label.name = "DebugLabel"
	_debug_label.position = Vector2(10.0, 26.0)
	_debug_label.add_theme_font_size_override("font_size", 12)
	_debug_label.add_theme_color_override("font_color", Color(0.1, 0.1, 0.1, 0.8))
	_debug_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_debug_label.visible = false
	layer.add_child(_debug_label)
	add_child(layer)


# --- F3 调试读数（v0.2.64）-----------------------------------------------------
#
# 起因：实机看到 GPU 占用 40%、问"正常吗"。当时能给的答案是"这份白盒场每帧算 28 次投影"
# （4 盏点光 × 6 面立方体阴影 + 太阳 4 级 PSSM），可那是**数代码**数出来的，不是从实机读出来的。
# 这个面板把运行时读数摆到画面上，两个用途：
#   ① 判断卡在哪：帧时间 16.7ms 而 CPU 只有几 ms ⇒ GPU 侧在填（分辨率/帧率/阴影），反之在 CPU；
#   ② 判断画面到底多不多：draw call 与图元数。白盒场本该是几百次 draw 的量级，若读到几千，
#      说明"简单场景"的假设本身不成立。
#
# 只刷新 4 Hz：读数是给人看的，没必要每帧重排文字，否则"面板自己在吃性能"会变成噪声。
# 面板收起时 _process 第一行就返回，零开销。

## 刷新间隔（秒）
const DEBUG_REFRESH_SECONDS := 0.25

var _debug_label: Label
var _debug_visible := false
var _debug_elapsed := 0.0
## 场景一侧的静态读数（投影 pass / 网格数）：光源配置运行期不变，打开面板时算一次就够
var _debug_scene_text := ""


func _process(delta: float) -> void:
	if not _debug_visible:
		return
	_debug_elapsed += delta
	if _debug_elapsed < DEBUG_REFRESH_SECONDS:
		return
	_debug_elapsed = 0.0
	_refresh_debug()


## F3：开关调试读数面板。打开的那一瞬间就填好读数（不等 0.25 秒），收起再打开也不会停在旧数字上。
func _toggle_debug() -> void:
	_debug_visible = not _debug_visible
	if _debug_label != null:
		_debug_label.visible = _debug_visible
		if _debug_visible:
			_debug_scene_text = _debug_scene_summary()
			_refresh_debug()
	# 记录状态行（F4）让开面板：读数 5 行约 90px，26 + 90 之后是 118
	if _record_label != null:
		_record_label.position = Vector2(10.0, 118.0 if _debug_visible else 26.0)
	print("F3 调试读数：%s" % ("开" if _debug_visible else "关"))


func _refresh_debug() -> void:
	if _debug_label == null:
		return
	var fps := Engine.get_frames_per_second()
	# 帧时间由帧率反算：屏幕上那两个数必须自洽（16.67ms ⇔ 60fps），否则读数没法用来判断
	var frame_ms := 1000.0 / maxf(fps, 0.001)
	var cpu_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var draws := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var prims := Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	var objects := int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var vram_mb := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var active := int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))
	# 窗口像素数就是 3D 的实际渲染像素数：项目里 stretch 是 disabled（默认），3D 不缩放
	var window: Vector2i = get_viewport().size
	var megapixels: float = window.x * window.y / 1000000.0
	var scale := float(ProjectSettings.get_setting("rendering/scaling_3d/scale", 1.0))
	var method := str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "?"))
	_debug_label.text = "\n".join(PackedStringArray([
		"FPS %6.1f   帧 %6.2f ms   CPU %5.2f ms" % [fps, frame_ms, cpu_ms],
		"draw %6d   图元 %6.1fk   物体 %5d" % [draws, prims / 1000.0, objects],
		"显存 %6.1f MB   节点 %5d   活跃刚体 %3d" % [vram_mb, nodes, active],
		"窗口 %dx%d (%.2f MP)   缩放 %.2f   %s" % [window.x, window.y, megapixels, scale, method],
		_debug_scene_text,
	]))


## 每帧投影 pass 数 = 点光盏数 × 每盏面数 + 太阳盏数 × PSSM 级数。立方体阴影一盏 6 面、
## 双抛物面 2 面；PSSM 正交 1 级、2 级、4 级（Godot 4 默认 4 级）。这是"40% GPU 花在哪"的那笔账。
func _debug_scene_summary() -> String:
	var meshes := find_children("*", "MeshInstance3D", true, false)
	var casters := 0
	for mesh in meshes:
		if (mesh as MeshInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			casters += 1
	var omnis := 0
	var omni_faces := 0
	var suns := 0
	var sun_splits := 0
	for light in find_children("*", "Light3D", true, false):
		if not (light as Light3D).shadow_enabled:
			continue
		if light is OmniLight3D:
			omnis += 1
			omni_faces = 6 if (light as OmniLight3D).omni_shadow_mode == OmniLight3D.SHADOW_CUBE else 2
		elif light is DirectionalLight3D:
			suns += 1
			match (light as DirectionalLight3D).directional_shadow_mode:
				DirectionalLight3D.SHADOW_ORTHOGONAL:
					sun_splits = 1
				DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS:
					sun_splits = 2
				_:
					sun_splits = 4
	return "投影 %d 盏×%d 面 + 太阳×%d 级 = %d pass   网格 %d（投阴影 %d）" % [
		omnis, omni_faces, sun_splits, omnis * omni_faces + suns * sun_splits,
		meshes.size(), casters]


## 玩家被两个对向的物体夹住时切失败状态（v0.2.61）：压停 + 红屏提示 + R 重开。
## 判定在 player_controller 里（见那边的长注释），这里只管"死给你看"。
var _player_dead := false


func _watch_player() -> void:
	var player := get_node_or_null("Player")
	if player != null and player.has_signal("crushed"):
		player.crushed.connect(_on_player_crushed)


func _on_player_crushed() -> void:
	if _player_dead:
		return
	_player_dead = true
	var layer := CanvasLayer.new()
	layer.name = "FailOverlay"
	layer.layer = 20
	var tint := ColorRect.new()
	tint.color = Color(0.25, 0.0, 0.0, 0.45)
	tint.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(tint)
	var label := Label.new()
	label.name = "Message"
	label.text = "被压碎了\n\n按 R 重开"
	label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 42)
	label.add_theme_color_override("font_color", Color(1.0, 0.95, 0.95))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(label)
	add_child(layer)
	print("玩家被夹住了：失败（按 R 重开）")


func is_player_dead() -> bool:
	return _player_dead


func _build_lights() -> void:
	for corner in LIGHT_CORNERS:
		var light := OmniLight3D.new()
		light.position = corner
		light.omni_range = 14.0
		light.omni_attenuation = 0.8
		light.light_energy = 2.5
		light.shadow_enabled = true
		add_child(light)


# --- 截图（临时排查用，无头环境看不到画面）-------------------------------------

## F12：把当前画面存成 exe 同目录的 platformer_shot_N.png；那里写不了就退到 user://
func _save_screenshot() -> void:
	_shot_index += 1
	var file_name := "platformer_shot_%d.png" % _shot_index
	await RenderingServer.frame_post_draw
	var texture := get_viewport().get_texture()
	if texture == null:
		return
	var image := texture.get_image()
	if image == null:
		return
	var path := OS.get_executable_path().get_base_dir().path_join(file_name)
	if image.save_png(path) != OK:
		image.save_png(OS.get_user_data_dir().path_join(file_name))

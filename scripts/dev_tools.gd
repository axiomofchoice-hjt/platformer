class_name DevTools
extends Node

## 开发期观测工具（v0.2.65 从 chamber_01.gd 拆出来）：
##   F3 = 调试读数面板；F5 = 刚体物理记录 CSV；F12 = 截图。
##
## 为什么单独一个节点：这三件都只在开发/排查时用，和"白盒几何、失败流程"没有关系。
## 拆开之后关卡脚本只留一行 `_dev.toggle_*()` 的按键分发；要出正式包时把这个节点摘掉，
## 关卡仍然完整（只是没有 F3/F5/F12）。
##
## 界面挂在关卡的 `VersionLabel` CanvasLayer 下（`ui_layer` 由关卡在 _ready 里传入），
## 所以 DebugLabel / RecordLabel 与版本号同一层、同一个坐标原点。

## 记录时长上限（秒）：到点自动停，免得忘了关把文件写大。
const RECORD_SECONDS := 30.0

## 读数刷新间隔（秒）。读数是给人看的，没必要每帧重排文字，否则"面板自己在吃性能"会变成噪声。
const DEBUG_REFRESH_SECONDS := 0.25

## 记录停止后"已保存 xxx"留多久（秒）。用时间而不是物理帧数：物理频率跟着显示器刷新率走，
## 按帧数算在高刷屏上会一闪而过。
const RECORD_STATUS_SECONDS := 4.0

## 版本号在 y=6；记录行默认 y=26，读数面板展开时让到 y=118（5 行约 90px）
const RECORD_LABEL_Y := 26.0
const DEBUG_LABEL_Y := 118.0


## 由关卡在 add_child 之前设置：DebugLabel / RecordLabel 挂到这个层里
var ui_layer: CanvasLayer

# --- F5 记录 ------------------------------------------------------------------
var _record: FileAccess
## 记录中的刚体道具（开始记录时抓一次；中途新生成的道具不会进来，够用）
var _record_bodies: Array[RigidBody3D] = []
var _record_frame := 0
var _record_path := ""
var _record_label: Label
var _record_status_left := 0.0

# --- F3 读数 ------------------------------------------------------------------
var _debug_label: Label
var _debug_visible := false
var _debug_elapsed := 0.0
## 场景一侧的静态读数（投影 pass / 网格数）：光源配置运行期不变，打开面板时算一次就够
var _debug_scene_text := ""

# --- F12 截图 -----------------------------------------------------------------
var _shot_index := 0


func _ready() -> void:
	_build_labels()


func _build_labels() -> void:
	if ui_layer == null:
		return
	# 记录状态行（F5）：开着的时候红字提示，停止后显示文件名、几秒后淡出
	_record_label = Label.new()
	_record_label.name = "RecordLabel"
	_record_label.position = Vector2(10.0, RECORD_LABEL_Y)
	_record_label.add_theme_font_size_override("font_size", 12)
	_record_label.add_theme_color_override("font_color", Color(0.6, 0.1, 0.1, 0.8))
	_record_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(_record_label)

	# 调试读数面板（F3）：默认隐藏；5 行、12px，紧贴版本号下面
	_debug_label = Label.new()
	_debug_label.name = "DebugLabel"
	_debug_label.position = Vector2(10.0, RECORD_LABEL_Y)
	_debug_label.add_theme_font_size_override("font_size", 12)
	_debug_label.add_theme_color_override("font_color", Color(0.1, 0.1, 0.1, 0.8))
	_debug_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_debug_label.visible = false
	ui_layer.add_child(_debug_label)


## F5：开始/停止记录。写的是**物理帧**（与渲染帧无关），每行一个道具：
## frame, name, px,py,pz, qx,qy,qz,qw, vx,vy,vz, wx,wy,wz, player_x,player_y,player_z
## 位置/四元数/线速度/角速度都是世界空间的，直接看角速度那一列就知道"什么时候开始转、绕哪个轴"。
func toggle_record() -> void:
	if _record != null:
		_record.close()
		_record = null
		print("F5 记录结束：%s（%d 帧）" % [_record_path, _record_frame])
		if _record_label != null:
			_record_label.text = "已保存 %s（%d 帧，F5 再录）" % [
				_record_path.get_file(), _record_frame]
			_record_status_left = RECORD_STATUS_SECONDS
		return
	_record_path = OS.get_executable_path().get_base_dir().path_join(
		"platformer_props_%d.csv" % Time.get_unix_time_from_system())
	_record = FileAccess.open(_record_path, FileAccess.WRITE)
	if _record == null:
		_record_path = OS.get_user_data_dir().path_join("platformer_props.csv")
		_record = FileAccess.open(_record_path, FileAccess.WRITE)
		if _record == null:
			print("F5 记录失败：写不了文件（%s）" % _record_path)
			return
	_record.store_csv_line(PackedStringArray(["frame", "name", "px", "py", "pz",
		"qx", "qy", "qz", "qw", "vx", "vy", "vz", "wx", "wy", "wz",
		"player_x", "player_y", "player_z"]))
	_record_bodies.clear()
	for child in get_parent().find_children("*", "RigidBody3D", true, false):
		_record_bodies.append(child as RigidBody3D)
	_record_frame = 0
	print("F5 记录开始：%s（%d 个刚体道具，最多 %.0f 秒）" % [
		_record_path, _record_bodies.size(), RECORD_SECONDS])
	if _record_label != null:
		_record_label.text = "● 记录中（F5 停止）"


func _physics_process(delta: float) -> void:
	if _record_status_left > 0.0:
		_record_status_left = maxf(_record_status_left - delta, 0.0)
		if _record_status_left == 0.0 and _record == null and _record_label != null:
			_record_label.text = ""
	if _record == null:
		return
	_record_frame += 1
	var player_pos := Vector3.ZERO
	var player := get_parent().get_node_or_null("Player") as Node3D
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
		print("F5 记录达到 %.0f 秒上限，自动停止" % RECORD_SECONDS)
		toggle_record()


## F3：开关调试读数面板。打开的那一瞬间就填好读数（不等 0.25 秒），收起再打开也不会停在旧数字上。
func toggle_debug() -> void:
	_debug_visible = not _debug_visible
	if _debug_label != null:
		_debug_label.visible = _debug_visible
		if _debug_visible:
			_debug_scene_text = _scene_summary()
			_refresh_debug()
	# 记录状态行（F5）让开面板：读数 5 行约 90px，26 + 90 之后是 118
	if _record_label != null:
		_record_label.position = Vector2(10.0, DEBUG_LABEL_Y if _debug_visible else RECORD_LABEL_Y)
	print("F3 调试读数：%s" % ("开" if _debug_visible else "关"))


func _process(delta: float) -> void:
	if not _debug_visible:
		return
	_debug_elapsed += delta
	if _debug_elapsed < DEBUG_REFRESH_SECONDS:
		return
	_debug_elapsed = 0.0
	_refresh_debug()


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
## v0.2.68 起默认没有点光（阳光模式），这时不再打印"0 盏×6 面"那半句。
func _scene_summary() -> String:
	var level := get_parent()
	var meshes := level.find_children("*", "MeshInstance3D", true, false)
	var casters := 0
	for mesh in meshes:
		if (mesh as MeshInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			casters += 1
	var omnis := 0
	var omni_faces := 0
	var suns := 0
	var sun_splits := 0
	for light in level.find_children("*", "Light3D", true, false):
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
	var lights: Array[String] = []
	if omnis > 0:
		lights.append("%d 盏×%d 面" % [omnis, omni_faces])
	if suns > 0:
		lights.append("太阳×%d 级" % sun_splits)
	var light_text := " + ".join(lights) if not lights.is_empty() else "无"
	return "投影 %s = %d pass   网格 %d（投阴影 %d）" % [
		light_text, omnis * omni_faces + suns * sun_splits, meshes.size(), casters]


## F12：把当前画面存成 exe 同目录的 platformer_shot_N.png；那里写不了就退到 user://
func save_screenshot() -> void:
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

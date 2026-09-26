extends Node3D

const WHITE := Color(0.949, 0.949, 0.949)
const ORANGE := Color(1.0, 0.596, 0.0)
const BLUE := Color(0.13, 0.588, 0.953)
const GLASS := Color(0.6, 0.9, 1.0, 0.15)
const GREEN := Color(0.298, 0.686, 0.314)

var _materials := {}
var _box_index := 0

# --- 临时诊断开关（v0.2.15：查"拿着球走动/转视角时有深色残影"，无法在无头环境看画面，只能靠实机对照）---
# F12 = 把当前画面存成 platformer_shot_N.png（先试 exe 同目录，失败再退到 user://）
# F1  = 全部灯光投影 关/开（判断那东西是不是某个投影）
# F2  = 球 隐藏/显示（判断那东西是不是球本身的明暗）
# F3  = 记录 5 秒（并把统计写到 platformer_diag.txt），中途连抓 3 帧存成 platformer_burst_1..3.png
#       （拿着球走动最能说明问题；3 张连续帧可以直接 diff 出球每帧在屏幕上移动多少像素）
# F4  = 球的自发光档位 0 / 0.15 / 0.45（判断那东西是不是球自己的背光暗面）
# 查清后这几段连同 _shot_index 一起删掉
var _shot_index := 0
var _all_shadows_off := false
var _recording := false

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not (event as InputEventKey).pressed:
		return
	match (event as InputEventKey).keycode:
		KEY_F1:
			_all_shadows_off = not _all_shadows_off
			for child in find_children("*", "Light3D", true, false):
				(child as Light3D).shadow_enabled = not _all_shadows_off
		KEY_F2:
			for node in get_tree().get_nodes_in_group("grabbable"):
				(node as Node3D).visible = not (node as Node3D).visible
		KEY_F3:
			_record_diagnostics()
		KEY_F4:
			_cycle_ball_emission()
		KEY_F12:
			_save_screenshot()

## 切换球的材质自发光档位（0 / 0.15 / 0.45），用来现场对照"深色残影"是不是球自己的背光暗面
func _cycle_ball_emission() -> void:
	for node in get_tree().get_nodes_in_group(Ball.GROUP):
		if node is Ball:
			print("球自发光 = %.2f" % (node as Ball).cycle_emission())

## 记录 5 秒内"相机每渲染帧的位移"、"手持球相对视野的偏差"和"球在屏幕上的每帧位移"，
## 写到 exe 同目录的 platformer_diag.txt。
## 相机位移若有 0 与某个固定值交替 = 视野还是 60Hz 台阶（高刷屏上世界会抖）；
## 球偏差的峰峰值是它在画面里来回晃多少（m），乘 77.5 约等于占屏高的百分比；
## 球的屏幕每帧位移是最终判据：每帧跳几十像素看起来就是重影，个位数像素才是平滑移动。
func _record_diagnostics() -> void:
	if _recording:
		return
	_recording = true
	var player := get_node_or_null("Player") as CharacterBody3D
	if player == null:
		_recording = false
		return
	var cam := player.get_node_or_null("Camera3D") as Camera3D
	if cam == null:
		_recording = false
		return

	var offset: Vector3 = player.get("hold_offset")
	var steps: Array[float] = []
	var devs: Array[float] = []
	var screen_devs: Array[float] = []
	var screen_steps: Array[float] = []
	var prev := cam.global_transform.origin
	var prev_screen := Vector2(INF, INF)
	var elapsed := 0.0
	var emission := 0.0
	var burst_done := false
	while elapsed < 5.0:
		await get_tree().process_frame
		elapsed += get_process_delta_time()
		if elapsed >= 2.0 and not burst_done:
			# 走动途中连抓 3 帧：残影到底是"一帧之内就有两个球"还是"帧与帧之间球跳得太多"，
			# 拿这 3 张图一 diff 就清楚（无头环境拿不到画面，只能实机抓）
			burst_done = true
			await _capture_burst(3)
		var origin := cam.global_transform.origin
		steps.append(origin.distance_to(prev))
		prev = origin
		var held: RigidBody3D = player.held_body()
		if held != null:
			var local := cam.global_transform.affine_inverse() * held.global_position
			devs.append(local.distance_to(offset))
			if held is Ball:
				emission = (held as Ball).emission_energy()
			# 渲染用的相机姿态 = 相机节点姿态（探针实测差值恒为 0.000000m），所以 unproject_position
			# 得到的就是玩家真正看到的球位
			var ball_px := cam.unproject_position(held.global_position)
			var target_px := cam.unproject_position(cam.global_transform * offset)
			screen_devs.append(ball_px.distance_to(target_px))
			if is_finite(prev_screen.x):
				screen_steps.append(ball_px.distance_to(prev_screen))
			prev_screen = ball_px

	var lines: Array[String] = []
	lines.append("physics_interpolation=%s  物理=%dHz  fps=%d  球自发光=%.2f" % [
		ProjectSettings.get_setting("physics/common/physics_interpolation"),
		Engine.physics_ticks_per_second,
		Engine.get_frames_per_second(), emission])
	lines.append("帧数=%d  手持采样=%d" % [steps.size(), devs.size()])
	lines.append("相机每帧位移: 最小 %.5f  平均 %.5f  最大 %.5f m" % [
		_stat(steps, "min"), _stat(steps, "mean"), _stat(steps, "max")])
	if devs.is_empty():
		lines.append("球在视野中的偏差: 记录期间没拿着球")
	else:
		var ripple: float = _stat(devs, "max") - _stat(devs, "min")
		lines.append("球在视野中的偏差: 平均 %.4f  峰峰 %.4f m（≈屏高 %.1f%%）" % [
			_stat(devs, "mean"), ripple, ripple * 77.5])
		lines.append("球在屏幕上的偏差: 平均 %.1f  峰峰 %.1f px" % [
			_stat(screen_devs, "mean"), _stat(screen_devs, "max") - _stat(screen_devs, "min")])
		lines.append("球在屏幕上每帧位移: 最小 %.1f  平均 %.1f  最大 %.1f px（视口宽 %d px；每帧跳几十像素看起来就是重影）" % [
			_stat(screen_steps, "min"), _stat(screen_steps, "mean"), _stat(screen_steps, "max"),
			int(get_viewport().get_visible_rect().size.x)])
	var text := "\n".join(lines) + "\n"
	var path := OS.get_executable_path().get_base_dir().path_join("platformer_diag.txt")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		file = FileAccess.open(OS.get_user_data_dir().path_join("platformer_diag.txt"), FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()
	print(text)
	_recording = false

func _stat(values: Array[float], kind: String) -> float:
	if values.is_empty():
		return 0.0
	var lo := INF
	var hi := -INF
	var sum := 0.0
	for v in values:
		lo = minf(lo, v)
		hi = maxf(hi, v)
		sum += v
	match kind:
		"min":
			return lo
		"max":
			return hi
		_:
			return sum / values.size()

func _save_screenshot() -> void:
	_shot_index += 1
	await _save_frame("platformer_shot_%d.png" % _shot_index)

## 连续抓 count 帧（每帧等一次 frame_post_draw，所以是真的连续帧）
func _capture_burst(count: int) -> void:
	for i in count:
		await _save_frame("platformer_burst_%d.png" % (i + 1))

## 把当前画面存成 png：先试 exe 同目录，失败再退到 user://
func _save_frame(file_name: String) -> void:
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

func _ready() -> void:
	_sync_physics_to_display()
	_build_room()
	_build_platforms()
	_build_ramps()
	_build_pillars()
	_build_glass()
	_build_bounce_pads()
	_build_lights()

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

# 在指定位置生成一个带碰撞的白盒体块
func _box(pos: Vector3, size: Vector3, color: Color, rot: Vector3 = Vector3.ZERO) -> void:
	var body := StaticBody3D.new()
	body.name = "Box_%d" % _box_index
	_box_index += 1
	body.position = pos
	body.rotation = rot
	_add_box_visual(body, size, color)
	add_child(body)

# 弹跳方块：玩家/物体碰到后以 95% 速率反弹
func _bounce_pad(pos: Vector3, size: Vector3) -> void:
	var body := BounceBlock.new()
	body.name = "BouncePad_%d" % _box_index
	_box_index += 1
	body.position = pos
	_add_box_visual(body, size, GREEN)
	add_child(body)

func _add_box_visual(body: StaticBody3D, size: Vector3, color: Color) -> void:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	box.material = _material(color)
	mesh.mesh = box

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape

	body.add_child(mesh)
	body.add_child(col)
	# 半透明方块（玻璃）不投实心阴影：否则它会把挡住的画面压暗，看起来像不透明
	if color.a < 1.0:
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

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

func _build_lights() -> void:
	var corners := [
		Vector3(-6.5, 6.8, -6.5),
		Vector3(6.5, 6.8, -6.5),
		Vector3(-6.5, 6.8, 6.5),
		Vector3(6.5, 6.8, 6.5),
	]
	for i in corners.size():
		var light := OmniLight3D.new()
		light.name = "OmniLight_%d" % i
		light.position = corners[i]
		light.omni_range = 14.0
		light.omni_attenuation = 0.8
		light.light_energy = 2.5
		light.shadow_enabled = true
		add_child(light)

func _build_room() -> void:
	var wall_t := 0.5
	_box(Vector3(0, -wall_t / 2.0, 0), Vector3(20, wall_t, 20), WHITE)  # 地板
	_box(Vector3(0, 4.0, -10.0), Vector3(20, 8, wall_t), WHITE)  # 北墙
	_box(Vector3(0, 4.0, 10.0), Vector3(20, 8, wall_t), WHITE)  # 南墙
	_box(Vector3(-10.0, 4.0, 0), Vector3(wall_t, 8, 20), WHITE)  # 西墙
	_box(Vector3(10.0, 4.0, 0), Vector3(wall_t, 8, 20), WHITE)  # 东墙
	_box(Vector3(0, 8.0, 0), Vector3(20, wall_t, 20), WHITE)  # 天花板

func _build_platforms() -> void:
	_box(Vector3(-6.0, 0.25, 1.5), Vector3(3, 0.5, 3), ORANGE)
	_box(Vector3(-6.0, 0.75, -1.5), Vector3(3, 0.5, 3), ORANGE)
	_box(Vector3(4.0, 0.5, 0), Vector3(4, 1, 4), ORANGE)
	_box(Vector3(0.0, 0.4, 3.0), Vector3(2.5, 0.8, 2.5), ORANGE)

func _build_ramps() -> void:
	_box(Vector3(-6.0, 0.08, 5.5), Vector3(3, 0.3, 3), ORANGE, Vector3(-0.15, 0, 0))
	_box(Vector3(6.0, 0.35, -4.0), Vector3(3.2, 0.3, 3), ORANGE, Vector3(0.0, 0, 0.2))

func _build_pillars() -> void:
	_box(Vector3(-3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), BLUE)
	_box(Vector3(3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), BLUE)
	_box(Vector3(-3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), BLUE)
	_box(Vector3(3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), BLUE)
	_box(Vector3(-3.0, 1.25, 8.2), Vector3(5, 2.5, 0.4), BLUE)
	_box(Vector3(8.2, 1.25, -3.0), Vector3(0.4, 2.5, 5), BLUE)

func _build_glass() -> void:
	for x in [-1.0, 0.0, 1.0]:
		_box(Vector3(x, 0.5, -1.0), Vector3(1, 1, 1), GLASS)

# 放在空地上，四周留出 > 玩家直径(0.6m) 的余量，避免卡缝
func _build_bounce_pads() -> void:
	_bounce_pad(Vector3(0.0, 0.15, -6.0), Vector3(3, 0.3, 3))
	_bounce_pad(Vector3(7.5, 0.15, 6.0), Vector3(3, 0.3, 3))

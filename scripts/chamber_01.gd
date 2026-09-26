extends Node3D

const WHITE := Color(0.949, 0.949, 0.949)
const ORANGE := Color(1.0, 0.596, 0.0)
const BLUE := Color(0.13, 0.588, 0.953)
const GLASS := Color(0.6, 0.9, 1.0, 0.15)
const GREEN := Color(0.298, 0.686, 0.314)

var _materials := {}
var _box_index := 0

# --- 临时诊断开关（v0.2.14：查"走动时球附近有深色残影"，无法在无头环境看画面，只能靠实机对照）---
# F12 = 把当前画面存成 platformer_shot_N.png（先试 exe 同目录，失败再退到 user://）
# F1  = 全部灯光投影 关/开（判断那东西是不是某个投影）
# F2  = 球 隐藏/显示（判断那东西是不是球本身的明暗）
# 查清后这三段连同 _shot_index 一起删掉
var _shot_index := 0
var _all_shadows_off := false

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
		KEY_F12:
			_save_screenshot()

func _save_screenshot() -> void:
	await RenderingServer.frame_post_draw
	var texture := get_viewport().get_texture()
	if texture == null:
		return
	var image := texture.get_image()
	if image == null:
		return
	_shot_index += 1
	var file_name := "platformer_shot_%d.png" % _shot_index
	var path := OS.get_executable_path().get_base_dir().path_join(file_name)
	if image.save_png(path) != OK:
		image.save_png(OS.get_user_data_dir().path_join(file_name))

func _ready() -> void:
	_build_room()
	_build_platforms()
	_build_ramps()
	_build_pillars()
	_build_glass()
	_build_bounce_pads()
	_build_lights()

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

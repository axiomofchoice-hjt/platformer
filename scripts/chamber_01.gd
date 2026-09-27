extends Node3D

## 白盒试炼场。场景文件里只放玩家、球、环境光和太阳，其余几何体全部在这里用代码生成。
##
## F12 = 把当前画面存成 platformer_shot_N.png（无头环境看不到画面，实机留证只能靠它）。
## v0.2.21 删掉了排查"深色残影"期间临时加的 F1~F4（灯光投影开关 / 球隐藏 / 5 秒诊断记录 /
## 自发光档位轮换）：结论早已定案（见 GDD v0.2.16），而"球在画面里到底在哪"现在由
## test_ball_grab.gd 的精确轮廓用例在无头环境里自动算，不再需要实机记录。需要时从 git 历史取回。

const WHITE := Color(0.949, 0.949, 0.949)
const ORANGE := Color(1.0, 0.596, 0.0)
const BLUE := Color(0.13, 0.588, 0.953)
const GLASS := Color(0.6, 0.9, 1.0, 0.15)
const GREEN := Color(0.298, 0.686, 0.314)

const WALL_THICKNESS := 0.5
const ROOM_HALF := 10.0
const ROOM_HEIGHT := 8.0

## 4 盏天花板角落点光（房间照明全部来自它们，没有环境光）
const LIGHT_CORNERS: Array[Vector3] = [
	Vector3(-6.5, 6.8, -6.5),
	Vector3(6.5, 6.8, -6.5),
	Vector3(-6.5, 6.8, 6.5),
	Vector3(6.5, 6.8, 6.5),
]

var _materials: Dictionary[String, StandardMaterial3D] = {}
var _block_index := 0
var _shot_index := 0


func _ready() -> void:
	_sync_physics_to_display()
	_build_room()
	_build_platforms()
	_build_ramps()
	_build_pillars()
	_build_glass()
	_build_bounce_pads()
	_build_lights()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and key.echo == false and key.keycode == KEY_F12:
		_save_screenshot()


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

func _save_screenshot() -> void:
	_shot_index += 1
	await _save_frame("platformer_shot_%d.png" % _shot_index)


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

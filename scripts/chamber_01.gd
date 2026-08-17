extends Node3D

class BoxData:
	var position: Vector3
	var size: Vector3
	var rotation: Vector3
	var color: Color

	func _init(p: Vector3, s: Vector3, r: Vector3, c: Color) -> void:
		position = p
		size = s
		rotation = r
		color = c

const WHITE := Color(0.949, 0.949, 0.949)
const ORANGE := Color(1.0, 0.596, 0.0)
const BLUE := Color(0.13, 0.588, 0.953)
const GLASS := Color(0.6, 0.9, 1.0, 0.35)

var terrain: Array[BoxData] = []
var _materials := {}

func _ready() -> void:
	_build_terrain()

func _build_terrain() -> void:
	terrain = []
	_build_room()
	_build_platforms()
	_build_ramps()
	_build_pillars()
	_build_glass()
	for i in terrain.size():
		_add_box(terrain[i], i)
	_build_lights()

func _build_lights() -> void:
	var positions := [
		Vector3(-6.5, 6.8, -6.5),
		Vector3(6.5, 6.8, -6.5),
		Vector3(-6.5, 6.8, 6.5),
		Vector3(6.5, 6.8, 6.5),
	]
	for i in positions.size():
		var light := OmniLight3D.new()
		light.name = "OmniLight_%d" % i
		light.position = positions[i]
		light.omni_range = 14.0
		light.omni_attenuation = 0.8
		light.light_energy = 2.5
		light.shadow_enabled = true
		add_child(light)

func _build_room() -> void:
	var wall_t := 0.5
	terrain.append(BoxData.new(Vector3(0, -wall_t / 2.0, 0), Vector3(20, wall_t, 20), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(0, 4.0, -10.0), Vector3(20, 8, wall_t), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(0, 4.0, 10.0), Vector3(20, 8, wall_t), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(-10.0, 4.0, 0), Vector3(wall_t, 8, 20), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(10.0, 4.0, 0), Vector3(wall_t, 8, 20), Vector3.ZERO, WHITE))
	terrain.append(BoxData.new(Vector3(0, 8.0, 0), Vector3(20, wall_t, 20), Vector3.ZERO, WHITE))

func _build_platforms() -> void:
	terrain.append(BoxData.new(Vector3(-6.0, 0.25, 1.5), Vector3(3, 0.5, 3), Vector3.ZERO, ORANGE))
	terrain.append(BoxData.new(Vector3(-6.0, 0.75, -1.5), Vector3(3, 0.5, 3), Vector3.ZERO, ORANGE))
	terrain.append(BoxData.new(Vector3(4.0, 0.5, 0), Vector3(4, 1, 4), Vector3.ZERO, ORANGE))
	terrain.append(BoxData.new(Vector3(0.0, 0.4, 3.0), Vector3(2.5, 0.8, 2.5), Vector3.ZERO, ORANGE))

func _build_ramps() -> void:
	terrain.append(BoxData.new(Vector3(-6.0, 0.08, 5.5), Vector3(3, 0.3, 3), Vector3(-0.15, 0, 0), ORANGE))
	terrain.append(BoxData.new(Vector3(6.0, 0.35, -4.0), Vector3(3.2, 0.3, 3), Vector3(0.0, 0, 0.2), ORANGE))

func _build_pillars() -> void:
	terrain.append(BoxData.new(Vector3(-3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(3.5, 2.0, -5.0), Vector3(0.8, 4, 0.8), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(-3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(3.5, 2.0, 5.0), Vector3(0.8, 4, 0.8), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(-3.0, 1.25, 8.2), Vector3(5, 2.5, 0.4), Vector3.ZERO, BLUE))
	terrain.append(BoxData.new(Vector3(8.2, 1.25, -3.0), Vector3(0.4, 2.5, 5), Vector3.ZERO, BLUE))

func _build_glass() -> void:
	terrain.append(BoxData.new(Vector3(-1.0, 0.5, -1.0), Vector3(1, 1, 1), Vector3.ZERO, GLASS))
	terrain.append(BoxData.new(Vector3(0.0, 0.5, -1.0), Vector3(1, 1, 1), Vector3.ZERO, GLASS))
	terrain.append(BoxData.new(Vector3(1.0, 0.5, -1.0), Vector3(1, 1, 1), Vector3.ZERO, GLASS))

func _add_box(data: BoxData, index: int) -> void:
	var body := StaticBody3D.new()
	body.name = "Box_%d" % index
	body.position = data.position
	body.rotation = data.rotation

	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = data.size
	box.material = _material(data.color)
	mesh.mesh = box

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = data.size
	col.shape = shape

	body.add_child(mesh)
	body.add_child(col)
	add_child(body)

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

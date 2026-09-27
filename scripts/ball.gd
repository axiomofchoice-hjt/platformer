class_name Ball
extends RigidBody3D

## 可抓取的球。玩家用视线射线在 GROUP 里找它（见 player_controller.gd 的 try_grab）：
## 准星指着它、且在抓取距离内时会被提亮成同色系的浅色（v0.2.22），作为"这个能拿"的提示。
##
## 外观（颜色 + emission_energy_multiplier = 0.15 的自发光）定义在 scenes/ball.tscn 的材质里，
## 脚本平时不插手：球离眼睛只有 0.8m，场景里又只有 4 盏天花板点光，朝玩家那一面偏暗，
## 抬一点自发光把暗面顶起来，免得走动时那块暗面在球面上扫过被误认成"残影"。
const GROUP := "grabbable"

## 可抓取提示的提亮量：原色朝白色插值多少。0.35 ≈ 明显更浅但仍是同一个色相，
## 不会浅到在白墙上糊成一片（关卡主色是 #F2F2F2）。
const HIGHLIGHT_LIGHTEN := 0.35

@onready var _mesh: MeshInstance3D = $MeshInstance3D

var _material: StandardMaterial3D
## 场景里定义的原始颜色，提示关掉时还原到它
var _base_color := Color.WHITE
var _highlighted := false


func _ready() -> void:
	add_to_group(GROUP)
	# 禁止睡眠：睡眠中的刚体不积分重力，也不能靠"写 linear_velocity"唤醒（Godot 里只有施加
	# 冲量/力才会）。球是随时会被推/抓的道具，一旦因为和玩家胶囊体/墙挤在一起而睡着，就会
	# 留在半空一动不动——用户报告的"放下球时球悬空"（GDD v0.2.18）走的正是这条路径。
	can_sleep = false

	if _mesh == null:
		return
	# 材质复制成这一颗球独有的：提亮是"这一颗"的状态，用共享材质会把场上其它球一起点亮
	var shared := _mesh.get_surface_override_material(0) as StandardMaterial3D
	if shared != null:
		_material = shared.duplicate() as StandardMaterial3D
		_mesh.set_surface_override_material(0, _material)
		_base_color = _material.albedo_color


## 切换"可抓取"提亮。由 player_controller 每物理帧按准星射线调用（重复调用不会重复设置）
func set_highlighted(on: bool) -> void:
	if _highlighted == on or _material == null:
		return
	_highlighted = on
	var color := _base_color.lightened(HIGHLIGHT_LIGHTEN) if on else _base_color
	_material.albedo_color = color
	# 自发光颜色跟着本体颜色走（场景里的不变量），否则提亮后自发光会留在原来的深色上
	_material.emission = color


func is_highlighted() -> bool:
	return _highlighted


## 球体在场景里定义的原始颜色（提亮前的那个）
func base_color() -> Color:
	return _base_color

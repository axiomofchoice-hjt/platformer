class_name Ball
extends RigidBody3D

## 可抓取的球。玩家用视线射线在 GROUP 里找它（见 player_controller.gd 的 try_grab）：
## 准星指着它、且在抓取距离内时会被提亮成同色系的浅色（v0.2.22），作为"这个能拿"的提示。
##
## 外观（颜色 + emission_energy_multiplier = 0.15 的自发光）定义在 scenes/ball.tscn 的材质里，
## 脚本平时不插手：球离眼睛只有 0.8m，场景里又只有 4 盏天花板点光，朝玩家那一面偏暗，
## 抬一点自发光把暗面顶起来，免得走动时那块暗面在球面上扫过被误认成"残影"。
##
## 球自身的物理材质只负责摩擦（0.8），**恢复系数是 0**：Godot 把碰撞双方的恢复系数相加，
## 所以弹性统一由**表面**提供——白盒 0.5（chamber_01.gd 的 TERRAIN_BOUNCE）、
## 弹跳方块 0.95（bounce_block.gd 的 bounce_factor）。球自己再写一个非 0 值就会叠到 ≥1，
## 变成完全弹性（v0.2.29 修的"球在弹跳方块上永远弹不停"）。
const GROUP := "grabbable"

## 可抓取提示的提亮量：原色朝白色插值多少。0.35 ≈ 明显更浅但仍是同一个色相，
## 不会浅到在白墙上糊成一片（关卡主色是 #F2F2F2）。
const HIGHLIGHT_LIGHTEN := 0.35

## 球的阻尼（linear_damp 与 angular_damp 都用它，_ready 里以 REPLACE 模式写入）。
## v0.2.30 由引擎默认的 0.1 调到 0.5：0.1 时球被推一下要滑很久（每秒只掉 9.5% 速度）。
##
## 注意这是**线性**阻尼（∝ v），不是二次空气阻力：速度按 e^(-damp·t) 衰减。
## 选值刻度（实测每秒剩余速度比，t=1s / 2s / 3s）：
##   0.1 → 90% / 82% / 74%（引擎默认，太滑）
##   0.3 → 74% / 55% / 41%
##   0.5 → 61% / 37% / 22%（当前）
##   1.0 → 37% / 14% /  5%（像陷在泥里）
## 玩家（CharacterBody3D）完全不吃阻尼，所以这一项只影响球。
##
## 请在**这里**调：_ready 会把它写进 linear_damp/angular_damp，
## 直接改球节点上的 linear_damp 会在运行时被覆盖。
## 用例 test_ball_damping_slows_it_down_in_flight 钉住这条衰减曲线。
@export_range(0.0, 5.0, 0.05) var damp := 0.5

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

	# 阻尼：用 REPLACE 而不是默认的 COMBINE，免得再叠加项目里的
	# physics/3d/default_linear_damp(0.1)——那样旋钮读数与实际生效值对不上。
	linear_damp_mode = DAMP_MODE_REPLACE
	angular_damp_mode = DAMP_MODE_REPLACE
	linear_damp = damp
	angular_damp = damp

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

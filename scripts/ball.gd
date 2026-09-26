class_name Ball
extends RigidBody3D

## 可被玩家抓取的物体标记。玩家按住左键时用视线射线查找这个组里的刚体。
const GROUP := "grabbable"

## 自发光档位（StandardMaterial3D.emission_energy_multiplier）。
## 为什么需要它：手持球离眼睛只有约 0.8m，而场景里只有 4 盏天花板点光、没有环境光，
## 所以球朝玩家这面的背光部分几乎全黑（截图实测最暗处亮度 0.10，球体亮部中位 0.43，
## 相差约 15 倍）。走动/转视角时球相对那 4 盏灯的位置一直在变，这块暗面就会在球面上扫过——
## 看起来就是"球上有一块深色残影在动"。抬一点自发光把暗面顶起来，外观就不再随位置变化。
## 游戏内按 F4 可现场切换这三档做对照（0 = 关掉，回到原来的纯漫反射外观）。
const EMISSION_STEPS := [0.0, 0.15, 0.45]
## 默认档位 0.15：把"暗部:亮部"从约 1:15 抬到约 1:2.3，仍保留立体感但不出现死黑
const DEFAULT_EMISSION_STEP := 1

var _emission_step := DEFAULT_EMISSION_STEP


func _ready() -> void:
	add_to_group(GROUP)
	set_emission_energy(float(EMISSION_STEPS[_emission_step]))
	# 禁止睡眠。睡眠中的刚体不积分重力，也不能靠"写 linear_velocity"唤醒（Godot 里只有施加
	# 冲量/力才会），所以只要球因为和玩家胶囊体/墙挤在一起而睡着，它就会留在半空一动不动——
	# 用户实测的"放下球时球悬空"就是这么来的（低头 85° 放下时手持点正好落在玩家胶囊体里，
	# 手持期间这一对碰撞被豁免，放下瞬间物理引擎靠穿透恢复把球挤出去，偶尔就留在那里睡着了；
	# 30 次重复里能复现 2 次）。球是随时会被推/抓的道具，本来也不该睡。
	can_sleep = false


## 球体的 MeshInstance3D（以后场景结构改了这里也不用动）
func mesh_instance() -> MeshInstance3D:
	for child in find_children("*", "MeshInstance3D", true, false):
		return child as MeshInstance3D
	return null


## 球体用的 StandardMaterial3D（场景里放在 surface_material_override/0）
func surface_material() -> StandardMaterial3D:
	var mesh := mesh_instance()
	if mesh == null:
		return null
	return mesh.get_surface_override_material(0) as StandardMaterial3D


## 设置自发光强度（0 = 关掉自发光，恢复纯漫反射外观）
func set_emission_energy(value: float) -> void:
	var material := surface_material()
	if material == null:
		return
	material.emission_enabled = value > 0.0
	# 自发光颜色必须跟着本体颜色，否则默认的黑色自发光等于没开
	material.emission = material.albedo_color
	material.emission_energy_multiplier = value


## 当前自发光强度
func emission_energy() -> float:
	var material := surface_material()
	if material == null:
		return 0.0
	return material.emission_energy_multiplier


## 切到下一档自发光（除错用，见 EMISSION_STEPS），返回新档位的值
func cycle_emission() -> float:
	_emission_step = (_emission_step + 1) % EMISSION_STEPS.size()
	var value := float(EMISSION_STEPS[_emission_step])
	set_emission_energy(value)
	return value

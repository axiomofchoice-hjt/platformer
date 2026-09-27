class_name Ball
extends RigidBody3D

## 可抓取的球。玩家用视线射线在 GROUP 里找它（见 player_controller.gd 的 try_grab）。
##
## 外观（颜色 + emission_energy_multiplier = 0.15 的自发光）全部定义在 scenes/ball.tscn 的材质里，
## 脚本不插手：球离眼睛只有 0.8m，场景里又只有 4 盏天花板点光，朝玩家那一面偏暗，
## 抬一点自发光把暗面顶起来，免得走动时那块暗面在球面上扫过被误认成"残影"。
## v0.2.21 删掉了运行期改自发光的接口（set_emission_energy / cycle_emission / EMISSION_STEPS）：
## 那是排查期间临时加的，而真正的"残影"是手持目标在世界坐标里（GDD v0.2.16），
## 留着只会让同一份外观有两个来源。
const GROUP := "grabbable"


func _ready() -> void:
	add_to_group(GROUP)
	# 禁止睡眠：睡眠中的刚体不积分重力，也不能靠"写 linear_velocity"唤醒（Godot 里只有施加
	# 冲量/力才会）。球是随时会被推/抓的道具，一旦因为和玩家胶囊体/墙挤在一起而睡着，就会
	# 留在半空一动不动——用户报告的"放下球时球悬空"（GDD v0.2.18）走的正是这条路径。
	can_sleep = false

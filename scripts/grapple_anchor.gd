class_name GrappleAnchor
extends Marker3D

## 钩索的**固定悬挂点**（v0.2.74）：关卡里摆一个看得见的环，玩家右键会连到它上面。
##
## 为什么要有节点（v0.2.70~v0.2.73 的锚点是"按下那一刻在头顶上方算出来的虚空点"）：
## 用户要求「悬挂点是一个固定点，要求玩家距离它足够近的时候才能右键连接，如果有多个可以连就取
## 玩家视角方向夹角最小的」。固定点必须在世界里真实存在——有关卡摆放的位置、有视觉标记、
## 能数出来、能被用例引用——"离得近"和"选哪个"这两条规则才有意义。
##
## 节点自己管外观（与 `PressurePlate` / `SensorDoor` 同一套写法：`new()` 出来 `add_child()`
## 就有环，关卡不用另外拼 mesh）：一个躺在 XZ 平面上的圆环，深空紫、自发光，蓝天和白地两种
## 背景上都一眼认得出。**转的只是环**（子节点），节点自身的 `global_position` 永远就是绳子的
## 锚点：`GrappleAnchor` 的位置在关卡里摆好之后不会再动。
##
## 环不参与物理：没有 `CollisionShape3D`、不投阴影，不挡人也不挡道具。

## 玩家侧靠这个组找锚点（`player_controller.find_grapple_anchor()`），关卡侧不用手写组名。
const GROUP := "grapple_anchors"

## 环的外/内半径（m）：中心到外缘 / 中心到内缘，管径 = (外 − 内) / 2 = 0.085m。
## 直径 1.1m 的环挂在 7.5~9m 高：站在地上抬头是一个看得清的圈（第一人称 2560 宽时约 90px，
## 见 build/.tmp-check/anchor_fp.png），又不会大到像个场景道具。
const RING_OUTER := 0.55
const RING_INNER := 0.38

## 视觉颜色：深空紫。白盒配色只有白/橙/蓝/绿 + 玻璃，紫色不在里面，蓝天前也够亮。
const RING_COLOR := Color(0.62, 0.26, 0.86)

## 环的自转角速度（rad/s）：慢慢转着，远远看一眼就知道"这里有东西"。
## 只转视觉子节点——锚点本身（节点的位置/朝向）保持不动，绳子从环心穿过去。
const RING_SPIN := 0.8

var _ring: MeshInstance3D


## 进树就入组：用例/关卡都用 `GrappleAnchor.new()` + `add_child()` 摆锚点，
## 组名只在代码里写一次（`player_controller` 按 `GrappleAnchor.GROUP` 扫）。
func _enter_tree() -> void:
	if not is_in_group(GROUP):
		add_to_group(GROUP)


func _ready() -> void:
	_ring = MeshInstance3D.new()
	_ring.name = "Ring"
	var torus := TorusMesh.new()
	torus.inner_radius = RING_INNER
	torus.outer_radius = RING_OUTER
	# 24×8 段：1.1m 的环在这个网格密度下已经看不出棱角，比默认省一半三角形
	torus.rings = 24
	torus.ring_segments = 8
	torus.material = _ring_material()
	_ring.mesh = torus
	# 不投阴影：它只是"这里能钩"的标记，不该在平台/地面上多出一圈影子
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring)


func _process(delta: float) -> void:
	if _ring != null:
		_ring.rotate_y(RING_SPIN * delta)


## 环的材质：自发光把颜色顶出来（背光/阴影里也是同一个亮度），粗糙度给 0.4
## 让它仍然有一点明暗变化、不像 UI 贴片。
func _ring_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = RING_COLOR
	material.emission_enabled = true
	material.emission = RING_COLOR
	material.emission_energy_multiplier = 1.4
	material.roughness = 0.4
	return material

extends GutTest

## 拴球（scripts/tether_ball.gd）里能脱离物理单独钉住的部分：绳子视觉的变换 + 场景配置。
## 绳子形状本身（会松弛、会弯）的纯逻辑在 test_rope_sim.gd 里；这里只管"把点变成圆柱"。
##
## 绳子那根圆柱用的是**单位网格**（高 1、半径 1），实际粗细和长度全靠 rope_transform 给的
## 非均匀缩放，所以"网格是不是单位的"和"基算得对不对"必须一起钉——只钉一个的话，
## 改网格或改缩放任何一边都能悄悄把绳子画粗/画短而用例全绿。

const TetherScene := preload("res://scenes/tether_ball.tscn")


func test_rope_transform_spans_from_anchor_to_ball() -> void:
	var from := Vector3(0.0, 5.0, 0.0)
	var to := Vector3(1.0, 2.0, -2.0)
	var radius := 0.03
	var t := TetherBall.rope_transform(from, to, radius)
	var delta := to - from
	assert_lt((t.origin - (from + to) * 0.5).length(), 0.0001, "圆柱中心应在锚点与球心的中点上")
	assert_almost_eq(t.basis.y.length(), delta.length(), 0.0001, "本地 Y 轴的长度应正好是绳长")
	assert_lt((t.basis.y.normalized() - delta.normalized()).length(), 0.0001, "本地 Y 轴应指向球")
	assert_almost_eq(t.basis.x.length(), radius, 0.0001, "本地 X 轴的长度应是绳子半径")
	assert_almost_eq(t.basis.z.length(), radius, 0.0001, "本地 Z 轴的长度应是绳子半径")
	# 三轴两两正交 + 右手系：镜像（行列式为负）会让圆柱的法线翻过来、光照反过来
	assert_almost_eq(t.basis.x.dot(t.basis.y), 0.0, 0.0001)
	assert_almost_eq(t.basis.x.dot(t.basis.z), 0.0, 0.0001)
	assert_almost_eq(t.basis.y.dot(t.basis.z), 0.0, 0.0001)
	assert_gt(t.basis.determinant(), 0.0, "三轴必须构成右手系、不能镜像")


## 竖直的绳子是**退化分支**：绳子方向和参考轴 Vector3.UP 平行，叉积为零向量。
func test_rope_transform_survives_a_straight_down_rope() -> void:
	var t := TetherBall.rope_transform(Vector3(0.0, 5.0, 0.0), Vector3(0.0, 2.0, 0.0), 0.03)
	assert_true(t.origin.is_finite() and t.basis.determinant() > 0.0, "竖直绳子不该算出 NaN/退化基")
	assert_almost_eq(t.basis.y.length(), 3.0, 0.0001)
	assert_almost_eq(t.origin.y, 3.5, 0.0001)


func test_rope_transform_survives_a_horizontal_rope() -> void:
	var t := TetherBall.rope_transform(Vector3(0.0, 5.0, 0.0), Vector3(2.0, 5.0, 0.0), 0.03)
	assert_true(t.origin.is_finite() and t.basis.determinant() > 0.0)
	assert_almost_eq(t.basis.y.length(), 2.0, 0.0001)
	assert_almost_eq(t.origin.x, 1.0, 0.0001)


func test_rope_transform_of_two_identical_points_is_finite() -> void:
	var t := TetherBall.rope_transform(Vector3(1.0, 2.0, 3.0), Vector3(1.0, 2.0, 3.0), 0.03)
	assert_true(t.origin.is_finite(), "两端重合时也不该产生 NaN")
	assert_true(t.basis.determinant() > 0.0)


## 绳子是**分段**画的：每段两端各朝外多伸 rope_radius（overlap），把弯起来时相邻两段之间的
## 楔形缺口盖住。方向、中点、粗细都不能被这次叠长改变（长度 = 两点间距 + 2×overlap）。
func test_rope_transform_overlaps_both_ends_when_asked() -> void:
	var from := Vector3(0.0, 5.0, 0.0)
	var to := Vector3(1.0, 4.0, -2.0)
	var radius := 0.015
	var span := from.distance_to(to)
	var unit := (to - from).normalized()
	var t := TetherBall.rope_transform(from, to, radius, radius)
	assert_almost_eq(t.basis.y.length(), span + radius * 2.0, 0.0001,
		"叠长后每段应比两点间距长 2×radius")
	assert_lt((t.basis.y.normalized() - unit).length(), 0.0001, "叠长之后方向不能变")
	assert_almost_eq(t.basis.x.length(), radius, 0.0001, "粗细仍由 rope_radius 决定")
	assert_lt((t.origin - (from + to) * 0.5).length(), 0.0001, "中点不该被叠长挪动")
	assert_lt((t * Vector3(0.0, 0.5, 0.0) - (to + unit * radius)).length(), 0.0001,
		"局部 +Y 端点应落在 to 往外 radius 处")
	assert_lt((t * Vector3(0.0, -0.5, 0.0) - (from - unit * radius)).length(), 0.0001)


func test_rope_mesh_is_a_unit_cylinder() -> void:
	var tether := TetherScene.instantiate()
	# 同步 free 而不是 autoqfree：这两条用例只检查场景配置、从没把节点挂进树，
	# 而 autoqfree 的 queue_free 在无头跑里会拖到孤儿计数之后才落地（GUT 报 5 Orphans）。
	autofree(tether)
	var mesh := (tether.get_node("Rope") as MeshInstance3D).mesh as CylinderMesh
	assert_not_null(mesh, "绳子应该用圆柱网格")
	if mesh == null:
		return
	assert_almost_eq(mesh.height, 1.0, 0.0001, "圆柱网格必须是单位高——长度靠 rope_transform 缩放")
	assert_almost_eq(mesh.top_radius, 1.0, 0.0001, "圆柱网格必须是单位半径")
	assert_almost_eq(mesh.bottom_radius, 1.0, 0.0001)


func test_tether_scene_hangs_an_ungrabbable_ball_below_the_anchor() -> void:
	var tether := TetherScene.instantiate()
	# 同上：节点没进树，autofree 的同步释放不会漏给孤儿计数器
	autofree(tether)
	var ball := tether.get_node("Ball") as Ball
	assert_not_null(ball, "拴球场景里应该有一颗球")
	if ball == null:
		return
	assert_false(ball.grabbable, "拴住的球必须预设成不可抓取（详见 ball.gd 的 grabbable）")
	var offset := (ball as Node3D).position
	assert_gt(-offset.y, 0.5, "球应在锚点下方（向下挂）")
	assert_almost_eq(offset.x, 0.0, 0.0001, "球应挂在节点正下方")
	assert_almost_eq(offset.z, 0.0, 0.0001)

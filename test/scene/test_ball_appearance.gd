extends GutTest

## 球的外观与状态契约。
##
## 球离眼睛只有 0.8m，场景里只有 4 盏天花板点光、没有环境光，所以球朝玩家那一面偏暗
## （实测最暗处亮度 0.10、中位 0.43）。材质里那点自发光（0.15）把暗面顶起来，免得走动时
## 那块暗面在球面上扫过被当成"残影"。材质定义在 scenes/ball.tscn，这里只钉住它没被删掉。

const BallScene := preload("res://scenes/ball.tscn")


func _make_ball() -> Ball:
	var ball := BallScene.instantiate() as Ball
	add_child_autofree(ball)
	ball.global_position = Vector3(0, 0.5, 0)
	return ball


## 场景里的球体材质（surface_material_override/0）
func _surface_material(ball: Ball) -> StandardMaterial3D:
	var mesh := ball.get_node("MeshInstance3D") as MeshInstance3D
	assert_not_null(mesh, "球场景里应有 MeshInstance3D")
	return mesh.get_surface_override_material(0) as StandardMaterial3D


func test_material_lifts_the_dark_side_with_emission() -> void:
	var material := _surface_material(_make_ball())
	assert_not_null(material, "球体应该带 surface_material_override/0 上的 StandardMaterial3D")
	assert_true(material.emission_enabled, "自发光必须开着：否则球朝向玩家的背光面近乎全黑，走动时那块暗面会扫成残影")
	assert_gt(material.emission_energy_multiplier, 0.0, "自发光强度要大于 0，否则等于没开")
	# 自发光颜色默认是黑色，只开开关不设颜色等于没开
	assert_gt(material.emission.r + material.emission.g + material.emission.b, 0.0, "自发光颜色不能是黑色的")


func test_ball_is_in_the_grabbable_group_and_never_sleeps() -> void:
	var ball := _make_ball()
	assert_true(ball.is_in_group(Ball.GROUP), "玩家靠这个组找可抓取物体")
	# 睡眠刚体不积分重力、写 velocity 也唤不醒，是"放下后球悬在半空"的成因之一（GDD v0.2.18）
	assert_false(ball.can_sleep, "球不该睡眠")

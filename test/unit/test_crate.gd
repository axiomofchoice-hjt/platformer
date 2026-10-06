extends GutTest

## 方块朝向的**纯数学**契约：`Crate.align_face()` —— 把"最接近目标方向的那个面"用**最小旋转**
## 转正。抓在手里朝向玩家（目标 = 眼睛方向）、放下时贴住切面（目标 = 表面法线）用的是同一条规则，
## 它算错两边一起错，所以这里不碰物理、只钉几何（场景级行为见 test/scene/test_crate.gd）。

const EPS := 0.0001
## 六个面法线里离目标最近的那个，与目标的夹角上界：acos(1/√3) = 54.7356°
const MAX_ANGLE := 54.7356


## 把一个姿态的六个面法线都取出来（用来找"哪个面指向目标"）
func _face_normals(basis: Basis) -> Array[Vector3]:
	return [basis.x, -basis.x, basis.y, -basis.y, basis.z, -basis.z]


## 六个面里与 direction 最贴合的那个的点积（= 1 表示某个面正好指向它）
func _best_face_dot(basis: Basis, direction: Vector3) -> float:
	var best := -2.0
	for axis in _face_normals(basis):
		best = maxf(best, axis.dot(direction))
	return best


## 两次姿态之间的转角（度）
func _angle_between(from: Basis, to: Basis) -> float:
	return rad_to_deg(from.get_rotation_quaternion().angle_to(to.get_rotation_quaternion()))


func _assert_orthonormal(basis: Basis, why: String) -> void:
	assert_almost_eq(basis.determinant(), 1.0, EPS,
		"%s：必须是纯旋转（行列式 +1，不能出镜像），实测 %.6f" % [why, basis.determinant()])
	assert_almost_eq(basis.x.length(), 1.0, EPS, "%s：X 轴应是单位向量" % why)
	assert_almost_eq(basis.y.length(), 1.0, EPS, "%s：Y 轴应是单位向量" % why)
	assert_almost_eq(basis.z.length(), 1.0, EPS, "%s：Z 轴应是单位向量" % why)
	assert_almost_eq(basis.x.dot(basis.y), 0.0, EPS, "%s：三轴必须两两垂直" % why)
	assert_almost_eq(basis.x.dot(basis.z), 0.0, EPS, "%s：三轴必须两两垂直" % why)
	assert_almost_eq(basis.y.dot(basis.z), 0.0, EPS, "%s：三轴必须两两垂直" % why)


func test_a_face_that_already_points_at_the_target_is_not_touched() -> void:
	var aligned := Crate.align_face(Basis.IDENTITY, Vector3.RIGHT)
	assert_true(aligned.is_equal_approx(Basis.IDENTITY),
		"方块已经有一个面正对目标时不该转（实测 %s）" % aligned)


func test_the_nearest_face_is_rotated_exactly_onto_the_target() -> void:
	# 目标在 +X 与 +Y 之间 45°：最近的是 +X 面，绕 Z 转 45° 正好贴上
	var direction := Vector3(1, 1, 0).normalized()
	var aligned := Crate.align_face(Basis.IDENTITY, direction)
	assert_almost_eq(aligned.x.dot(direction), 1.0, EPS,
		"+X 面应精确指向目标方向（实测点积 %.6f）" % aligned.x.dot(direction))
	assert_almost_eq(_angle_between(Basis.IDENTITY, aligned), 45.0, 0.01,
		"最小旋转就是两者之间的夹角 45°（实测 %.3f°）")


func test_the_signed_face_is_used_when_the_target_points_down() -> void:
	# 目标朝下时该用 −Y 面：原姿态本来就满足，不该被转成"用 +Y 面翻过去"
	var aligned := Crate.align_face(Basis.IDENTITY, Vector3.DOWN)
	assert_almost_eq(-aligned.y.dot(Vector3.DOWN), 1.0, EPS, "−Y 面应指向下方")
	assert_true(aligned.is_equal_approx(Basis.IDENTITY), "已经贴合的朝向不该被改动")


func test_a_tilted_cube_gets_the_shortest_arc_onto_the_target() -> void:
	# 随便摆一个歪掉的姿态，目标取"接近它的 +Z 面"的方向
	var basis := Basis(Vector3(0.3, 1.0, 0.2).normalized(), deg_to_rad(37.0)) \
		* Basis(Vector3.UP, deg_to_rad(20.0))
	var direction := (basis.z + Vector3(0.0, 0.3, 0.1)).normalized()
	var aligned := Crate.align_face(basis, direction)

	assert_almost_eq(_best_face_dot(aligned, direction), 1.0, EPS,
		"转完必须正好有一个面指向目标（实测 %.6f）" % _best_face_dot(aligned, direction))
	assert_lt(_angle_between(basis, aligned), MAX_ANGLE + 0.01,
		"转角不能超过「最近的面」与目标的夹角上界 %.2f°（实测 %.3f°）" % [
			MAX_ANGLE, _angle_between(basis, aligned)])
	_assert_orthonormal(aligned, "歪姿态对齐后")


func test_align_face_is_orthonormal_for_directions_all_around() -> void:
	# 扫一圈方向：任何方向都必须得到"纯旋转 + 有一个面正对"。这条同时挡住两类错法——
	# 用叉积当旋转轴时的退化（平行时为零向量）、以及顺手用 Basis.looking_at 带来的镜像/翻转。
	var checked := 0
	for phi_deg in range(0, 360, 30):
		for theta_deg in range(-80, 81, 20):
			var phi := deg_to_rad(float(phi_deg))
			var theta := deg_to_rad(float(theta_deg))
			var direction := Vector3(cos(theta) * cos(phi), sin(theta), cos(theta) * sin(phi))
			var basis := Basis(Vector3.FORWARD, deg_to_rad(float(phi_deg % 90))) \
				* Basis(Vector3.RIGHT, deg_to_rad(float(theta_deg % 45)))
			var aligned := Crate.align_face(basis, direction)
			_assert_orthonormal(aligned, "方向 %s" % direction)
			assert_almost_eq(_best_face_dot(aligned, direction), 1.0, EPS,
				"方向 %s：必须有一个面正对它（实测 %.6f）" % [
					direction, _best_face_dot(aligned, direction)])
			checked += 1
	assert_gt(checked, 100, "应该扫过足够多的方向（实测 %d 个）" % checked)


func test_align_face_is_idempotent() -> void:
	# 每渲染帧都会拿"当前姿态"再算一次目标（手持期间与位置动画一起推进），
	# 已经对齐的姿态再对齐一次必须原样返回，否则方块会在手里永远微微地转
	var direction := Vector3(0.4, -1.0, 0.25).normalized()
	var once := Crate.align_face(Basis.IDENTITY, direction)
	var twice := Crate.align_face(once, direction)
	assert_true(twice.is_equal_approx(once),
		"再对齐一次不应改变姿态（实测转角 %.6f°）" % _angle_between(once, twice))


func test_normalizing_the_direction_does_not_matter() -> void:
	# 调用方给的可能是没归一化的向量（眼睛方向、表面法线），结果必须一样
	var direction := Vector3(0.4, -1.0, 0.25)
	var unit := Crate.align_face(Basis.IDENTITY, direction.normalized())
	var raw := Crate.align_face(Basis.IDENTITY, direction)
	assert_true(raw.is_equal_approx(unit), "非单位向量与归一化后应给出同一姿态")

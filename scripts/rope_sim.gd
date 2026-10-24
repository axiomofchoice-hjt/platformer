class_name RopeSim
extends RefCounted

## 绳子的数值模拟（v0.2.37）：一串等长的"质点-约束"链，两端分别钉在锚点和球上。
##
## 为什么需要它：引擎的 `PinJoint3D` 是**刚性连杆**——把两点钉成固定距离，挡拉**也挡推**，
## 所以球永远在半径 L 的球面上、绳子永远绷直，既松不下来也靠不近。绳子只能**拉**：
## 球比绳长更靠近锚点时，多出来的绳长必须在重力下垂成一圈。这份模拟只做一件事——
## 每段的长度硬性投影回 `rope_length / segments`（PBD，跑几轮迭代），两端是外部每帧给的
## 权威位置，所以它**拉不长**、也不会把球/锚点拽动。
##
## 纯逻辑、不碰节点：`tether_ball.gd` 每物理帧调 `step()` 再照着 `points` 摆圆柱；
## `test/unit/test_rope_sim.gd` 直接钉住"段长不变 / 两端不跑 / 靠近时确实垂下来"。
##
## 数值口径：Verlet 积分（用上一帧位置当速度）+ 位置约束投影。
## 两端的点**不积分**——锚点和球的位置每帧由外部写死，绳子只能适应它们。

## 让松弛的绳子"往哪边弯"的种子加速度（m/s²）。
##
## 为什么必须有它：两端被钉住的这一串点在**完全笔直**时是个不稳定的平衡点——绳长多出来时
## 想弯下来，得先有横向扰动。竖直的绳子尤其致命：重力沿绳方向、每段约束的修正也沿绳方向，
## 数值上没有任何横向分量，结果会永远卡在直线上（实测：球离锚点 1.8m、绳长 2.4m，跑 240 帧
## 仍是直线，而且那 16 段的长度投影互相打架、总长被"拉"成 1.8m 甚至 +7%）。
## 给中间点加一点横向加速度当种子，弯下去之后形状由重力决定。只在**真的松弛**时给：
## 绷直时那点横向加速度会被"迭代没收敛完"的约束留下一个小肚子（实测 32 轮下 7cm），
## 反而把本该笔直的绳子画弯了；绷直的绳子两端距离 = 绳长，本来就弯不了。
const BUCKLE_ACCELERATION := 1.0

## 多松才算"松弛"（m）：球比绳长短这么多以上才给横向种子。
## 小于它时绳子维持直线（此时那点余长直接体现为模拟总长略短，肉眼不可见）。
const BUCKLE_DEADZONE := 0.01

## 每段的长度（= 绳长 / 段数）。`step()` 的约束目标就是它。
var segment_length := 0.0

## 质点的位置（全局坐标）：`points[0]` = 锚点、`points[-1]` = 球。
## 两端每帧都会被外部覆盖，中间的点由 `step()` 推进。
var points := PackedVector3Array()

## 上一帧的位置（Verlet 的"速度"就藏在它里面）。只在内部用。
var _previous := PackedVector3Array()


## 初始形状：两端之间的直线（0 = 锚点、segments = 球），速度为零（`_previous` 同值）。
func _init(anchor: Vector3, ball: Vector3, rope_length: float, segments: int) -> void:
	segment_length = rope_length / float(segments)
	for i in segments + 1:
		var point := anchor.lerp(ball, float(i) / float(segments))
		points.append(point)
		_previous.append(point)


## 走一个物理步。`anchor` / `ball` 是这一帧两端的权威位置（球来自刚体、锚点来自场景节点），
## `gravity` 用球感受到的那份重力（它是世界重力 × 球的重力缩放），`damping` 是绳子形状自己的
## 阻尼（1/s，只作用在中间点上，不碰球），`iterations` 是约束迭代轮数。
func step(anchor: Vector3, ball: Vector3, delta: float, gravity: Vector3,
		damping: float, iterations: int) -> void:
	var last := points.size() - 1
	var keep := exp(-damping * delta)
	var acceleration := gravity * delta * delta
	var buckle := Vector3.ZERO
	if anchor.distance_to(ball) < segment_length * float(last) - BUCKLE_DEADZONE:
		buckle = _buckle_direction(anchor, ball) * (BUCKLE_ACCELERATION * delta * delta)
	for i in range(1, last):
		var current := points[i]
		points[i] += (points[i] - _previous[i]) * keep + acceleration + buckle
		_previous[i] = current
	# 两端钉死：每轮迭代都重新写回去，约束只动中间的点
	for _iteration in iterations:
		points[0] = anchor
		points[last] = ball
		_resolve_segments(last)


## 把整串点重新摆成两端之间的直线、速度清零（`_previous` 同值，下一帧不会"抖"）。
##
## 绳子**绷直**时几何上只允许这一种形状（两端距离 = 绳长，没有任何余量能弯），但 PBD 的
## 收敛残差会留下一点"波浪"：实测 6.9m 的钩索在 32 轮下总长 +0.37%、靠下的三四段在相机前
## 鼓出 10cm，第一人称里看就是一个锥子。绷直时直接钉成直线，松弛时才交给 `step()`。
func set_straight(anchor: Vector3, ball: Vector3) -> void:
	var last := points.size() - 1
	for i in points.size():
		var point := anchor.lerp(ball, float(i) / float(last))
		points[i] = point
		_previous[i] = point


## 现在这串点的总长（把每段加起来）。绳子拉不长：稳定状态它应该 ≈ 绳长。
## 单元用例靠它钉住"松弛归松弛，长度不能变"。
func total_length() -> float:
	var total := 0.0
	for i in points.size() - 1:
		total += points[i].distance_to(points[i + 1])
	return total


## 与"锚点→球"垂直的一个固定方向（竖直的绳子取世界 X），决定松弛时往哪边弯。
## 固定方向（而不是随机/跟随球速）是为了同一局里可复现：松弛的绳子总是往同一边垂。
static func _buckle_direction(anchor: Vector3, ball: Vector3) -> Vector3:
	var axis := ball - anchor
	if axis.length() < 0.0001:
		return Vector3.RIGHT
	var side := axis.normalized().cross(Vector3.UP)
	# 绳子竖直时叉积退化成零向量，换成世界 X
	if side.length() < 0.01:
		return Vector3.RIGHT
	return side.normalized()


## 把所有段的长度投影回 segment_length。**逐段**传播（Gauss-Seidel），所以要跑多轮——
## 轮数太少时，松弛的大圈会"抽"在一起、长度也回不到绳长。
func _resolve_segments(last: int) -> void:
	for i in last:
		var from := points[i]
		var to := points[i + 1]
		var delta := to - from
		var distance := delta.length()
		if distance < 0.000001:
			# 两点重合：没有方向可推，随便掰开一点，别让归一化产生 NaN。
			# 现实中只有"球正好落在锚点上"这一瞬间会走到，掰开后下一轮就正常了。
			points[i + 1] = from + Vector3(segment_length, 0.0, 0.0)
			continue
		var correction := delta * ((distance - segment_length) / distance)
		if i == 0:
			# 锚点钉死：误差全由下一个点吃
			points[i + 1] = to - correction
		elif i + 1 == last:
			# 球钉死：误差全由上一个点吃
			points[i] = from + correction
		else:
			points[i] = from + correction * 0.5
			points[i + 1] = to - correction * 0.5

extends GutTest

## 绳子模拟（scripts/rope_sim.gd，v0.2.37）的**纯逻辑**：段长守恒、两端钉死、松弛会弯。
##
## 这是"绳子 vs 刚性连杆"的分界线所在：关节把两端距离钉死（永远绷直），
## 这份模拟只把**每段的长度**钉死（总长 = 绳长），两端一旦靠近，多出来的绳长只能弯出去。
## 用例是同步跑的（RopeSim 不碰节点、不碰物理服务器），所以能直接钉住形状。

## 关卡里球感受到的重力（玩家的 24 m/s²；v0.2.65 起项目默认重力就是这个值）
const GRAVITY := Vector3(0, -24.0, 0)
const DT := 1.0 / 60.0
const SEGMENTS := 16
const ROPE_LENGTH := 2.4
const ANCHOR := Vector3(0, 5, 0)
## 迭代轮数取和 tether_ball.gd 一样的 32（松弛 0.6m 时实测总长 +0.53%）
const ITERATIONS := 32


func _make(ball: Vector3, segments := SEGMENTS) -> RopeSim:
	return RopeSim.new(ANCHOR, ball, ROPE_LENGTH, segments)


func _run(sim: RopeSim, ball: Vector3, frames: int) -> void:
	for i in frames:
		sim.step(ANCHOR, ball, DT, GRAVITY, 2.0, ITERATIONS)


## 绳子相对"锚点→球"这条直线的最大偏离：绷直时应为 0，松弛时就是垂下来的幅度
func _bend(sim: RopeSim, ball: Vector3) -> float:
	var axis := ball - ANCHOR
	var worst := 0.0
	for point in sim.points:
		var t := clampf((point - ANCHOR).dot(axis) / axis.length_squared(), 0.0, 1.0)
		worst = maxf(worst, point.distance_to(ANCHOR + axis * t))
	return worst


func test_starts_as_a_straight_line_of_the_rope_length() -> void:
	var sim := _make(ANCHOR + Vector3(0, -ROPE_LENGTH, 0))
	assert_eq(sim.points.size(), SEGMENTS + 1, "n 段绳子要有 n+1 个点")
	assert_almost_eq(sim.segment_length, ROPE_LENGTH / SEGMENTS, 0.0001)
	assert_almost_eq(sim.total_length(), ROPE_LENGTH, 0.0001, "初始形状是直线，总长 = 绳长")
	assert_almost_eq(_bend(sim, ANCHOR + Vector3(0, -ROPE_LENGTH, 0)), 0.0, 0.0001)


## 绷直：两端距离已经 = 绳长，唯一能满足段长的形状就是直线，跑多久都不许长出肚子。
## 这条同时钉住了那个"横向种子"必须**只在松弛时**给（否则 32 轮不收敛的约束会留下小肚子）。
func test_taut_rope_stays_straight_and_keeps_its_length() -> void:
	var ball := ANCHOR + Vector3(0, -ROPE_LENGTH, 0)
	var sim := _make(ball)
	_run(sim, ball, 240)
	assert_almost_eq(sim.total_length(), ROPE_LENGTH, 0.001, "绷直时总长必须精确 = 绳长")
	assert_lt(_bend(sim, ball), 0.001, "绷直时不该弯")
	assert_almost_eq(sim.points[SEGMENTS].y, ball.y, 0.0001, "末端必须钉在球心上")


## 松弛：球比绳长更靠近锚点，多出来的绳长只能在重力下垂下来。
## 竖直的绳子是**退化情形**：重力与每段约束的修正都沿绳方向，没有横向种子会永远卡在直线。
func test_slack_rope_buckles_and_still_keeps_its_length() -> void:
	var ball := ANCHOR + Vector3(0, -1.8, 0)  # 离锚点 1.8，松弛 0.6
	var sim := _make(ball)
	_run(sim, ball, 240)
	assert_gt(_bend(sim, ball), 0.1, "松弛 0.6m 必须明显垂下来（实测 0.30m）")
	assert_almost_eq(sim.total_length(), ROPE_LENGTH, 0.036,
			"松弛时也不能被拉长/缩短（32 轮实测 +0.53%）")


## 松得越厉害，垂得越多（球几乎贴到锚点时是个大圈）
func test_the_more_slack_the_deeper_it_hangs() -> void:
	var small_ball := ANCHOR + Vector3(0, -1.8, 0)
	var big_ball := ANCHOR + Vector3(0, -0.7, 0)
	var small := _make(small_ball)
	var big := _make(big_ball)
	_run(small, small_ball, 240)
	_run(big, big_ball, 240)
	assert_lt(_bend(small, small_ball), _bend(big, big_ball),
			"球离锚点越近（越松），绳子垂得越厉害（实测 0.30m vs 0.85m）")


## 两端每帧都是外部给的权威位置：球被推动/被约束拉回时，绳子两端必须立刻跟上
func test_both_ends_are_pinned_to_the_given_positions() -> void:
	var ball := ANCHOR + Vector3(0, -1.8, 0)
	var sim := _make(ball)
	for i in 60:
		# 中途把球挪一下，两端也必须逐帧跟着给的位置走
		if i == 30:
			ball = ANCHOR + Vector3(0.5, -1.9, 0.2)
		sim.step(ANCHOR, ball, DT, GRAVITY, 2.0, ITERATIONS)
		assert_almost_eq(sim.points[0].distance_to(ANCHOR), 0.0, 0.0001)
		assert_almost_eq(sim.points[SEGMENTS].distance_to(ball), 0.0, 0.0001)


## 绷直时"直接钉成直线"（v0.2.70，钩索用）：这条是给 PBD 残差收尾的——
## 两端距离 = 绳长时几何上只能是一条直线，让 `step()` 去解反而会留下一点波浪
## （实测 6.9m、32 轮：总长 +0.37%、靠下几段鼓出 10cm，第一人称里看是个锥子）。
func test_set_straight_puts_the_points_exactly_on_the_line() -> void:
	var ball := ANCHOR + Vector3(0.4, -ROPE_LENGTH * 0.99, 0)
	var sim := _make(ball)
	# 先跑出一个歪的形状，再钉回直线
	_run(sim, ANCHOR + Vector3(0.5, -1.9, 0.2), 60)
	sim.set_straight(ANCHOR, ball)
	assert_almost_eq(_bend(sim, ball), 0.0, 0.000001, "钉成直线后不该有任何偏离")
	# 点是沿着**给的两端**等距排开的（这里两端距离是 0.99 倍绳长，间距也因此是 0.99 倍）
	var span := ANCHOR.distance_to(ball)
	for i in SEGMENTS + 1:
		assert_almost_eq(sim.points[i].distance_to(ANCHOR), span / SEGMENTS * float(i),
			0.000001, "第 %d 个点应在直线上等距排开" % i)
		assert_almost_eq(sim.points[i].distance_to(sim._previous[i]), 0.0, 0.000001,
			"上一帧位置也要一起写，否则下一帧会抖")
	# 钉直之后回到松弛：形状还能正常算（不是被锁死）
	_run(sim, ANCHOR + Vector3(0, -1.6, 0), 240)
	assert_gt(_bend(sim, ANCHOR + Vector3(0, -1.6, 0)), 0.1, "钉直之后仍能正常松弛")


## 退化：球正好落在锚点上（绳长全变成余量）。不许出现 NaN/无穷，长度也要有限。
func test_ball_exactly_on_the_anchor_does_not_produce_nan() -> void:
	var sim := _make(ANCHOR)
	_run(sim, ANCHOR, 240)
	var finite := true
	for point in sim.points:
		finite = finite and point.is_finite()
	assert_true(finite, "两端重合时也不该产生 NaN")
	assert_true(is_finite(sim.total_length()), "总长也不能是 NaN/无穷")


## 段数是纯视觉旋钮：换成多少段，松弛后的总长都还得是绳长
func test_segment_count_does_not_change_the_length_invariant() -> void:
	for segments in [8, 12, 24]:
		var ball := ANCHOR + Vector3(0, -1.8, 0)
		var sim := _make(ball, segments)
		_run(sim, ball, 240)
		assert_almost_eq(sim.total_length(), ROPE_LENGTH, 0.05,
				"%d 段时松弛后的总长仍应 ≈ 绳长" % segments)

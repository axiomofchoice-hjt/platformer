class_name Crosshair
extends Control

## 屏幕中心十字准星（第一人称瞄准点）。
##
## 关卡主色是接近纯白的 #F2F2F2，浅色准星会直接看不见，所以准星本体用近黑色，
## 外面再套一圈白色描边：白色墙面靠本体显形，深蓝立柱/橙色平台靠描边显形。
##
## 尺寸按 720p（项目设计分辨率）设计，再按视口高度等比缩放，
## 免得高分屏上小到看不见、小窗口下又糊成一坨。

const REFERENCE_HEIGHT := 720.0
const MIN_SCALE := 0.75
const MAX_SCALE := 2.0

@export var color := Color(0.12, 0.12, 0.12, 0.9)
@export var outline_color := Color(1.0, 1.0, 1.0, 0.8)
## 中心留空半径：瞄准点本身不能被准星盖住
@export var gap := 3.0
@export var arm_length := 7.0
@export var thickness := 2.0
@export var outline_width := 1.5


func _ready() -> void:
	# 准星只是画面，绝不能吃鼠标事件（否则以后加 UI 会莫名其妙点不动）
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 兜底铺满视口：中心的像素位置取决于自身尺寸，尺寸不对准星就不在视线正中
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## 视口中心，也就是视线正中的像素坐标
func center() -> Vector2:
	return size * 0.5


## 四条线段端点（本地坐标），顺序：左、右、上、下
func arm_segments() -> Array[PackedVector2Array]:
	var s := ui_scale()
	var inner := gap * s
	var outer := (gap + arm_length) * s
	var c := center()
	return [
		PackedVector2Array([Vector2(c.x - outer, c.y), Vector2(c.x - inner, c.y)]),
		PackedVector2Array([Vector2(c.x + inner, c.y), Vector2(c.x + outer, c.y)]),
		PackedVector2Array([Vector2(c.x, c.y - outer), Vector2(c.x, c.y - inner)]),
		PackedVector2Array([Vector2(c.x, c.y + inner), Vector2(c.x, c.y + outer)]),
	]


## 相对设计分辨率的缩放系数
func ui_scale() -> float:
	return clampf(size.y / REFERENCE_HEIGHT, MIN_SCALE, MAX_SCALE)


func _draw() -> void:
	var s := ui_scale()
	var line_width := thickness * s
	var outline_line_width := line_width + outline_width * s * 2.0
	var segments := arm_segments()
	# 先画完所有描边再画本体，否则后画的描边会啃掉先画的那条臂
	for segment in segments:
		draw_line(segment[0], segment[1], outline_color, outline_line_width, true)
	for segment in segments:
		draw_line(segment[0], segment[1], color, line_width, true)

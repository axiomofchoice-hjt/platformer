class_name UnderwaterEffect
extends CanvasLayer

## 水下渲染（v0.2.90，用户要求「做水下渲染」；v0.2.92 按反馈关闭屏幕折射）。
##
## 相机（`get_viewport().get_camera_3d()`）进入任意一个 `Water` 的水面以下、并且在池子
## XZ 范围内时：
##   ① 打开 `Underwater` 全屏层（CanvasLayer 0，位于 HUD 准星 layer 1 之下、失败层 20 /
##      暂停菜单 30 之下），用 `underwater_overlay.gdshader` 做青蓝吸收 + 焦散亮斑 + 暗角；
##      屏幕折射（`wobble`）v0.2.92 起默认 **0.0**，用户连续反馈「水里视角扭曲太大了」
##      「还是晃」——只保留颜色/雾，不再整屏晃；
##   ② 把当前 `WorldEnvironment` 的雾打开、调成青蓝色、加大密度——这样**距离越远越蓝**，
##      水底/池壁随深度变暗，而不是整屏盖一块半透明蓝色。
##
## 只在水面上下切换的那一帧改 Environment（不在每帧重写属性）；退出水面时逐项恢复原值。
## 它自己不做游泳/浮力，也不改相机：相机仍然由 `player_controller` 控制。
##
## 本关用法见 `chamber_01._build_underwater()`：跳进 3m 深的池子后相机就在水下；沿北壁
## `PoolLadder` 爬回池沿、或贴住池壁按方向键爬出水面，都会让覆盖层关闭并恢复雾。

## CanvasLayer 0：在 3D 之上、HUD（准星 layer 1）之下。
const LAYER := 0
const OVERLAY_NAME := "Tint"

## 雾色/密度：密度 0.16 时 5m 外约剩 45%，10m 外约 20%（exp(-0.16·d)）。池子只有 3m 深，
## 密度再高会连北壁的爬梯都糊掉；这个值让远处往青蓝里沉、近处仍看得清池壁和水面。
const FOG_COLOR := Color(0.060, 0.320, 0.400)
const FOG_DENSITY := 0.16
const FOG_DEPTH_END := 30.0

## 要保存/恢复的 Environment 属性。只碰雾：天空、太阳、环境光都留给原场景。
const FOG_PROPERTIES: Array[StringName] = [
	&"fog_enabled",
	&"fog_mode",
	&"fog_light_color",
	&"fog_light_energy",
	&"fog_sun_scatter",
	&"fog_density",
	&"fog_aerial_perspective",
	&"fog_sky_affect",
	&"fog_height",
	&"fog_height_density",
	&"fog_depth_curve",
	&"fog_depth_begin",
	&"fog_depth_end",
]

const OVERLAY_SHADER := preload("res://scripts/shaders/underwater_overlay.gdshader")

## 关卡在 add_child 之前设置。为空时按 Water.GROUP 找第一个 Water。
@export var water: Water
## 关卡在 add_child 之前设置。为空时去父节点下找名为 WorldEnvironment 的节点。
@export var world_environment: WorldEnvironment

var _overlay: ColorRect
var _active := false
var _env: Environment
var _env_state: Dictionary[StringName, Variant] = {}
var _env_captured := false


func _ready() -> void:
	layer = LAYER
	_build_overlay()
	if water == null:
		var waters := get_tree().get_nodes_in_group(Water.GROUP)
		if not waters.is_empty():
			water = waters[0] as Water
	if world_environment == null and get_parent() != null:
		world_environment = get_parent().get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_environment != null:
		_env = world_environment.environment


func _process(_delta: float) -> void:
	if water == null or not is_instance_valid(water):
		return
	var camera := get_viewport().get_camera_3d()
	_set_active(camera != null and water.is_underwater(camera.global_position))


func _exit_tree() -> void:
	if _active:
		_restore_environment()
		_active = false


## 当前是否已经打开水下效果（用例读）。
func is_active() -> bool:
	return _active


## 全屏覆盖层（用例检查可见性 / shader）。
func overlay() -> ColorRect:
	return _overlay


## 被改写的 Environment（用例检查雾是否恢复）。
func environment() -> Environment:
	return _env


func _build_overlay() -> void:
	_overlay = ColorRect.new()
	_overlay.name = OVERLAY_NAME
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = OVERLAY_SHADER
	_overlay.material = mat
	_overlay.visible = false
	add_child(_overlay)


func _set_active(active: bool) -> void:
	if _active == active:
		return
	_active = active
	if _overlay != null:
		_overlay.visible = active
	if active:
		_apply_underwater_environment()
	else:
		_restore_environment()


func _apply_underwater_environment() -> void:
	if _env == null or not is_instance_valid(_env):
		return
	if not _env_captured:
		for property in FOG_PROPERTIES:
			_env_state[property] = _env.get(property)
		_env_captured = true

	_env.fog_enabled = true
	_env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	_env.fog_light_color = FOG_COLOR
	_env.fog_light_energy = 1.0
	_env.fog_sun_scatter = 0.0
	_env.fog_density = FOG_DENSITY
	_env.fog_aerial_perspective = 0.0
	_env.fog_sky_affect = 1.0
	_env.fog_height = 0.0
	_env.fog_height_density = 0.0
	_env.fog_depth_curve = 1.0
	_env.fog_depth_begin = 0.0
	_env.fog_depth_end = FOG_DEPTH_END


func _restore_environment() -> void:
	if _env == null or not is_instance_valid(_env) or not _env_captured:
		return
	for property in FOG_PROPERTIES:
		if _env_state.has(property):
			_env.set(property, _env_state[property])
	_env_captured = false
	_env_state.clear()

class_name BounceBlock
extends StaticBody3D

## 弹跳方块：玩家或其他物体碰到后，沿碰撞面法线以 bounce_factor（默认 95%）的速率反弹。
##
## - CharacterBody3D（玩家）：物理材质对 move_and_slide 无效，由 player_controller.gd
##   在碰撞后取入射速度调用 reflect_velocity() 处理。
## - RigidBody3D 等其他物理体：交给引擎，按 physics_material_override 的恢复系数处理。
##   **刚体自身的恢复系数必须是 0**（球的材质就是 0，弹性由这里提供），因为 Godot 把双方的
##   恢复系数**相加**再夹到 1：两边都写非零值会叠到 1.0 变成完全弹性，物体在方块上永远弹不停
##   （v0.2.29 修的 bug——球自带 0.5 + 方块 0.95 = 1.45 → 1.0）。
##   白盒表面那一侧用的是 chamber_01.gd 的 TERRAIN_BOUNCE。
##
## 谁是弹跳方块由 `is BounceBlock` 判定（v0.2.31 删掉了没人查询的 "bounce_block" 组）。

@export_range(0.0, 1.0, 0.01) var bounce_factor := 0.95

## 入射法向速率低于此值时不反弹，按普通地面处理。
## 玩家站在方块上时每帧都会有一个 g*dt(≈0.53m/s) 的法向速度，没有这个阈值会被
## 反复微弹（约 4mm 抖动）且永远无法静止。
@export var min_bounce_speed := 1.0


func _ready() -> void:
	var material := PhysicsMaterial.new()
	material.bounce = bounce_factor
	material.friction = 1.0
	physics_material_override = material


## 纯函数：把入射速度 v 沿单位法线 normal 以恢复系数 bounce_factor 反弹。
## 法向分量反向并保留 bounce_factor 的速率，切向分量不变——
## 因此在方块顶面横着走不会被减速，只有真正砸下去才会被弹起。
func reflect_velocity(v: Vector3, normal: Vector3) -> Vector3:
	var n := normal.normalized()
	return v - (1.0 + bounce_factor) * v.dot(n) * n


## 入射法向速率是否够大而需要反弹（低于 min_bounce_speed 视为普通地面）
func should_bounce(v: Vector3, normal: Vector3) -> bool:
	return -v.dot(normal.normalized()) >= min_bounce_speed

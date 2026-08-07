extends Node3D

signal level_complete

@onready var player: CharacterBody3D = $Player
@onready var spawn_point: Vector3 = $Player.global_position


func _ready() -> void:
	$GoalZone.body_entered.connect(_on_goal_entered)
	$KillZone.body_entered.connect(_on_kill_entered)


func _on_goal_entered(body: Node3D) -> void:
	if body == player:
		level_complete.emit()
		print("LEVEL COMPLETE")


func _on_kill_entered(body: Node3D) -> void:
	if body == player:
		_respawn()


func _respawn() -> void:
	player.global_position = spawn_point
	player.velocity = Vector3.ZERO
	print("respawn at ", spawn_point)

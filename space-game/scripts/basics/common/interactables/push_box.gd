class_name PushableBox
extends interactable

@onready var box_root: Node2D = get_parent()
@onready var box_body: CharacterBody2D = $"../CharacterBody2D"

var spawn_position: Vector2
var is_tethered: bool = false
var player_ref: CharacterBody2D = null
var lock_axis: Vector2 = Vector2.ZERO

func _ready() -> void:
	spawn_position = box_root.global_position

func when_interacted() -> void:
	if is_tethered:
		untether()
	else:
		_tether()

func _tether() -> void:
	var player = get_tree().get_first_node_in_group("player")
	if not player or player.tethered_box != null:
		return
		
	player_ref = player
	is_tethered = true
	
	var diff = box_root.global_position - player_ref.global_position
	if abs(diff.x) > abs(diff.y):
		lock_axis = Vector2(sign(diff.x), 0)
	else:
		lock_axis = Vector2(0, sign(diff.y))
		
	player_ref.tethered_box = self
	player_ref.last_facing_direction = lock_axis

func untether() -> void:
	if player_ref and player_ref.tethered_box == self:
		player_ref.tethered_box = null
	is_tethered = false
	player_ref = null
	lock_axis = Vector2.ZERO

func try_move(motion: Vector2) -> Vector2:
	var start_pos = box_body.global_position
	box_body.move_and_collide(motion)
	var actual_move = box_body.global_position - start_pos
	
	box_root.global_position = box_body.global_position
	box_body.position = Vector2.ZERO
	
	return actual_move

func return_to_spawn() -> void:
	untether()
	box_root.global_position = spawn_position
	box_body.position = Vector2.ZERO

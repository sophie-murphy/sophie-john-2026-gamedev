class_name PushableBox
extends interactable

@onready var box_body: CharacterBody2D = $CharacterBody2D

var spawn_position: Vector2
var player_ref: CharacterBody2D = null
var lock_axis: Vector2 = Vector2.ZERO

func _ready() -> void:
	super._ready()
	spawn_position = global_position

func when_interacted() -> void:
	#player_ref is only set while tethered, so it doubles as the tether state
	print(self, "  :  was interacted ")
	if player_ref:
		untether()
		return

	var player = get_tree().get_first_node_in_group("player")
	if not player or player.tethered_box != null:
		return

	player_ref = player
	box_body.add_collision_exception_with(player_ref)
	player_ref.add_collision_exception_with(box_body)

	#this locks pushing to whichever axis the player is mostly on relative to the box
	var diff = global_position - player_ref.global_position
	lock_axis = Vector2(sign(diff.x), 0) if abs(diff.x) > abs(diff.y) else Vector2(0, sign(diff.y))

	player_ref.tethered_box = self
	player_ref.last_facing_direction = lock_axis

func untether() -> void:
	if is_instance_valid(player_ref):
		box_body.remove_collision_exception_with(player_ref)
		player_ref.remove_collision_exception_with(box_body)
		if player_ref.tethered_box == self:
			player_ref.tethered_box = null
	player_ref = null
	lock_axis = Vector2.ZERO

func get_max_move_distance(motion: Vector2) -> float:
	var length := motion.length()
	if is_zero_approx(length):
		return 0.0
	var collision := box_body.move_and_collide(motion, true)
	if collision == null:
		return length
	return clampf(collision.get_travel().dot(motion / length), 0.0, length)

func move_by(motion: Vector2) -> void:
	global_position += motion
	box_body.position = Vector2.ZERO

func return_to_spawn() -> void:
	untether()
	global_position = spawn_position
	box_body.position = Vector2.ZERO

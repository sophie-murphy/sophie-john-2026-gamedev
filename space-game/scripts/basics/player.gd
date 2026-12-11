extends CharacterBody2D

@export_category("Movement Speeds")
@export var walk_speed: float = 120
@export var sprint_speed: float = 400
@export var slow_walk_speed: float = 80.0

@export_category("Mechanic Settings")
@export var interact_distance: float = 20

@export_category("Stamina Settings")
@export var max_stamina: float = 100
@export var sprint_drain_rate: float = 30
@export var stamina_regen_rate: float = 1000000
@export var stamina_regen_delay: float = 0

var current_stamina: float
var time_since_stamina_drain: float = 0.0
var last_facing_direction: Vector2 = Vector2.DOWN
var tethered_box: PushableBox = null

@onready var sprite: AnimatedSprite2D = $Sprite
@onready var interact_area: Area2D = $InteractionArea
@onready var interact_shape: CollisionShape2D = $InteractionArea/CollisionShape2D

func _ready() -> void:
	current_stamina = max_stamina
	add_to_group("player")
	_update_animation(false)

func handle_interact() -> void:
	interact_shape.position = last_facing_direction * interact_distance
	
	#the shape needs two physics frames to update its overlaps after being moved
	await get_tree().physics_frame
	await get_tree().physics_frame
	
	for area in interact_area.get_overlapping_areas():
		var target := area.get_parent()
		if target is interactable:
			target.when_interacted()

#func _unhandled_input(event) -> void:
	#if event is InputEventMouseButton and event.pressed:
		#if event.button_index == MOUSE_BUTTON_LEFT:
			#print("SPAWNING!")
			#ItemMaster.spawn(self.get_parent(), get_global_mouse_position(), "iron_ore", 1)

func _physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("interact"):
		if tethered_box:
			tethered_box.untether()
		else:
			handle_interact()

	var input_dir := Input.get_vector("left", "right", "up", "down")
	var is_moving := input_dir != Vector2.ZERO
	var is_slow_walking := Input.is_action_pressed("slow_walk")
	#sprinting is blocked while slow walking or holding a box
	var is_sprinting := is_moving and not is_slow_walking and tethered_box == null and Input.is_action_pressed("sprint") and current_stamina > 0.0

	#this drains stamina while sprinting, and only regens once the delay has passed without sprinting
	if is_sprinting:
		current_stamina = maxf(0.0, current_stamina - sprint_drain_rate * delta)
		time_since_stamina_drain = 0.0
	else:
		time_since_stamina_drain += delta
		if time_since_stamina_drain >= stamina_regen_delay:
			current_stamina = minf(max_stamina, current_stamina + stamina_regen_rate * delta)

	var move_speed := slow_walk_speed if is_slow_walking else (sprint_speed if is_sprinting else walk_speed)

	#while tethered, the player is locked to the box: push/pull along the lock axis, strafe across it
	if tethered_box:
		velocity = Vector2.ZERO
		var axis: Vector2 = tethered_box.lock_axis
		var push_amount := input_dir.dot(axis)
		var strafe_amount := input_dir.dot(axis.orthogonal())
		var is_pushing := absf(push_amount) >= 0.1
		var is_strafing := absf(strafe_amount) >= 0.1
		last_facing_direction = axis

		var moved := false
		if is_strafing and _move_with_box(axis.orthogonal() * strafe_amount * move_speed * delta):
			moved = true
		if is_pushing and tethered_box and _move_with_box(axis * push_amount * move_speed * delta):
			moved = true

		_update_animation(moved)
		return

	if is_moving:
		last_facing_direction = input_dir.normalized()
		velocity = input_dir * move_speed
	else:
		velocity = velocity.move_toward(Vector2.ZERO, walk_speed * 10 * delta)

	move_and_slide()
	_update_animation(is_moving)

#tests how far both the player and box can move, then moves both by whichever distance is shorter
func _move_with_box(motion: Vector2) -> bool:
	var length := motion.length()
	if is_zero_approx(length):
		return false

	var player_dist := _get_max_move_distance(motion)
	var box_dist := tethered_box.get_max_move_distance(motion)
	var final_dist := minf(player_dist, box_dist)

	if final_dist <= 0.001:
		return false

	var final_motion := (motion / length) * final_dist
	global_position += final_motion
	tethered_box.move_by(final_motion)
	return true

func _get_max_move_distance(motion: Vector2) -> float:
	var length := motion.length()
	if is_zero_approx(length):
		return 0.0
	var collision := move_and_collide(motion, true)
	if collision == null:
		return length
	return clampf(collision.get_travel().dot(motion / length), 0.0, length)

func _update_animation(is_moving: bool) -> void:
	#this picks the animation from the facing direction, ties (diagonals) go to up/down
	var anim: StringName = &"right" if last_facing_direction.x > 0 else &"left"
	if absf(last_facing_direction.y) >= absf(last_facing_direction.x):
		anim = &"down" if last_facing_direction.y > 0 else &"up"

	if is_moving:
		sprite.play(anim)
	else:
		sprite.animation = anim
		sprite.stop()

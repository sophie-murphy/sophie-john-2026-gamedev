extends CharacterBody2D

@export_category("Movement Speeds")
@export var walk_speed: float = 120
@export var sprint_speed: float = 400
@export var push_speed: float = 80.0

@export_category("Mechanic Settings")
@export var interact_distance: float = 20

@export_category("Stamina Settings")
@export var max_stamina: float = 100
@export var sprint_drain_rate: float = 30
@export var stamina_regen_rate: float = 10
@export var stamina_regen_delay: float = 1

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

	#while tethered, the player can only move along the box's lock axis and always faces the box
	if tethered_box:
		var axis: Vector2 = tethered_box.lock_axis
		var move_amount := input_dir.dot(axis)
		var is_pushing := absf(move_amount) >= 0.1
		last_facing_direction = axis
		
		if is_pushing:
			var desired_motion := axis * signf(move_amount) * push_speed * delta
			if move_amount > 0:
				#pushing: only let the box move as far as the player can follow
				var box_start_position := tethered_box.global_position
				var box_motion := tethered_box.try_move(desired_motion)
				var player_start_position := global_position
				move_and_collide(box_motion)
				var player_motion := global_position - player_start_position
				if not player_motion.is_equal_approx(box_motion):
					tethered_box.global_position = box_start_position + player_motion
			else:
				#pulling: the player moves first, then the box follows by however far the player actually went
				var start_pos := global_position
				move_and_collide(desired_motion)
				tethered_box.try_move(global_position - start_pos)
		
		_update_animation(is_pushing)
		return

	var is_moving := input_dir != Vector2.ZERO
	var is_sprinting := is_moving and Input.is_action_pressed("sprint") and current_stamina > 0.0

	if is_moving:
		last_facing_direction = input_dir.normalized()

	#this drains stamina while sprinting, and only regens once the delay has passed without sprinting
	if is_sprinting:
		current_stamina = maxf(0.0, current_stamina - sprint_drain_rate * delta)
		time_since_stamina_drain = 0.0
	else:
		time_since_stamina_drain += delta
		if time_since_stamina_drain >= stamina_regen_delay:
			current_stamina = minf(max_stamina, current_stamina + stamina_regen_rate * delta)

	if is_moving:
		velocity = input_dir * (sprint_speed if is_sprinting else walk_speed)
	else:
		velocity = velocity.move_toward(Vector2.ZERO, walk_speed * 10 * delta)

	move_and_slide()
	_update_animation(is_moving)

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

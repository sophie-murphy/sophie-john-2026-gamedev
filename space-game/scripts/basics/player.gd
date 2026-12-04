extends CharacterBody2D

@export_category("Movement Speeds")
@export var walk_speed: float = 120
@export var sprint_speed: float = 400
@export var dash_speed: float = 600
@export var push_speed: float = 80.0

@export_category("Mechanic Settings")
@export var tap_threshold: float = 0.25
@export var dash_duration: float = 0.15
@export var interact_distance: float = 20

@export_category("Stamina Settings")
@export var max_stamina: float = 100
@export var sprint_drain_rate: float = 30
@export var dash_cost: float = 50
@export var stamina_regen_rate: float = 10
@export var stamina_regen_delay: float = 1

var current_stamina: float
var time_since_stamina_drain: float = 0.0

var sprint_held_time: float = 0.0
var is_dashing: bool = false
var dash_direction: Vector2 = Vector2.ZERO
var last_facing_direction: Vector2 = Vector2.DOWN
var tethered_box: PushableBox = null

@onready var interact_area: Area2D = $InteractionArea
@onready var interact_shape: CollisionShape2D = $InteractionArea/CollisionShape2D

func _ready() -> void:
	current_stamina = max_stamina
	add_to_group("player")

func handle_interact() -> void:
	interact_shape.position = last_facing_direction * interact_distance
	
	await get_tree().physics_frame
	await get_tree().physics_frame
	
	var overlaps = interact_area.get_overlapping_areas()
	
	for area in overlaps:
		if area.has_method("when_interacted"):
			area.when_interacted()

func _unhandled_input(event) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			print("SPAWNING!")
			ItemMaster.spawn(self.get_parent(), get_global_mouse_position(), "iron_ore", 1)

func _physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("interact"):
		if tethered_box:
			tethered_box.untether()
		else:
			handle_interact()

	if tethered_box:
		_handle_tethered_movement(delta)
		return

	if is_dashing:
		velocity = dash_direction * dash_speed
		move_and_slide()
		return
		
	var input_dir := Input.get_vector("left", "right", "up", "down")
	var current_speed := walk_speed
	var drained_stamina_this_frame := false
	
	if input_dir != Vector2.ZERO:
		last_facing_direction = input_dir.normalized()
	
	if Input.is_action_just_pressed("sprint"):
		sprint_held_time = 0.0
		
	if Input.is_action_pressed("sprint"):
		sprint_held_time += delta
		if sprint_held_time >= tap_threshold and current_stamina > 0 and input_dir != Vector2.ZERO:
			current_speed = sprint_speed
			current_stamina = max(0.0, current_stamina - (sprint_drain_rate * delta))
			drained_stamina_this_frame = true
			
	if Input.is_action_just_released("sprint"):
		if sprint_held_time < tap_threshold and input_dir != Vector2.ZERO:
			if current_stamina >= dash_cost:
				_start_dash(input_dir)
				
	if not drained_stamina_this_frame:
		time_since_stamina_drain += delta
		if time_since_stamina_drain >= stamina_regen_delay:
			current_stamina = min(max_stamina, current_stamina + (stamina_regen_rate * delta))
	else:
		time_since_stamina_drain = 0.0
			
	if input_dir != Vector2.ZERO:
		velocity = input_dir * current_speed
	else:
		velocity = velocity.move_toward(Vector2.ZERO, walk_speed * 10 * delta)
		
	move_and_slide()

func _handle_tethered_movement(delta: float) -> void:
	var input_dir := Input.get_vector("left", "right", "up", "down")
	var axis: Vector2 = tethered_box.lock_axis
	
	last_facing_direction = axis
	
	var move_amount := input_dir.dot(axis)
	if abs(move_amount) < 0.1:
		return
		
	var desired_motion = axis * sign(move_amount) * push_speed * delta
	
	if move_amount > 0:
		var actual_move = tethered_box.try_move(desired_motion)
		move_and_collide(actual_move)
	else:
		var start_pos := global_position
		move_and_collide(desired_motion)
		var actual_move := global_position - start_pos
		tethered_box.try_move(actual_move)

func _start_dash(dir: Vector2) -> void:
	is_dashing = true
	dash_direction = dir
	
	current_stamina = max(0.0, current_stamina - dash_cost)
	time_since_stamina_drain = 0.0
	
	await get_tree().create_timer(dash_duration).timeout
	
	is_dashing = false

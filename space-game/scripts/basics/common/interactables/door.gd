class_name Door
extends Triggerable

signal opened
signal closed
signal unlocked
signal locked_attempt_failed

enum ActivationMode { INTERACT_ONLY, TRIGGERS_ONLY, INTERACT_OR_TRIGGERS, TRIGGERS_UNLOCK_THEN_INTERACT }

@export_category("Activation")
@export var activation_mode: ActivationMode = ActivationMode.INTERACT_OR_TRIGGERS
@export var starts_open: bool = false
@export var can_close: bool = true
@export var stay_open_once_opened: bool = false
@export var close_when_triggers_lost: bool = true
@export_range(0.0, 60.0, 0.1, "suffix:s") var auto_close_delay: float = 0.0

@export_category("Key Lock")
@export var is_locked: bool = false
@export var required_key_ids: Array[String] = []
@export var consume_keys: bool = false
@export var inventory_node: Node

@export_category("Movement & Hinge")
## Swing angle in degrees when opened (positive = clockwise, negative = counter-clockwise).
@export_range(-360.0, 360.0, 1.0, "suffix:deg") var open_rotation_offset: float = 90.0
## Optional slide offset (leave at (0, 0) for a pure hinged swing).
@export var open_position: Vector2 = Vector2.ZERO
@export var use_relative_offset: bool = true
@export_range(0.0, 10.0, 0.05, "suffix:s") var move_duration: float = 0.25
@export var transition_type: Tween.TransitionType = Tween.TRANS_SINE
@export var ease_type: Tween.EaseType = Tween.EASE_OUT

@export_category("Collision & Audio")
@export var disable_collision_when_open: bool = false
@export var blocking_collision: CollisionShape2D
## Physics layers that can block the door (walls are ignored by body type).
@export_flags_2d_physics var obstruction_mask: int = 0xFFFFFFFF
@export var audio_player: AudioStreamPlayer2D
@export var open_sound: AudioStream
@export var close_sound: AudioStream
@export var unlock_sound: AudioStream
@export var locked_sound: AudioStream

var custom_condition: Callable
var is_open: bool = false
var closed_position: Vector2
var closed_rotation: float

var _hinge_offset: Vector2 = Vector2.ZERO
var _progress: float = 0.0
var _auto_close_token: int = 0

var _blocking_body: PhysicsBody2D
var _local_shape_xform: Transform2D = Transform2D.IDENTITY
var _is_moving: bool = false
var _start_progress: float = 0.0
var _target_progress: float = 0.0
var _move_elapsed: float = 0.0
var _active_duration: float = 0.0


func _ready() -> void:
	super._ready()
	closed_position = position
	closed_rotation = rotation_degrees

	if blocking_collision == null:
		blocking_collision = _find_blocking_collision()

	if blocking_collision:
		_blocking_body = blocking_collision.get_parent() as PhysicsBody2D
		_local_shape_xform = global_transform.affine_inverse() * blocking_collision.global_transform

	var pivot := get_node_or_null("pivot") as Node2D
	if pivot:
		_hinge_offset = pivot.position
	else:
		push_warning("Door '%s': No Node2D child named 'pivot' found; pivoting around origin." % name)

	if starts_open:
		_set_open_state(true, true)


# ==============================================================================
# Interaction & Public API
# ==============================================================================

func when_interacted() -> void:
	if activation_mode == ActivationMode.TRIGGERS_ONLY:
		_handle_locked_feedback()
		return
	if is_open:
		if can_close and not stay_open_once_opened:
			_set_open_state(false)
		return
	if custom_condition.is_valid() and not custom_condition.call():
		_handle_locked_feedback()
		return
	if activation_mode == ActivationMode.TRIGGERS_UNLOCK_THEN_INTERACT and is_locked:
		if not triggers_satisfied:
			_handle_locked_feedback()
			return
		unlock()

	if not is_locked or _try_unlock_with_inventory():
		_set_open_state(true)
	else:
		_handle_locked_feedback()


# Internal state change. Activation should come through when_interacted() or a registered trigger.
func _set_open_state(should_open: bool, instant: bool = false) -> void:
	if should_open:
		if is_open and not instant:
			return
		is_open = true
		_auto_close_token += 1
		if disable_collision_when_open and blocking_collision:
			blocking_collision.set_deferred("disabled", true)

		_animate_to(1.0, instant)
		if not instant:
			_play_sound(open_sound)
			opened.emit()

		#this closes the door after the delay, unless it was opened/closed again in the meantime (token changed)
		if auto_close_delay > 0.0 and can_close and not stay_open_once_opened:
			var token := _auto_close_token
			await get_tree().create_timer(auto_close_delay).timeout
			if is_inside_tree() and token == _auto_close_token and is_open:
				_set_open_state(false)
		return

	if (not is_open or stay_open_once_opened) and not instant:
		return
	is_open = false
	_auto_close_token += 1
	if disable_collision_when_open and blocking_collision:
		blocking_collision.set_deferred("disabled", false)

	_animate_to(0.0, instant)
	if not instant:
		_play_sound(close_sound)
		closed.emit()


func unlock() -> void:
	if is_locked:
		is_locked = false
		_play_sound(unlock_sound)
		unlocked.emit()


func lock(auto_close: bool = false) -> void:
	is_locked = true
	if auto_close and is_open:
		_set_open_state(false)


# ==============================================================================
# Triggers (overrides from Triggerable)
# ==============================================================================

func _on_triggers_satisfied() -> void:
	match activation_mode:
		ActivationMode.TRIGGERS_UNLOCK_THEN_INTERACT:
			unlock()
		ActivationMode.TRIGGERS_ONLY, ActivationMode.INTERACT_OR_TRIGGERS:
			if custom_condition.is_valid() and not custom_condition.call():
				return
			unlock()
			_set_open_state(true)


func _on_triggers_unsatisfied() -> void:
	var triggers_drive_door := activation_mode == ActivationMode.TRIGGERS_ONLY or activation_mode == ActivationMode.INTERACT_OR_TRIGGERS
	if triggers_drive_door and close_when_triggers_lost and can_close:
		_set_open_state(false)


# ==============================================================================
# Hinge Rotation & Animation
# ==============================================================================

func _animate_to(target_progress: float, instant: bool) -> void:
	if instant or move_duration <= 0.0 or is_equal_approx(_progress, target_progress):
		_is_moving = false
		_apply_progress(target_progress)
		return

	_start_progress = _progress
	_target_progress = target_progress
	_move_elapsed = 0.0
	_active_duration = move_duration * absf(target_progress - _progress)
	_is_moving = true


func _physics_process(delta: float) -> void:
	if not _is_moving:
		return

	var next_elapsed := minf(_move_elapsed + delta, _active_duration)
	var next_progress := _eased_progress(next_elapsed)

	if not _is_blocked_at(next_progress):
		_move_elapsed = next_elapsed
		_apply_progress(next_progress)
		if _move_elapsed >= _active_duration:
			_is_moving = false
		return

	# Binary search finds the furthest unblocked spot so the door stops flush without leaving a gap
	var lo := _move_elapsed
	var hi := next_elapsed
	for _i in 4:
		var mid := (lo + hi) * 0.5
		if _is_blocked_at(_eased_progress(mid)):
			hi = mid
		else:
			lo = mid

	if lo > _move_elapsed:
		_move_elapsed = lo
		_apply_progress(_eased_progress(lo))


func _eased_progress(elapsed: float) -> float:
	if _active_duration <= 0.0 or elapsed >= _active_duration:
		return _target_progress
	return Tween.interpolate_value(
		_start_progress,
		_target_progress - _start_progress,
		elapsed,
		_active_duration,
		transition_type,
		ease_type
	)


func _compute_door_pose(t: float) -> Dictionary:
	var target_rot := closed_rotation + open_rotation_offset * t
	var slide := (open_position if use_relative_offset else open_position - closed_position) * t
	var hinge_anchor := closed_position + _hinge_offset.rotated(deg_to_rad(closed_rotation)) + slide
	return {
		"rot": target_rot,
		"pos": hinge_anchor - _hinge_offset.rotated(deg_to_rad(target_rot)),
	}


func _apply_progress(t: float) -> void:
	_progress = t
	var pose := _compute_door_pose(t)
	rotation_degrees = pose["rot"]
	position = pose["pos"]


func _is_blocked_at(t: float) -> bool:
	if blocking_collision == null or blocking_collision.shape == null:
		return false
	if disable_collision_when_open and is_open:
		return false

	var pose := _compute_door_pose(t)
	var parent_xform := global_transform * transform.affine_inverse()
	var candidate_door_xform := Transform2D(deg_to_rad(pose["rot"]), scale, skew, pose["pos"])

	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = blocking_collision.shape
	query.transform = parent_xform * candidate_door_xform * _local_shape_xform
	query.collision_mask = obstruction_mask
	if _blocking_body:
		query.exclude = [_blocking_body.get_rid()]

	var hits := get_world_2d().direct_space_state.intersect_shape(query)
	for hit in hits:
		var collider: Object = hit.get("collider")
		if collider is CharacterBody2D or collider is RigidBody2D:
			return true
	return false


# ==============================================================================
# Keys & Helpers
# ==============================================================================

func _try_unlock_with_inventory() -> bool:
	#this counts how many of each key the door needs (falls back to the door's own id)
	var needed: Dictionary = {}
	for key_id: String in (required_key_ids if not required_key_ids.is_empty() else [id]):
		if not key_id.is_empty():
			needed[key_id] = needed.get(key_id, 0) + 1
	if needed.is_empty():
		return false

	var inv: Node = inventory_node if inventory_node else get_node_or_null("/root/Inventory")
	if inv == null:
		push_error("Door '%s': Could not find Inventory node or Autoload." % name)
		return false

	for key_id: String in needed:
		if not inv.has_item(key_id, needed[key_id]):
			return false
	if consume_keys:
		for key_id: String in needed:
			inv.remove_item(key_id, needed[key_id])

	unlock()
	return true


func _handle_locked_feedback() -> void:
	_play_sound(locked_sound)
	locked_attempt_failed.emit()
	if interaction_database.has(id):
		super.when_interacted()


func _play_sound(stream: AudioStream) -> void:
	if audio_player and stream:
		audio_player.stream = stream
		audio_player.play()


func _find_blocking_collision() -> CollisionShape2D:
	for body in get_children().filter(func(c: Node) -> bool: return c is PhysicsBody2D):
		for sub in body.get_children():
			if sub is CollisionShape2D:
				return sub
	return null

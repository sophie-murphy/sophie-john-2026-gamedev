class_name Door
extends interactable

signal opened
signal closed
signal unlocked
signal locked_attempt_failed

enum ActivationMode { INTERACT_ONLY, TRIGGERS_ONLY, INTERACT_OR_TRIGGERS, TRIGGERS_UNLOCK_THEN_INTERACT }
enum TriggerLogic { ALL, ANY, MINIMUM_COUNT }
enum HingeSide { LEFT, RIGHT, TOP, BOTTOM, CENTER, CUSTOM }

@export_category("Activation")
@export var activation_mode: ActivationMode = ActivationMode.INTERACT_ONLY
@export var starts_open: bool = false
@export var can_close: bool = true
@export var stay_open_once_opened: bool = false
@export_range(0.0, 60.0, 0.1, "suffix:s") var auto_close_delay: float = 0.0

@export_category("Key Lock")
@export var is_locked: bool = false
@export var required_key_ids: Array[String] = []
@export var consume_keys: bool = false
@export var inventory_node: Node

@export_category("External Triggers (Buttons, Levers, etc.)")
@export var trigger_nodes: Array[Node] = []
@export var trigger_logic: TriggerLogic = TriggerLogic.ALL
@export_range(1, 32, 1) var required_trigger_count: int = 1
@export var close_when_triggers_lost: bool = true
@export var activated_signal_name: StringName = &"activated"
@export var deactivated_signal_name: StringName = &"deactivated"
@export var toggled_signal_name: StringName = &"toggled"

@export_category("Movement & Hinge")
## Which side of the door acts as the swing pivot.
@export var hinge_side: HingeSide = HingeSide.LEFT
## Leave at (0, 0) to auto-detect from the door's CollisionShape2D or Sprite2D.
@export var door_size: Vector2 = Vector2.ZERO
## Local pivot offset from the door's origin when `hinge_side` is set to CUSTOM.
@export var custom_hinge_offset: Vector2 = Vector2.ZERO
## Swing angle in degrees when opened (positive = clockwise, negative = counter-clockwise).
@export_range(-360.0, 360.0, 1.0, "suffix:deg") var open_rotation_offset: float = 90.0
## Optional slide offset (leave at (0, 0) for a pure hinged swing).
@export var open_position: Vector2 = Vector2.ZERO
@export var use_relative_offset: bool = true
@export_range(0.0, 10.0, 0.05, "suffix:s") var move_duration: float = 0.25
@export var transition_type: Tween.TransitionType = Tween.TRANS_SINE
@export var ease_type: Tween.EaseType = Tween.EASE_OUT
@export var sync_tween_to_physics: bool = true

@export_category("Collision & Audio")
@export var disable_collision_when_open: bool = false
@export var blocking_collision: CollisionShape2D
@export var audio_player: AudioStreamPlayer2D
@export var open_sound: AudioStream
@export var close_sound: AudioStream
@export var unlock_sound: AudioStream
@export var locked_sound: AudioStream

var custom_condition: Callable
var is_open: bool = false
var closed_position: Vector2
var closed_rotation: float

var _hinge_offset: Vector2
var _progress: float = 0.0
var _move_tween: Tween
var _cached_inventory: Node
var _trigger_states: Dictionary = {}
var _active_trigger_count: int = 0
var _auto_close_token: int = 0


func _ready() -> void:
	super._ready()
	closed_position = position
	closed_rotation = rotation_degrees

	if blocking_collision == null:
		blocking_collision = _find_blocking_collision()

	_hinge_offset = _compute_hinge_offset()

	for node in trigger_nodes:
		register_trigger(node)

	if starts_open:
		open(true)


# ==============================================================================
# Interaction & Public API
# ==============================================================================

func when_interacted() -> void:
	if activation_mode == ActivationMode.TRIGGERS_ONLY:
		_handle_locked_feedback()
		return
	if is_open:
		if can_close and not stay_open_once_opened:
			close()
		return
	if custom_condition.is_valid() and not custom_condition.call():
		_handle_locked_feedback()
		return
	if activation_mode == ActivationMode.TRIGGERS_UNLOCK_THEN_INTERACT and is_locked:
		if not _are_triggers_satisfied():
			_handle_locked_feedback()
			return
		unlock(false)

	if not is_locked or _try_unlock_with_inventory():
		open()
	else:
		_handle_locked_feedback()


func open(instant: bool = false) -> void:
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
	if auto_close_delay > 0.0 and can_close and not stay_open_once_opened:
		_schedule_auto_close(_auto_close_token)


func close(instant: bool = false) -> void:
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


func toggle() -> void:
	if is_open:
		close()
	else:
		open()


func unlock(auto_open: bool = false) -> void:
	if is_locked:
		is_locked = false
		_play_sound(unlock_sound)
		unlocked.emit()
	if auto_open:
		open()


func lock(auto_close: bool = false) -> void:
	is_locked = true
	if auto_close and is_open:
		close()


func register_trigger(node: Node) -> void:
	if node == null or _trigger_states.has(node.get_instance_id()):
		return
	var tid := node.get_instance_id()
	_trigger_states[tid] = false

	if node.has_signal(activated_signal_name):
		_connect_ignoring_args(node, activated_signal_name, _set_trigger_state.bind(tid, true))
		if node.has_signal(deactivated_signal_name):
			_connect_ignoring_args(node, deactivated_signal_name, _set_trigger_state.bind(tid, false))
	elif node.has_signal(toggled_signal_name):
		node.connect(toggled_signal_name, func(active: bool) -> void: _set_trigger_state(tid, active))
	else:
		push_warning("Door '%s': Trigger '%s' lacks '%s' or '%s'." % [name, node.name, activated_signal_name, toggled_signal_name])


func set_external_trigger(trigger_id: Variant, is_active: bool) -> void:
	_trigger_states.get_or_add(trigger_id, false)
	_set_trigger_state(trigger_id, is_active)


# ==============================================================================
# Hinge Rotation & Animation
# ==============================================================================

func _compute_hinge_offset() -> Vector2:
	if hinge_side == HingeSide.CUSTOM:
		return custom_hinge_offset
	var rect := Rect2(-door_size * 0.5, door_size) if door_size != Vector2.ZERO else _detect_local_rect()
	var center := rect.get_center()
	match hinge_side:
		HingeSide.LEFT: return Vector2(rect.position.x, center.y)
		HingeSide.RIGHT: return Vector2(rect.end.x, center.y)
		HingeSide.TOP: return Vector2(center.x, rect.position.y)
		HingeSide.BOTTOM: return Vector2(center.x, rect.end.y)
		_: return Vector2.ZERO


func _detect_local_rect() -> Rect2:
	var node: Node2D = blocking_collision
	var rect := blocking_collision.shape.get_rect() if blocking_collision and blocking_collision.shape else Rect2()
	if rect == Rect2():
		for child in get_children():
			if child is Sprite2D:
				node = child
				rect = child.get_rect()
				break

	var xform := Transform2D.IDENTITY
	while node and node != self:
		xform = node.transform * xform
		node = node.get_parent() as Node2D
	return xform * rect


func _animate_to(target_progress: float, instant: bool) -> void:
	if _move_tween and _move_tween.is_running():
		_move_tween.kill()
	if instant or move_duration <= 0.0:
		_apply_progress(target_progress)
		return

	_move_tween = create_tween().set_trans(transition_type).set_ease(ease_type)
	if sync_tween_to_physics:
		_move_tween.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_move_tween.tween_method(_apply_progress, _progress, target_progress, move_duration)


func _apply_progress(t: float) -> void:
	_progress = t
	var target_rot := closed_rotation + open_rotation_offset * t
	var slide := (open_position if use_relative_offset else open_position - closed_position) * t
	var hinge_anchor := closed_position + _hinge_offset.rotated(deg_to_rad(closed_rotation)) + slide

	rotation_degrees = target_rot
	position = hinge_anchor - _hinge_offset.rotated(deg_to_rad(target_rot))


# ==============================================================================
# Triggers, Inventory & Helpers
# ==============================================================================

func _connect_ignoring_args(node: Node, sig_name: StringName, cb: Callable) -> void:
	for sig in node.get_signal_list():
		if sig["name"] == sig_name:
			var argc: int = (sig["args"] as Array).size()
			node.connect(sig_name, cb.unbind(argc) if argc > 0 else cb)
			return


func _set_trigger_state(trigger_id: Variant, is_active: bool) -> void:
	if _trigger_states.get(trigger_id, false) == is_active:
		return
	_trigger_states[trigger_id] = is_active
	_active_trigger_count += 1 if is_active else -1

	if activation_mode == ActivationMode.INTERACT_ONLY:
		return
	var satisfied := _are_triggers_satisfied()
	if activation_mode == ActivationMode.TRIGGERS_UNLOCK_THEN_INTERACT:
		if satisfied and is_locked:
			unlock(false)
		return

	if satisfied:
		if custom_condition.is_valid() and not custom_condition.call():
			return
		if is_locked:
			unlock(false)
		open()
	elif close_when_triggers_lost and can_close and not stay_open_once_opened:
		close()


func _are_triggers_satisfied() -> bool:
	var total := _trigger_states.size()
	if total == 0:
		return false
	match trigger_logic:
		TriggerLogic.ALL: return _active_trigger_count >= total
		TriggerLogic.ANY: return _active_trigger_count >= 1
		TriggerLogic.MINIMUM_COUNT: return _active_trigger_count >= clampi(required_trigger_count, 1, total)
	return false


func _try_unlock_with_inventory() -> bool:
	var counts: Dictionary = {}
	if required_key_ids.is_empty():
		if not id.is_empty():
			counts[id] = 1
	else:
		for key_id in required_key_ids:
			if not key_id.is_empty():
				counts[key_id] = counts.get(key_id, 0) + 1
	if counts.is_empty():
		return false

	var inv := _get_inventory()
	if inv == null:
		push_error("Door '%s': Could not find Inventory node or Autoload." % name)
		return false

	for key_id: String in counts:
		if not _inventory_has_amount(inv, key_id, counts[key_id]):
			return false
	if consume_keys:
		for key_id: String in counts:
			inv.remove_item(key_id, counts[key_id])

	unlock(false)
	return true


func _get_inventory() -> Node:
	if not is_instance_valid(_cached_inventory):
		_cached_inventory = inventory_node if inventory_node else get_node_or_null("/root/Inventory")
		if _cached_inventory == null:
			_cached_inventory = get_tree().get_first_node_in_group("inventory")
	return _cached_inventory


func _inventory_has_amount(inv: Node, key_id: String, needed: int) -> bool:
	if needed == 1 and inv.has_method("has_item"):
		return inv.has_item(key_id)
	var found := 0
	for entry in inv.items:
		if entry["id"] == key_id:
			found += int(entry["quantity"])
			if found >= needed:
				return true
	return false


func _schedule_auto_close(token: int) -> void:
	await get_tree().create_timer(auto_close_delay).timeout
	if is_inside_tree() and token == _auto_close_token and is_open and can_close and not stay_open_once_opened:
		close()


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
	if has_node("StaticBody2D/CollisionShape2D"):
		return $StaticBody2D/CollisionShape2D
	for child in get_children():
		if child is PhysicsBody2D:
			for sub in child.get_children():
				if sub is CollisionShape2D:
					return sub
	return null

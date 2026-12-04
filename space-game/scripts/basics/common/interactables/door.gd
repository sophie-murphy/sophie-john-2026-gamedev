class_name Door
extends interactable

## Emitted when the door finishes starting an open/close/unlock action.
signal opened
signal closed
signal unlocked
signal locked_attempt_failed

enum ActivationMode {
	## Player presses interact (checks keys if `is_locked` is true).
	INTERACT_ONLY,
	## Opens/closes automatically from linked `trigger_nodes` (buttons, levers, etc.).
	TRIGGERS_ONLY,
	## Either player interaction OR linked triggers can operate the door.
	INTERACT_OR_TRIGGERS,
	## Linked triggers unlock the door; player then opens/closes it with interact.
	TRIGGERS_UNLOCK_THEN_INTERACT,
}

enum TriggerLogic {
	## Every linked trigger must be active at the same time (e.g. 2 boxes on 2 buttons).
	ALL,
	## Any single active trigger satisfies the condition.
	ANY,
	## At least `required_trigger_count` linked triggers must be active.
	MINIMUM_COUNT,
}

@export_category("Activation")
## Controls how this door can be opened in the editor.
@export var activation_mode: ActivationMode = ActivationMode.INTERACT_ONLY
## If true, the door begins already moved to its open position.
@export var starts_open: bool = false
## Allows the door to be closed again after opening.
@export var can_close: bool = true
## Locks the door permanently open once opened the first time (great for puzzles/boss rooms).
@export var stay_open_once_opened: bool = false
## Automatically closes the door after this many seconds (0 = disabled).
@export_range(0.0, 60.0, 0.1, "suffix:s") var auto_close_delay: float = 0.0

@export_category("Key Lock")
## Requires keys from the player's inventory before opening via interaction.
@export var is_locked: bool = false
## Key item IDs required to unlock. Leave empty to fall back to the door's inherited `id`.
## Repeat an ID (e.g. ["iron_key", "iron_key"]) to require multiple of the same key.
@export var required_key_ids: Array[String] = []
## Removes the required keys from inventory upon unlocking.
@export var consume_keys: bool = false
## Optional direct reference to your Inventory node (otherwise checks Autoload/group).
@export var inventory_node: Node

@export_category("External Triggers (Buttons, Levers, etc.)")
## Drag any buttons, pressure plates, levers, or Area2Ds here in the Inspector.
@export var trigger_nodes: Array[Node] = []
## How multiple triggers combine to open/unlock this door.
@export var trigger_logic: TriggerLogic = TriggerLogic.ALL
## Used only when `trigger_logic` is set to MINIMUM_COUNT.
@export_range(1, 32, 1) var required_trigger_count: int = 1
## Closes the door if triggers stop being satisfied (e.g. box moves off a button).
@export var close_when_triggers_lost: bool = true
## Signal name emitted by trigger nodes when turned ON (supports 0-arg or any-arg signals).
@export var activated_signal_name: StringName = &"activated"
## Signal name emitted by trigger nodes when turned OFF.
@export var deactivated_signal_name: StringName = &"deactivated"
## Optional boolean signal name (e.g. `toggled(is_active: bool)`) checked if above aren't present.
@export var toggled_signal_name: StringName = &"toggled"

@export_category("Movement & Animation")
## Target position when opened. Offset from start if `use_relative_offset` is true,
## or exact local coordinates if false.
@export var open_position: Vector2 = Vector2(32, 0)
@export var use_relative_offset: bool = true
## Optional rotation offset in degrees when opened (0 = slide only, 90 = swing open).
@export_range(-360.0, 360.0, 1.0, "suffix:deg") var open_rotation_offset: float = 0.0
@export_range(0.0, 10.0, 0.05, "suffix:s") var move_duration: float = 0.25
@export var transition_type: Tween.TransitionType = Tween.TRANS_SINE
@export var ease_type: Tween.EaseType = Tween.EASE_OUT
## Keeps moving collision synced with CharacterBody2D physics steps.
@export var sync_tween_to_physics: bool = true

@export_category("Collision & Audio")
## False by default so the door's solid collision stays active after opening.
@export var disable_collision_when_open: bool = false
## Only used if `disable_collision_when_open` is true. Auto-detected if left empty.
@export var blocking_collision: CollisionShape2D
@export var audio_player: AudioStreamPlayer2D
@export var open_sound: AudioStream
@export var close_sound: AudioStream
@export var unlock_sound: AudioStream
@export var locked_sound: AudioStream

## Optional runtime hook for any custom condition: `func() -> bool`.
var custom_condition: Callable

var is_open: bool = false
var closed_position: Vector2
var closed_rotation: float

var _move_tween: Tween
var _cached_inventory: Node
var _trigger_states: Dictionary = {} # Variant (trigger ID) -> bool
var _active_trigger_count: int = 0
var _auto_close_token: int = 0


func _ready() -> void:
	super._ready()
	closed_position = position
	closed_rotation = rotation_degrees

	if disable_collision_when_open and blocking_collision == null:
		blocking_collision = _find_blocking_collision()

	_setup_triggers()

	if starts_open:
		open(true)


# ==============================================================================
# Player Interaction Entry Point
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

	if not is_locked:
		open()
		return

	if _try_unlock_with_inventory():
		open()
	else:
		_handle_locked_feedback()


# ==============================================================================
# Public API (Callable from Signals, Cutscenes, Quests, or Custom Scripts)
# ==============================================================================

func open(instant: bool = false) -> void:
	if is_open and not instant:
		return

	is_open = true
	_auto_close_token += 1

	if disable_collision_when_open and blocking_collision:
		blocking_collision.set_deferred("disabled", true)

	var target_pos: Vector2 = closed_position + open_position if use_relative_offset else open_position
	var target_rot: float = closed_rotation + open_rotation_offset
	_animate_to(target_pos, target_rot, instant)

	if not instant:
		_play_sound(open_sound)
		opened.emit()

	if auto_close_delay > 0.0 and can_close and not stay_open_once_opened:
		_schedule_auto_close(_auto_close_token)


func close(instant: bool = false) -> void:
	if not is_open and not instant:
		return
	if stay_open_once_opened and not instant:
		return

	is_open = false
	_auto_close_token += 1

	if disable_collision_when_open and blocking_collision:
		blocking_collision.set_deferred("disabled", false)

	_animate_to(closed_position, closed_rotation, instant)

	if not instant:
		_play_sound(close_sound)
		closed.emit()


func toggle() -> void:
	if is_open:
		if can_close and not stay_open_once_opened:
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


## Dynamically register a trigger node spawned at runtime (e.g. a boss or summoned switch).
func register_trigger(node: Node) -> void:
	if node == null:
		return

	var tid := node.get_instance_id()
	if _trigger_states.has(tid):
		return

	_trigger_states[tid] = false

	if node.has_signal(activated_signal_name):
		_connect_signal_ignoring_args(node, activated_signal_name, _set_trigger_state.bind(tid, true))
		if node.has_signal(deactivated_signal_name):
			_connect_signal_ignoring_args(node, deactivated_signal_name, _set_trigger_state.bind(tid, false))
	elif node.has_signal(toggled_signal_name):
		node.connect(toggled_signal_name, _on_trigger_toggled.bind(tid))
	else:
		push_warning(
			"Door '%s': Trigger '%s' has no '%s' or '%s' signal."
			% [name, node.name, activated_signal_name, toggled_signal_name]
		)


## Lets any external script drive a virtual trigger by name without needing a signal.
## Example: door.set_external_trigger(&"boss_defeated", true)
func set_external_trigger(trigger_id: Variant, is_active: bool) -> void:
	if not _trigger_states.has(trigger_id):
		_trigger_states[trigger_id] = false
	_set_trigger_state(trigger_id, is_active)


# ==============================================================================
# Trigger System
# ==============================================================================

func _setup_triggers() -> void:
	for node in trigger_nodes:
		register_trigger(node)


func _connect_signal_ignoring_args(node: Node, sig_name: StringName, callback: Callable) -> void:
	var arg_count := _get_signal_arg_count(node, sig_name)
	var final_cb := callback.unbind(arg_count) if arg_count > 0 else callback
	node.connect(sig_name, final_cb)


func _get_signal_arg_count(node: Node, sig_name: StringName) -> int:
	for sig in node.get_signal_list():
		if sig["name"] == sig_name:
			return (sig["args"] as Array).size()
	return 0


func _on_trigger_toggled(is_active: bool, tid: int) -> void:
	_set_trigger_state(tid, is_active)


func _set_trigger_state(trigger_id: Variant, is_active: bool) -> void:
	var prev_state: bool = _trigger_states.get(trigger_id, false)
	if prev_state == is_active:
		return

	_trigger_states[trigger_id] = is_active
	_active_trigger_count += 1 if is_active else -1
	_evaluate_triggers()


func _evaluate_triggers() -> void:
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
		TriggerLogic.ALL:
			return _active_trigger_count >= total
		TriggerLogic.ANY:
			return _active_trigger_count >= 1
		TriggerLogic.MINIMUM_COUNT:
			return _active_trigger_count >= clampi(required_trigger_count, 1, total)

	return false


# ==============================================================================
# Inventory & Key Checking
# ==============================================================================

func _try_unlock_with_inventory() -> bool:
	var required_counts := _build_required_key_counts()
	if required_counts.is_empty():
		return false

	var inv := _get_inventory()
	if inv == null:
		push_error("Door '%s': Could not find Inventory node or Autoload." % name)
		return false

	# Verify all keys exist BEFORE consuming any
	for key_id: String in required_counts:
		var needed: int = required_counts[key_id]
		if not _inventory_has_amount(inv, key_id, needed):
			return false

	if consume_keys:
		for key_id: String in required_counts:
			inv.remove_item(key_id, required_counts[key_id])

	unlock(false)
	return true


func _build_required_key_counts() -> Dictionary:
	var counts: Dictionary = {}
	if required_key_ids.is_empty():
		if not id.is_empty():
			counts[id] = 1
		return counts

	for key_id in required_key_ids:
		if not key_id.is_empty():
			counts[key_id] = counts.get(key_id, 0) + 1
	return counts


func _get_inventory() -> Node:
	if is_instance_valid(_cached_inventory):
		return _cached_inventory

	if inventory_node != null:
		_cached_inventory = inventory_node
	else:
		var autoload := get_node_or_null("/root/Inventory")
		_cached_inventory = autoload if autoload != null else get_tree().get_first_node_in_group("inventory")

	return _cached_inventory


func _inventory_has_amount(inv: Node, key_id: String, needed: int) -> bool:
	if needed == 1 and inv.has_method("has_item"):
		return inv.has_item(key_id)

	var total_found: int = 0
	for entry in inv.items:
		if entry["id"] == key_id:
			total_found += int(entry["quantity"])
			if total_found >= needed:
				return true
	return false


# ==============================================================================
# Movement, Timers & Helpers
# ==============================================================================

func _animate_to(target_pos: Vector2, target_rot: float, instant: bool) -> void:
	if _move_tween and _move_tween.is_running():
		_move_tween.kill()

	if instant or move_duration <= 0.0:
		position = target_pos
		rotation_degrees = target_rot
		return

	_move_tween = create_tween()
	if sync_tween_to_physics:
		_move_tween.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_move_tween.set_parallel(true)
	_move_tween.set_trans(transition_type)
	_move_tween.set_ease(ease_type)

	_move_tween.tween_property(self, "position", target_pos, move_duration)
	if not is_equal_approx(rotation_degrees, target_rot):
		_move_tween.tween_property(self, "rotation_degrees", target_rot, move_duration)


func _schedule_auto_close(token: int) -> void:
	await get_tree().create_timer(auto_close_delay).timeout
	if not is_inside_tree() or token != _auto_close_token:
		return
	if is_open and can_close and not stay_open_once_opened:
		close()


func _handle_locked_feedback() -> void:
	_play_sound(locked_sound)
	locked_attempt_failed.emit()
	if interaction_database.has(id):
		super.when_interacted()


func _play_sound(stream: AudioStream) -> void:
	if audio_player != null and stream != null:
		audio_player.stream = stream
		audio_player.play()


func _find_blocking_collision() -> CollisionShape2D:
	if has_node("StaticBody2D/CollisionShape2D"):
		return $StaticBody2D/CollisionShape2D

	for child in get_children():
		if child is PhysicsBody2D:
			for subchild in child.get_children():
				if subchild is CollisionShape2D:
					return subchild
	return null

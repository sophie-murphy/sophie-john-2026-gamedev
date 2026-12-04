extends interactable


@export_category("Door Settings")
@export var is_locked: bool = false
## Leave empty to match the door's inherited `id` directly, or set a specific key item ID from items.json
@export var required_key_id: String = ""
@export var consume_key: bool = false
@export var can_close: bool = true

@export_category("Open Movement")
## How far the door shifts from its starting position when opened (e.g., Vector2(32, 0) slides right)
@export var open_offset: Vector2 = Vector2(32, 0)
@export var move_duration: float = 0.25

@export_category("Node References")
## The solid CollisionShape2D blocking the player (e.g., inside a child StaticBody2D)
@export var blocking_collision: CollisionShape2D
## Optional: assign your Inventory CanvasLayer node here if Inventory is not an Autoload
@export var inventory_node: CanvasLayer

var is_open: bool = false
var closed_position: Vector2
var _move_tween: Tween


func _ready() -> void:
	super._ready() # Keeps load_database() from interactable working
	closed_position = position

	# Auto-find a child StaticBody2D's CollisionShape2D if not assigned in the Inspector
	if blocking_collision == null and has_node("StaticBody2D/CollisionShape2D"):
		blocking_collision = $StaticBody2D/CollisionShape2D


func when_interacted() -> void:
	# 1. If the door is already open, either close it or do nothing
	if is_open:
		if can_close:
			_close_door()
		return

	# 2. Regular (unlocked) door -> open immediately
	if not is_locked:
		_open_door()
		return

	# 3. Locked door -> check inventory.gd for a matching key ID
	var key_to_check: String = required_key_id if not required_key_id.is_empty() else id
	var inv := _get_inventory()

	if inv == null:
		push_error("Door '%s': Could not find Inventory node or Autoload!" % name)
		return

	if _inventory_has_key(inv, key_to_check):
		is_locked = false
		print("Unlocked door with key: %s" % key_to_check)

		if consume_key:
			inv.remove_item(key_to_check, 1)

		_open_door()
	else:
		print("Door is locked! Requires key ID: %s" % key_to_check)
		# Optional: if this door's ID exists in interactions.json, show its locked dialogue/message
		if interaction_database.has(id):
			super.when_interacted()


func _open_door() -> void:
	is_open = true

	if blocking_collision:
		blocking_collision.set_deferred("disabled", true)

	_move_door(closed_position + open_offset)


func _close_door() -> void:
	is_open = false

	if blocking_collision:
		blocking_collision.set_deferred("disabled", false)

	_move_door(closed_position)


func _move_door(target_pos: Vector2) -> void:
	if _move_tween and _move_tween.is_running():
		_move_tween.kill()

	if move_duration <= 0.0:
		position = target_pos
		return

	_move_tween = create_tween()
	_move_tween.tween_property(self, "position", target_pos, move_duration)\
		.set_trans(Tween.TRANS_SINE)\
		.set_ease(Tween.EASE_OUT)


func _get_inventory() -> Node:
	if inventory_node != null:
		return inventory_node

	# Checks for an Autoload named "Inventory"
	var autoload := get_node_or_null("/root/Inventory")
	if autoload != null:
		return autoload

	# Fallback: checks if your Inventory node is in a group called "inventory"
	return get_tree().get_first_node_in_group("inventory")


func _inventory_has_key(inv: Node, key_id: String) -> bool:
	if key_id.is_empty():
		return false

	# Uses has_item() if you add the helper below to inventory.gd
	if inv.has_method("has_item"):
		return inv.has_item(key_id)

	# Otherwise reads inventory.gd's `items` Array[Dictionary] directly
	for entry in inv.items:
		if entry["id"] == key_id and int(entry["quantity"]) > 0:
			return true

	return false

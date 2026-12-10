class_name Triggerable
extends interactable

enum TriggerLogic { ALL, ANY, MINIMUM_COUNT }

@export_category("Triggers")
## Nodes with no-arg `activated` + `deactivated` signals (or a `toggled(bool)` signal).
@export var trigger_nodes: Array[Node] = []
@export var trigger_logic: TriggerLogic = TriggerLogic.ALL
@export_range(1, 32, 1) var required_trigger_count: int = 1

var triggers_satisfied: bool = false
var _trigger_states: Dictionary = {}

func _ready() -> void:
	super._ready()
	for node in trigger_nodes:
		register_trigger(node)

## Override these in the child class.
func _on_triggers_satisfied() -> void:
	pass

func _on_triggers_unsatisfied() -> void:
	pass

func register_trigger(node: Node) -> void:
	if node == null or _trigger_states.has(node.get_instance_id()):
		return
	var tid := node.get_instance_id()
	if node.has_signal(&"activated") and node.has_signal(&"deactivated"):
		node.connect(&"activated", set_trigger_state.bind(tid, true))
		node.connect(&"deactivated", set_trigger_state.bind(tid, false))
	elif node.has_signal(&"toggled"):
		node.connect(&"toggled", func(active: bool) -> void: set_trigger_state(tid, active))
	else:
		push_warning("%s: '%s' has no activated/deactivated or toggled signal." % [name, node.name])
		return
	_trigger_states[tid] = false
	#this counts a trigger that leaves the tree as inactive (it stays registered, so ALL can never be satisfied by a deleted trigger)
	node.tree_exiting.connect(set_trigger_state.bind(tid, false))

## Also usable directly for things that are not nodes (levers, scripts, etc).
func set_trigger_state(trigger_id: Variant, active: bool) -> void:
	if _trigger_states.get(trigger_id, false) == active:
		return
	_trigger_states[trigger_id] = active

	var total := _trigger_states.size()
	var needed := 1
	match trigger_logic:
		TriggerLogic.ALL: needed = total
		TriggerLogic.MINIMUM_COUNT: needed = clampi(required_trigger_count, 1, total)
	var now_satisfied := _trigger_states.values().count(true) >= needed
	if now_satisfied == triggers_satisfied:
		return

	triggers_satisfied = now_satisfied
	if triggers_satisfied:
		_on_triggers_satisfied()
	else:
		_on_triggers_unsatisfied()

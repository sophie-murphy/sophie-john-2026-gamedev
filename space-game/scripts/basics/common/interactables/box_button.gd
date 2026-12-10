class_name FloorButton
extends Node2D

signal activated
signal deactivated

## Whether the player can press this button.
@export var player_can_press: bool = true
## Whether a PushableBox can press this button.
@export var box_can_press: bool = true
## Once pressed, the button stays active permanently.
@export var toggle: bool = false

@onready var area: Area2D = $boxbutton

var press_count: int = 0
var is_active: bool = false

func _ready() -> void:
	area.body_entered.connect(_on_overlap.bind(1))
	area.body_exited.connect(_on_overlap.bind(-1))

func _on_overlap(body: Node2D, change: int) -> void:
	var is_player := player_can_press and body.is_in_group("player")
	var is_box := box_can_press and (body is PushableBox or body.get_parent() is PushableBox)

	if not (is_player or is_box):
		print("NO :((   no from  : ", body)
		return
	else:
		print("yay!!!! yay from : ", body)

	press_count = maxi(0, press_count + change)
	var should_be_active := press_count > 0
	if should_be_active == is_active or (toggle and is_active):
		return

	is_active = should_be_active
	if is_active:
		activated.emit()
	else:
		deactivated.emit()

class_name FloorButton
extends Node2D

signal button_pressed
signal button_released

@onready var area: Area2D = $Area2D

var press_count: int = 0
var is_pressed: bool = false

func _ready() -> void:
	area.body_entered.connect(_on_body_entered)
	area.body_exited.connect(_on_body_exited)
	area.area_entered.connect(_on_area_entered)
	area.area_exited.connect(_on_area_exited)

func _on_body_entered(body: Node2D) -> void:
	if body.is_in_group("player"):
		_update_count(1)

func _on_body_exited(body: Node2D) -> void:
	if body.is_in_group("player"):
		_update_count(-1)

func _on_area_entered(entered_area: Area2D) -> void:
	if entered_area is PushableBox:
		_update_count(1)

func _on_area_exited(exited_area: Area2D) -> void:
	if exited_area is PushableBox:
		_update_count(-1)

func _update_count(change: int) -> void:
	press_count = max(0, press_count + change)
	
	if press_count > 0 and not is_pressed:
		is_pressed = true
		button_pressed.emit()
		_do_x()
	elif press_count == 0 and is_pressed:
		is_pressed = false
		button_released.emit()

func _do_x() -> void:
	print("Button activated!")

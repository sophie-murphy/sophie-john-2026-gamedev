class_name ReturnSpot
extends Node2D

@onready var area: Area2D = $Area2D

func _ready() -> void:
	area.area_entered.connect(_on_area_entered)

func _on_area_entered(entered_area: Area2D) -> void:
	#the box's hitbox is a child of the PushableBox root, so the box is the hitbox's parent
	var box := entered_area.get_parent() as PushableBox
	if box:
		box.return_to_spawn()

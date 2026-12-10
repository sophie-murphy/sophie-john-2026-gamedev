class_name ItemSpawner
extends Node

#preloaded so the scene is loaded once, not on every spawn
const ITEM_SCENE: PackedScene = preload("res://scenes/basics/common/item_base.tscn")

func spawn(parent: Node, spawn_position: Vector2, id: String, amount: int = 1) -> ItemBase:
	var new_item := ITEM_SCENE.instantiate() as ItemBase

	parent.add_child(new_item)
	new_item.position = spawn_position
	new_item.setup(id, amount)

	return new_item

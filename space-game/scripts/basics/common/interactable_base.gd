class_name interactable
extends Node2D

@export var id: String
#this is static so the json is only read once, not once per interactable in the scene
static var interaction_database: Dictionary = {}

func _ready():
	load_database()

func load_database():
	if not interaction_database.is_empty():
		return

	var file_path = "res://scripts/data/interactions.json"

	if FileAccess.file_exists(file_path):
		var parsed_data = JSON.parse_string(FileAccess.get_file_as_string(file_path))

		if parsed_data != null:
			interaction_database = parsed_data
		else:
			push_error("Failed to parse JSON database.")
	else:
		push_error("Database file not found at: " + file_path)

func when_interacted():
	if not interaction_database.has(id):
		print("Error: No data found in JSON for ID: ", id)
		return

	var data = interaction_database[id]
	if data["type"] == "message" or data["type"] == "dialogue":
		print(data["text"])
	elif data["type"] == "action":
		print("Performing action: ", data["action_name"])

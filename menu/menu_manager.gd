class_name MenuManager
extends Node

## Suspends the gameplay nodes until the player presses Play, then restores
## them and removes the menu (panel and finger pokes).

signal game_started

@export var panel : MenuPanel
## FingerPoke nodes, freed when the game starts.
@export var pokes : Array[Node] = []
## Gameplay nodes to disable during the menu (PickupHandlers, snap detectors...).
@export var suspended_nodes : Array[Node] = []
## Optional: the VoiceRecognitionLoader, to also suspend the voice recognition
## it adds at runtime.
@export var voice_loader : Node

var _saved_modes : Dictionary = {}  # Node -> original process_mode
var _started : bool = false


func _enter_tree() -> void:
	add_to_group(&"menu_manager")


func has_started() -> bool:
	return _started


func _ready() -> void:
	panel.play_pressed.connect(start_game)
	# Deferred: the voice recognition is added to the tree with a deferred call.
	_suspend_gameplay.call_deferred()


func _suspend_gameplay() -> void:
	var targets : Array[Node] = []
	targets.append_array(suspended_nodes)
	if voice_loader and is_instance_valid(voice_loader.voice_recognition):
		targets.append(voice_loader.voice_recognition)

	for node in targets:
		if is_instance_valid(node):
			_saved_modes[node] = node.process_mode
			node.process_mode = Node.PROCESS_MODE_DISABLED


func start_game() -> void:
	if _started:
		return
	_started = true

	for node in _saved_modes:
		if is_instance_valid(node):
			node.process_mode = _saved_modes[node]
	_saved_modes.clear()

	for poke in pokes:
		if is_instance_valid(poke):
			poke.queue_free()
	panel.queue_free()

	game_started.emit()
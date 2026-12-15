class_name PowerProgression
extends Node

## Tracks which powers are unlocked and which moves ("tasks") the player has
## already performed. Powers unlock one after the other: a power is unlocked
## once every task of the previous one is done.
##
## It listens to the signals of the gesture scripts (found through their
## groups) and emits its own signals, which the mannequin agent uses to react.
##
## Scripts that must be locked ask PowerProgression.is_unlocked_in().

signal task_completed(power : Globals.ELEMENTS, task_id : StringName, remaining : int)
signal power_mastered(power : Globals.ELEMENTS)
signal power_unlocked(power : Globals.ELEMENTS)

## Debug: every power is unlocked from the start.
@export var unlock_everything : bool = false

## Unlock order. The first power is unlocked from the start.
var power_order : Array = []

const WIRED_GROUPS : Array[StringName] = [
	&"finger_snap_detectors", &"hand_orbs", &"death_balls", &"pickup_handlers",
	&"sword_fires", &"sword_frosts", &"sword_strikes", &"blow_magics",
]

var _tasks : Dictionary = {}     # power -> Array[StringName] (ordered)
var _unlocked : Dictionary = {}  # power -> bool
var _done : Dictionary = {}      # power -> { task_id -> true }


func _ready() -> void:
	add_to_group(&"power_progression")

	power_order = [ Globals.ELEMENTS.FIRE, Globals.ELEMENTS.ICE ]
	_tasks = {
		Globals.ELEMENTS.FIRE: [ &"snap", &"shoot", &"death_ball", &"sword", &"sword_fire", &"fire_wave" ],
		Globals.ELEMENTS.ICE: [ &"ice_breath", &"sword_frost", &"ice_wave" ],
	}
	for power in power_order:
		_done[power] = {}
		_unlocked[power] = unlock_everything or power == power_order[0]

	# Nodes created later (sword, fireballs) join their group in their own
	# _ready(), so we wire them one frame after they enter the tree.
	get_tree().node_added.connect(func(node : Node) -> void: _wire_node.call_deferred(node))
	_scan_existing.call_deferred()


# ---- Queries ----------------------------------------------------------------

## Returns true if no PowerProgression exists (nothing is locked then).
static func is_unlocked_in(tree : SceneTree, power : Globals.ELEMENTS) -> bool:
	var progression := tree.get_first_node_in_group(&"power_progression") as PowerProgression
	return progression == null or progression.is_unlocked(power)


func is_unlocked(power : Globals.ELEMENTS) -> bool:
	return _unlocked.get(power, false)


func is_task_done(power : Globals.ELEMENTS, task_id : StringName) -> bool:
	return _done.get(power, {}).get(task_id, false)


func is_mastered(power : Globals.ELEMENTS) -> bool:
	return get_remaining_tasks(power).is_empty()


## Tasks of a power that are not done yet, in order.
func get_remaining_tasks(power : Globals.ELEMENTS) -> Array[StringName]:
	var remaining : Array[StringName] = []
	for task_id in _tasks.get(power, []):
		if not is_task_done(power, task_id):
			remaining.append(task_id)
	return remaining


## First unlocked power that isn't mastered yet, or -1 if everything is done.
func get_current_power() -> int:
	for power in power_order:
		if is_unlocked(power) and not is_mastered(power):
			return power
	return -1


# ---- Progression ------------------------------------------------------------

func complete_task(power : Globals.ELEMENTS, task_id : StringName) -> void:
	if not is_unlocked(power) or is_task_done(power, task_id):
		return
	if not _tasks.get(power, []).has(task_id):
		return

	_done[power][task_id] = true
	var remaining : int = get_remaining_tasks(power).size()
	print("Task done: ", Globals.ELEMENTS.keys()[power], " / ", task_id, " (", remaining, " left)")
	task_completed.emit(power, task_id, remaining)

	if remaining == 0:
		power_mastered.emit(power)
		_unlock_next(power)


func _unlock_next(power : Globals.ELEMENTS) -> void:
	var index : int = power_order.find(power)
	if index == -1 or index + 1 >= power_order.size():
		return
	var next_power : int = power_order[index + 1]
	if _unlocked[next_power]:
		return
	_unlocked[next_power] = true
	print("Power unlocked: ", Globals.ELEMENTS.keys()[next_power])
	power_unlocked.emit(next_power)


# ---- Wiring to the gesture scripts ------------------------------------------

func _scan_existing() -> void:
	for group in WIRED_GROUPS:
		for node in get_tree().get_nodes_in_group(group):
			_wire_node(node)


func _wire_node(node : Node) -> void:
	if not is_instance_valid(node):
		return
	if node.is_in_group(&"finger_snap_detectors"):
		_connect_once(node, &"finger_snapped", _on_finger_snapped)
	if node.is_in_group(&"hand_orbs"):
		_connect_once(node, &"fired", _on_orb_fired)
	if node.is_in_group(&"death_balls"):
		_connect_once(node, &"ball_thrown", _on_ball_thrown)
	if node.is_in_group(&"pickup_handlers"):
		_connect_once(node, &"sword_taken", _on_sword_taken)
	if node.is_in_group(&"sword_fires"):
		_connect_once(node, &"ignited", _on_sword_ignited)
	if node.is_in_group(&"sword_frosts"):
		_connect_once(node, &"frozen", _on_sword_frozen)
	if node.is_in_group(&"sword_strikes"):
		_connect_once(node, &"struck", _on_struck)
	if node.is_in_group(&"blow_magics"):
		_connect_once(node, &"spell_activated", _on_spell_activated)


func _connect_once(node : Node, signal_name : StringName, handler : Callable) -> void:
	if node.has_signal(signal_name) and not node.is_connected(signal_name, handler):
		node.connect(signal_name, handler)


func _on_finger_snapped(_hand : int, _global_pos : Vector3) -> void:
	complete_task(Globals.ELEMENTS.FIRE, &"snap")


func _on_orb_fired(_direction : Vector3) -> void:
	complete_task(Globals.ELEMENTS.FIRE, &"shoot")


func _on_ball_thrown(_direction : Vector3) -> void:
	complete_task(Globals.ELEMENTS.FIRE, &"death_ball")


func _on_sword_taken(_body : Node) -> void:
	complete_task(Globals.ELEMENTS.FIRE, &"sword")


func _on_sword_ignited() -> void:
	complete_task(Globals.ELEMENTS.FIRE, &"sword_fire")


func _on_sword_frozen() -> void:
	complete_task(Globals.ELEMENTS.ICE, &"sword_frost")


func _on_struck(element : Globals.ELEMENTS) -> void:
	if element == Globals.ELEMENTS.FIRE:
		complete_task(Globals.ELEMENTS.FIRE, &"fire_wave")
	elif element == Globals.ELEMENTS.ICE:
		complete_task(Globals.ELEMENTS.ICE, &"ice_wave")


func _on_spell_activated(activated : bool) -> void:
	if activated:
		complete_task(Globals.ELEMENTS.ICE, &"ice_breath")

extends Node3D

const SWORD = preload("uid://ctqmny8e5bdjh")

@onready var sword_spawn_pos: Marker3D = $SwordSpawnPos
@onready var drawer_object: DrawerObject = $DrawerObject

var sword_picked:bool = true

var last_sword_spawned:Sword = null

var closed_pos:Vector3
var is_closed:bool = true

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	closed_pos = drawer_object.position
	drawer_object.turn_lights_on(false)
	sword_picked = true
	is_closed = false
	#spawn_sword()


func _physics_process(_delta: float) -> void:
	var currently_closed: bool = drawer_object.position.x <= closed_pos.x + 0.02
	if currently_closed and not is_closed:
		if sword_picked:
			drawer_object.turn_lights_on(true)
			spawn_sword()
	is_closed = currently_closed

	if is_instance_valid(last_sword_spawned):
		if last_sword_spawned.is_picked_up() or last_sword_spawned.global_position.distance_to(sword_spawn_pos.global_position) > 1.0:
			sword_picked = true
			drawer_object.turn_lights_on(false)
			last_sword_spawned = null


func spawn_sword() -> void:
	sword_picked = false
	var sword_instance := SWORD.instantiate()
	get_tree().current_scene.add_child(sword_instance)
	sword_instance.global_position = sword_spawn_pos.global_position
	sword_instance.global_rotation = sword_spawn_pos.global_rotation
	last_sword_spawned = sword_instance

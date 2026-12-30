extends Node3D

## Keeps this node (the UserCircle) under the player's headset, so Maurice
## avoids the player wherever they walk, not just the middle of the room.
##
## Only X and Z follow the headset: the height of the node doesn't change.
## RoomNavigation notices the circle moved and updates the walkable area by
## itself (see its rebake_distance).

## The player's headset (XRCamera3D).
@export var headset : Node3D
## Uncheck to leave the circle where it was placed in the editor.
@export var follow : bool = true


func _physics_process(_delta : float) -> void:
	if not follow or headset == null:
		return
	var head : Vector3 = headset.global_position
	global_position = Vector3(head.x, global_position.y, head.z)

class_name AttractArea3D
extends Area3D

@export var linked_body: RigidBody3D


func get_target_body() -> RigidBody3D:
	if linked_body:
		return linked_body
	return get_parent() as RigidBody3D

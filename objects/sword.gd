class_name Sword
extends ThrowableBody3D

@onready var hitbox : Hitbox = get_node_or_null(^"Hitbox")


func _physics_process(delta : float) -> void:
	super(delta)
	if hitbox:
		hitbox.direction = linear_velocity.normalized()

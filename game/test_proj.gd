extends Hitbox


const SPEED = 5.0
const JUMP_VELOCITY = 4.5


func _physics_process(delta: float) -> void:
	# Add the gravity.
	position.z -= 5*delta
	direction = Vector3(0,0,-1)

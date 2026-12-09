extends Hitbox
class_name BasicProjectile

@export var speed:float = 10
@export var lifetime:float = 5

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	var timer := Timer.new()
	add_child(timer)
	timer.autostart = true
	timer.wait_time = lifetime
	timer.timeout.connect(queue_free)


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _physics_process(delta: float) -> void:
	global_position += direction * speed * delta

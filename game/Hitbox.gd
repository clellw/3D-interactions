extends Area3D
class_name Hitbox

@export var damage:float = 1.0
@export var direction:Vector3 = Vector3.ZERO
@export var power:float = 1.0
@export var free_on_contact:bool = true
@export var damage_type:Globals.ELEMENTS

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass

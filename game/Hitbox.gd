extends Area3D
class_name Hitbox

@export var damage:float = 1.0
@export var direction:Vector3 = Vector3.ZERO
@export var power:float = 1.0
@export var free_on_contact:bool = true
@export var damage_type:Globals.ELEMENTS

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	body_entered.connect(_on_body_entered)


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _on_body_entered(body : Node3D) -> void:
	if free_on_contact:
		queue_free()

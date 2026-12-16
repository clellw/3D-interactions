extends Area3D
class_name Hurtbox

## element: the hitbox's element (Globals.ELEMENTS: NONE, FIRE, ICE, THUNDER).
signal hit(damage:float, direction:Vector3, power:float, position_hit:Vector3, element:Globals.ELEMENTS)
## Same moment as `hit`, but gives the whole Hitbox, so receivers can also
## read its element (hitbox.damage_type), e.g. a torch that only reacts to fire.
signal hit_by(hitbox:Hitbox, position_hit:Vector3)

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	area_shape_entered.connect(_on_area_shape_entered)

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass

func _on_area_shape_entered(area_rid: RID, area: Area3D, area_shape_index: int, local_shape_index: int) -> void:
	if area is Hitbox:
		var my_shape_owner := shape_find_owner(local_shape_index)
		var my_shape := shape_owner_get_owner(my_shape_owner) as Node3D
		if my_shape:
			hit.emit(area.damage, area.direction, area.power, my_shape.global_position, area.damage_type)
			hit_by.emit(area, my_shape.global_position)
		if area.free_on_contact:
			area.queue_free()

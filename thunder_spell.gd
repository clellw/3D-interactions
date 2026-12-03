extends Node3D

@onready var lightning_halo: Node3D = $LightningHalo



# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	pass


func _on_electricity_thunder_launch() -> void:
	lightning_halo._time = 0.0


extends Node3D

@export var left_palm: XRNode3D
@export var right_palm: XRNode3D

@export var electric_arc: Node3D
@export var electric_arc_big: Node3D
@export var electric_particles: GPUParticles3D

@export var activation_distance := 0.10
@export var deactivation_distance := 0.60

@onready var voice: WitVoice = $WitVoice

var listening = false

var count = 3
var elapsed = 0.0

var electricity_active := false

signal thunder_launch()

func _ready():
	voice.recognized.connect(_on_voice)
	voice.failed.connect(func(reason): push_warning(reason))
	
	electric_arc.visible = false
	electric_arc_big.visible = false
	electric_particles.emitting = false

func _process(_delta):

	if left_palm == null or right_palm == null:
		return

	var left_position = left_palm.global_position
	var right_position = right_palm.global_position

	var distance = left_position.distance_to(right_position)

	# Activation de l'électricité
	if not electricity_active and distance < activation_distance:
		activate_electricity()

	# Désactivation avec une petite marge
	elif electricity_active and distance > deactivation_distance:
		deactivate_electricity()
		

	# Mise à jour des extrémités de l'éclair
	if electricity_active:
		electric_arc.set_endpoints(
			left_position,
			right_position
		)
		electric_arc_big.set_endpoints(
			left_position,
			right_position
		)
		listening = true
	
	if(listening):
		elapsed += _delta
		if(elapsed >= count):
			deactivate_electricity()

func activate_electricity():
	electricity_active = true

	electric_arc.visible = true
	electric_arc_big.visible = true
	electric_particles.emitting = true
	
	voice.start_listening()

func deactivate_electricity():
	electricity_active = false

	electric_arc.visible = false
	electric_arc_big.visible = false
	electric_particles.emitting = false
	
	print("sending...")
	voice.stop_and_send()
	elapsed = 0.0
	listening = false


func launch_thunder_spell() -> void:
	if(electricity_active):
		deactivate_electricity()
	thunder_launch.emit()


func _on_voice(text: String, intent: String, confidence: float, entities: Dictionary) -> void:
	if intent == "SpellCasting" and confidence >= 0.7:
		launch_thunder_spell()
		return

	# 2) Secours : pas d'intention, mais une entité de sort reconnue
	if intent.is_empty() and entities.has("ThunderSpell:ThunderSpell"):
		var ent: Dictionary = entities["ThunderSpell:ThunderSpell"][0]
		if ent.get("confidence", 0.0) >= 0.8:
			print("Sort détecté via l'entité : ", ent["value"])
			launch_thunder_spell()

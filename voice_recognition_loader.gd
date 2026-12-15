extends Node

## Adds the voice recognition (voice_recognition.tscn, Whisper) to the game
## only if the Whisper addon could be loaded on this platform.
##
## Why: the Whisper addon's Android library is broken (it can't be loaded on
## the Quest). When voice_recognition.tscn was placed directly in main.tscn,
## the headset couldn't even load main.tscn ("Cannot get class
## 'WhisperResource'") and the app stayed on the loading screen forever.
## Now main.tscn doesn't depend on it: this node loads it at startup only when
## Whisper's classes exist (PC), otherwise the game runs without voice
## commands (Quest).
##
## The path is a plain String, not a PackedScene, on purpose: an exported
## PackedScene would be loaded together with main.tscn, which is exactly what
## must not happen.

## Scene to add when Whisper is available.
@export_file("*.tscn") var voice_scene_path : String = "res://voice_recognition.tscn"
## The voice recognition is added as a child of this node (same place as
## before: XROrigin3D).
@export var add_to : Node
## Receives the thunder_spell signal (Electricity).
@export var electricity : Node

var voice_recognition : Node = null


func _ready() -> void:
	if not ClassDB.class_exists(&"WhisperResource") or not ClassDB.class_exists(&"SpeechToText"):
		print("Voice recognition disabled: the Whisper addon isn't available on this platform.")
		return

	var scene := load(voice_scene_path) as PackedScene
	if not scene:
		push_warning("Voice recognition: couldn't load %s" % voice_scene_path)
		return

	voice_recognition = scene.instantiate()
	voice_recognition.name = &"voiceRecognition"
	if electricity:
		voice_recognition.thunder_spell.connect(electricity._on_voice_recognition_thunder_spell)
	# Deferred: the parent is still being set up while we're in _ready().
	(add_to if add_to else get_parent()).add_child.call_deferred(voice_recognition)

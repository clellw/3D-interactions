class_name WitVoice
extends Node
## Enregistre le micro, envoie le son à wit.ai (endpoint /speech) et émet l'intention détectée.
## Godot 4.x.
##
## Prérequis :
##   - Project Settings > Audio > Driver > Enable Input = ON (puis redémarrer l'éditeur).
##   - Android / Quest : cocher la permission « Record Audio » dans le preset d'export.
##
## Utilisation :
##   $WitVoice.recognized.connect(_on_voice)
##   $WitVoice.start_listening()      # début de l'enregistrement
##   $WitVoice.stop_and_send()        # fin + envoi à wit.ai
##   (ou $WitVoice.listen_for(3.0) pour enregistrer 3 secondes puis envoyer)

signal listening_started
signal listening_stopped
## intent = nom de l'intention wit.ai ("" si aucune), confidence entre 0 et 1.
signal recognized(text: String, intent: String, confidence: float, entities: Dictionary)
signal failed(reason: String)

## Token de l'application (wit.ai > Management > Settings).
@export var wit_token := ""
@export var api_version := "20230215"
## Sécurité : l'enregistrement s'arrête tout seul après ce délai (secondes).
@export var max_record_seconds := 8.0

const BUS_NAME := "WitRecord"
## Bus of the always-on microphone (the blow spell's player). If it has an
## AudioEffectRecord, we record from it instead of opening a second microphone.
const SHARED_MIC_BUS := "Mic"
const API_URL := "https://api.wit.ai/speech"

var _effect: AudioEffectRecord
var _mic: AudioStreamPlayer
var _http: HTTPRequest
var _timer: Timer
var _recording := false


func _ready() -> void:
	_setup_audio()

	_http = HTTPRequest.new()
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)

	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(stop_and_send)
	add_child(_timer)

	# Android / Quest : la permission micro doit être accordée à l'exécution.
	if OS.get_name() == "Android" and not "RECORD_AUDIO" in OS.get_granted_permissions():
		OS.request_permission("RECORD_AUDIO")


# ───────────────────────────── API publique ─────────────────────────────

func start_listening() -> void:
	if _recording:
		return
	if wit_token.is_empty():
		failed.emit("Token wit.ai manquant.")
		return
	_effect.set_recording_active(true)
	if _mic:
		_mic.play()
	_recording = true
	_timer.start(max_record_seconds)
	listening_started.emit()


func stop_and_send() -> void:
	if not _recording:
		return
	_recording = false
	_timer.stop()
	_effect.set_recording_active(false)
	if _mic:
		_mic.stop()
	listening_stopped.emit()

	var rec := _effect.get_recording()
	if rec == null or rec.data.size() < 4000:
		failed.emit("Aucun son enregistré.")
		return
	if rec.format != AudioStreamWAV.FORMAT_16_BITS:
		failed.emit("Format audio non géré (16 bits attendu).")
		return

	var headers := PackedStringArray([
		"Authorization: Bearer " + wit_token,
		"Content-Type: audio/raw;encoding=signed-integer;bits=16;rate=%d;endian=little" % rec.mix_rate,
	])
	# A previous phrase is still being processed by wit.ai: drop it, the
	# newest one is what the player wants (avoids error 44, ERR_BUSY).
	if _http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		_http.cancel_request()
	var err := _http.request_raw(API_URL + "?v=" + api_version, headers,
		HTTPClient.METHOD_POST, _to_mono_s16(rec))
	if err != OK:
		failed.emit("Impossible d'envoyer la requête (erreur %d)." % err)


func listen_for(seconds: float) -> void:
	start_listening()
	if _recording:
		_timer.start(minf(seconds, max_record_seconds))


# ───────────────────────────── Audio ─────────────────────────────

func _setup_audio() -> void:
	# Preferred: record from the shared "Mic" bus, which the blow spell keeps
	# listening all the time. A second AudioStreamMicrophone must be avoided:
	# on Windows, stopping one microphone player stops the capture for all of
	# them, so after each thunder phrase the blow spell only got silence.
	var shared_idx := AudioServer.get_bus_index(SHARED_MIC_BUS)
	if shared_idx != -1:
		for i in AudioServer.get_bus_effect_count(shared_idx):
			var effect := AudioServer.get_bus_effect(shared_idx, i)
			if effect is AudioEffectRecord:
				_effect = effect
				_mic = null
				return

	# Fallback: our own muted bus and microphone player.
	var idx := AudioServer.get_bus_index(BUS_NAME)
	if idx == -1:
		AudioServer.add_bus()
		idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, BUS_NAME)
		AudioServer.add_bus_effect(idx, AudioEffectRecord.new())
		AudioServer.set_bus_mute(idx, true)   # on enregistre sans réécouter le micro
	_effect = AudioServer.get_bus_effect(idx, 0) as AudioEffectRecord

	_mic = AudioStreamPlayer.new()
	_mic.stream = AudioStreamMicrophone.new()
	_mic.bus = BUS_NAME
	add_child(_mic)


## wit.ai attend du mono : on mélange les deux canaux de l'enregistrement.
func _to_mono_s16(rec: AudioStreamWAV) -> PackedByteArray:
	var data := rec.data
	if not rec.stereo:
		return data
	var frames := data.size() / 4
	var out := PackedByteArray()
	out.resize(frames * 2)
	for i in frames:
		var l := data.decode_s16(i * 4)
		var r := data.decode_s16(i * 4 + 2)
		out.encode_s16(i * 2, (l + r) >> 1)
	return out


# ───────────────────────────── Réponse ─────────────────────────────

func _on_request_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS:
		failed.emit("Erreur réseau (%d)." % result)
		return
	if code != 200:
		failed.emit("wit.ai a répondu %d : %s" % [code, body.get_string_from_utf8()])
		return

	# La réponse peut contenir plusieurs objets JSON à la suite (transcriptions partielles,
	# puis résultat final). On les extrait tous et on garde le dernier résultat complet.
	var objs := _extract_json_objects(body.get_string_from_utf8())
	if objs.is_empty():
		failed.emit("Réponse wit.ai illisible.")
		return

	var final: Dictionary = objs[objs.size() - 1]
	for i in range(objs.size() - 1, -1, -1):
		if objs[i].get("is_final", false) or objs[i].has("intents"):
			final = objs[i]
			break
	
	if OS.is_stdout_verbose():
		print(JSON.stringify(final, "\t"))

	var text: String = final.get("text", "")
	if text.is_empty():
		failed.emit("Rien compris.")
		return

	var intent := ""
	var confidence := 0.0
	var intents: Array = final.get("intents", [])
	if not intents.is_empty():
		intent = intents[0].get("name", "")
		confidence = intents[0].get("confidence", 0.0)
	
	recognized.emit(text, intent, confidence, final.get("entities", {}))


func _extract_json_objects(text: String) -> Array[Dictionary]:
	var objs: Array[Dictionary] = []
	var depth := 0
	var start := -1
	var in_string := false
	var escaped := false
	for i in text.length():
		var c := text[i]
		if in_string:
			if escaped:
				escaped = false
			elif c == "\\":
				escaped = true
			elif c == "\"":
				in_string = false
			continue
		if c == "\"":
			in_string = true
		elif c == "{":
			if depth == 0:
				start = i
			depth += 1
		elif c == "}":
			depth -= 1
			if depth == 0 and start != -1:
				var parsed = JSON.parse_string(text.substr(start, i - start + 1))
				if parsed is Dictionary:
					objs.append(parsed)
				start = -1
	return objs

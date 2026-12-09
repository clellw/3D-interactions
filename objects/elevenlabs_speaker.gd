class_name ElevenLabsSpeaker
extends AudioStreamPlayer3D

## Text-to-speech through the ElevenLabs API, played from the mannequin's head.
##
## - The API key is read from the ELEVENLABS_API_KEY environment variable, or
##   from res://elevenlabs.cfg / user://elevenlabs.cfg ([elevenlabs] api_key).
## - Every generated line is cached in user://tts_cache, so a line is only
##   requested (and billed) once.
## - fetch_stream() returns null on any failure, the caller then falls back
##   to another voice.

const API_URL := "https://api.elevenlabs.io/v1/text-to-speech/%s?output_format=%s"
const CONFIG_PATHS := ["res://elevenlabs.cfg", "user://elevenlabs.cfg"]
const ENV_KEY_NAME := "ELEVENLABS_API_KEY"
const KEY_PLACEHOLDER := "COLLE_TA_NOUVELLE_CLE_ICI"
const CACHE_DIR := "user://tts_cache/"

## Enable ElevenLabs API calls (uncheck while debugging to save credits).
@export var enabled: bool = true
## Voice used for the normal personality (ElevenLabs voice ID).
@export var voice_id_normal: String = ""
## Voice used for the masochist personality (falls back to the other one if empty).
@export var voice_id_masochist: String = ""
## ElevenLabs model: eleven_flash_v2_5 is fast, eleven_multilingual_v2 is richer.
@export var model_id: String = "eleven_flash_v2_5"
## Language code sent to the API (empty to let the model decide).
@export var language_code: String = "en"
## Audio format of the answer (mp3_* or wav_*).
@export var output_format: String = "mp3_44100_64"
## Lower values give a more expressive, less steady voice.
@export_range(0.0, 1.0) var stability: float = 0.5
@export_range(0.0, 1.0) var similarity_boost: float = 0.75
## Seconds to wait for the API before giving up.
@export var request_timeout: float = 15.0
@export var use_cache: bool = true

var _api_key: String = ""


func _ready() -> void:
	_api_key = _load_api_key()
	if _api_key.is_empty():
		push_warning("ElevenLabsSpeaker: no API key found (elevenlabs.cfg or %s), the system voice will be used." % ENV_KEY_NAME)
	if use_cache:
		DirAccess.make_dir_recursive_absolute(CACHE_DIR)


## Returns the audio of `text` (cache first, then the API), or null if it
## failed. `personality_key` is "normal" or "masochist".
func fetch_stream(text: String, personality_key: String) -> AudioStream:
	if not enabled:
		return null
	var voice_id := _voice_for(personality_key)
	if voice_id.is_empty() or _api_key.is_empty():
		return null

	var cache_path := _cache_path(text, voice_id)
	if use_cache and FileAccess.file_exists(cache_path):
		return _make_stream(FileAccess.get_file_as_bytes(cache_path))

	var audio := await _request_audio(text, voice_id)
	if audio.is_empty():
		return null

	if use_cache:
		var file := FileAccess.open(cache_path, FileAccess.WRITE)
		if file != null:
			file.store_buffer(audio)
			file.close()
	return _make_stream(audio)


## Plays a stream from the mannequin's head, replacing the current line.
func play_line(line: AudioStream) -> void:
	stop()
	stream = line
	play()


func _request_audio(text: String, voice_id: String) -> PackedByteArray:
	var http := HTTPRequest.new()
	http.timeout = request_timeout
	add_child(http)

	var headers := PackedStringArray([
		"xi-api-key: " + _api_key,
		"Content-Type: application/json",
	])
	var payload := {
		"text": text,
		"model_id": model_id,
		"voice_settings": {"stability": stability, "similarity_boost": similarity_boost},
	}
	if not language_code.is_empty():
		payload["language_code"] = language_code

	var error := http.request(API_URL % [voice_id, output_format], headers, HTTPClient.METHOD_POST, JSON.stringify(payload))
	if error != OK:
		push_warning("ElevenLabsSpeaker: the request could not be sent (error %d)." % error)
		http.queue_free()
		return PackedByteArray()

	var response: Array = await http.request_completed
	http.queue_free()

	var result: int = response[0]
	var code: int = response[1]
	var body: PackedByteArray = response[3]
	if result != HTTPRequest.RESULT_SUCCESS:
		push_warning("ElevenLabsSpeaker: network error (result %d)." % result)
		return PackedByteArray()
	if code != 200:
		push_warning("ElevenLabsSpeaker: API error %d: %s" % [code, body.get_string_from_utf8()])
		return PackedByteArray()
	return body


func _make_stream(bytes: PackedByteArray) -> AudioStream:
	if output_format.begins_with("wav"):
		return AudioStreamWAV.load_from_buffer(bytes)
	var mp3 := AudioStreamMP3.new()
	mp3.data = bytes
	return mp3


func _voice_for(personality_key: String) -> String:
	var preferred := voice_id_masochist if personality_key == "masochist" else voice_id_normal
	if not preferred.is_empty():
		return preferred
	return voice_id_normal if not voice_id_normal.is_empty() else voice_id_masochist


func _cache_path(text: String, voice_id: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var signature := "%s|%s|%s|%s|%.2f|%.2f|%s" % [voice_id, model_id, output_format, language_code, stability, similarity_boost, text]
	ctx.update(signature.to_utf8_buffer())
	var extension := "wav" if output_format.begins_with("wav") else "mp3"
	return "%s%s.%s" % [CACHE_DIR, ctx.finish().hex_encode().left(24), extension]


func _load_api_key() -> String:
	var from_environment := OS.get_environment(ENV_KEY_NAME)
	if not from_environment.is_empty():
		return from_environment
	for path in CONFIG_PATHS:
		var config := ConfigFile.new()
		if config.load(path) != OK:
			continue
		var key := str(config.get_value("elevenlabs", "api_key", "")).strip_edges()
		if not key.is_empty() and key != KEY_PLACEHOLDER:
			return key
	return ""

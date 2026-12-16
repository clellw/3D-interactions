extends Control

## 2D menu drawn inside the SubViewport of the 3D panel.

signal play_pressed

@onready var _home_page: Control = %HomePage
@onready var _help_page: Control = %HelpPage
@onready var _play_button: Button = %PlayButton
@onready var _help_button: Button = %HelpButton
@onready var _back_button: Button = %BackButton


func _ready() -> void:
	_play_button.pressed.connect(func() -> void: play_pressed.emit())
	_help_button.pressed.connect(show_help)
	_back_button.pressed.connect(show_home)
	show_home()


func show_home() -> void:
	_home_page.visible = true
	_help_page.visible = false


func show_help() -> void:
	_home_page.visible = false
	_help_page.visible = true

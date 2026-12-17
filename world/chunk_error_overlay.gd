extends CanvasLayer

signal retry_requested

@onready var _label: Label = $Panel/Margin/HBox/Label
@onready var _retry_button: Button = $Panel/Margin/HBox/RetryButton

func _ready() -> void:
	_retry_button.pressed.connect(_on_retry_pressed)

func show_error(text: String) -> void:
	_label.text = text
	visible = true

func hide_error() -> void:
	visible = false

func _on_retry_pressed() -> void:
	retry_requested.emit()

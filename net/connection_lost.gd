extends Control

@onready var reason_label: Label = $CenterContainer/Panel/Margin/VBox/Reason
@onready var retry_button: Button = $CenterContainer/Panel/Margin/VBox/Buttons/RetryButton
@onready var characters_button: Button = $CenterContainer/Panel/Margin/VBox/Buttons/CharactersButton

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	reason_label.text = GameFlow.last_error if GameFlow.last_error != "" else "Связь с сервером прервана."
	retry_button.pressed.connect(_on_retry_pressed)
	characters_button.pressed.connect(_on_characters_pressed)

func _on_retry_pressed() -> void:
	retry_button.disabled = true
	characters_button.disabled = true
	GameFlow.retry_session()

func _on_characters_pressed() -> void:
	GameFlow.drop_to_character_select("")

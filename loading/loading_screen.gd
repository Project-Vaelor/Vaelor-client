extends Control

signal cancel_requested

@onready var character_label: Label = $CenterContainer/VBox/CharacterLabel
@onready var status_label: Label = $CenterContainer/VBox/StatusLabel
@onready var progress_bar: ProgressBar = $CenterContainer/VBox/ProgressBar
@onready var retry_button: Button = $CenterContainer/VBox/Buttons/RetryButton
@onready var cancel_button: Button = $CenterContainer/VBox/Buttons/CancelButton

var _closing: bool = false
var _connection_flow: bool = false

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	visible = true
	modulate.a = 1.0
	set_character(GameFlow.character_name)
	set_status("Подключение к серверу...")
	progress_bar.value = 0.0
	retry_button.pressed.connect(_on_retry_pressed)
	cancel_button.pressed.connect(_on_cancel_pressed)
	_connection_flow = GameFlow.state == GameFlow.State.CONNECTING
	cancel_button.visible = true
	cancel_button.text = "Отмена"
	if _connection_flow:
		if not GameFlow.connection_failed.is_connected(_on_connection_failed):
			GameFlow.connection_failed.connect(_on_connection_failed)
		if GameFlow.last_error != "":
			_show_failure(GameFlow.last_error)

func set_character(text: String) -> void:
	character_label.text = text
	character_label.visible = text != ""

func set_status(text: String) -> void:
	status_label.text = text

func set_progress(done: int, total: int) -> void:
	if total <= 0:
		progress_bar.value = 0.0
		return
	progress_bar.value = float(done) / float(total) * 100.0
	set_status("Загрузка мира... %d / %d" % [done, total])

func _show_failure(reason: String) -> void:
	set_status(reason)
	retry_button.visible = true
	retry_button.disabled = false
	cancel_button.visible = true
	cancel_button.text = "К персонажам"
	cancel_button.disabled = false
	progress_bar.value = 0.0

func _on_connection_failed(reason: String) -> void:
	if _connection_flow and not _closing:
		_show_failure(reason)

func _on_retry_pressed() -> void:
	if _closing:
		return
	if _connection_flow:
		retry_button.disabled = true
		cancel_button.disabled = true
		set_status("Подключение к серверу...")
		progress_bar.value = 0.0
		GameFlow.retry_session()

func _on_cancel_pressed() -> void:
	if _closing:
		return
	cancel_requested.emit()
	if _connection_flow:
		GameFlow.cancel_connecting()

func close() -> void:
	if _closing:
		return
	_closing = true
	retry_button.visible = false
	cancel_button.visible = false
	set_status("Готово")
	var tween := create_tween()
	tween.tween_property(self, "modulate:a", 0.0, 0.35)
	await tween.finished
	queue_free()

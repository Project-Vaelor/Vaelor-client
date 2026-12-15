extends Control

@onready var character_label: Label = $CenterContainer/VBox/CharacterLabel
@onready var status_label: Label = $CenterContainer/VBox/StatusLabel
@onready var progress_bar: ProgressBar = $CenterContainer/VBox/ProgressBar

var _closing: bool = false

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	visible = true
	modulate.a = 1.0
	set_character(GameFlow.character_name)
	set_status("Подключение к серверу...")
	progress_bar.value = 0.0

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

func close() -> void:
	if _closing:
		return
	_closing = true
	set_status("Готово")
	var tween := create_tween()
	tween.tween_property(self, "modulate:a", 0.0, 0.35)
	await tween.finished
	queue_free()

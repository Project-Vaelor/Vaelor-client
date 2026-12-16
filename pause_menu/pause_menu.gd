extends CanvasLayer

signal opened_changed(is_open: bool)

@onready var continue_button: Button = $CenterContainer/Panel/Margin/VBox/ContinueButton
@onready var settings_button: Button = $CenterContainer/Panel/Margin/VBox/SettingsButton
@onready var leave_button: Button = $CenterContainer/Panel/Margin/VBox/LeaveButton
@onready var quit_button: Button = $CenterContainer/Panel/Margin/VBox/QuitButton
@onready var network_settings: CanvasLayer = get_node_or_null("NetworkSettings")

var _enabled: bool = false
var _open: bool = false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	continue_button.pressed.connect(_on_continue_pressed)
	settings_button.pressed.connect(_on_settings_pressed)
	leave_button.pressed.connect(_on_leave_pressed)
	quit_button.pressed.connect(_on_quit_pressed)

func enable() -> void:
	_enabled = true

func _unhandled_input(event: InputEvent) -> void:
	if not _enabled:
		return
	if network_settings != null and network_settings.visible:
		return
	if not event.is_action_pressed("ui_cancel"):
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	get_viewport().set_input_as_handled()
	_set_open(not _open)

func _set_open(value: bool) -> void:
	_open = value
	visible = value
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if value:
		continue_button.grab_focus()
	opened_changed.emit(value)

func _on_continue_pressed() -> void:
	_set_open(false)

func _on_settings_pressed() -> void:
	if network_settings:
		network_settings.open()

func _on_leave_pressed() -> void:
	_set_open(false)
	GameFlow.drop_to_character_select("")

func _on_quit_pressed() -> void:
	Network.close()
	get_tree().quit()

extends CanvasLayer

@onready var address_input: LineEdit = $CenterContainer/Panel/Margin/VBox/AddressInput
@onready var status_label: Label = $CenterContainer/Panel/Margin/VBox/Status
@onready var test_button: Button = $CenterContainer/Panel/Margin/VBox/Buttons/TestButton
@onready var save_button: Button = $CenterContainer/Panel/Margin/VBox/Buttons/SaveButton
@onready var close_button: Button = $CenterContainer/Panel/Margin/VBox/Buttons/CloseButton

var _http: HTTPRequest
var _testing: bool = false
var _warned_insecure: bool = false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_http = HTTPRequest.new()
	_http.timeout = 5.0
	add_child(_http)
	test_button.pressed.connect(_on_test_pressed)
	save_button.pressed.connect(_on_save_pressed)
	close_button.pressed.connect(close)
	address_input.text_submitted.connect(_on_address_submitted)
	address_input.text_changed.connect(_on_address_changed)

func open() -> void:
	address_input.text = Settings.server_url
	_warned_insecure = false
	_set_buttons_enabled(true)
	_show_status("", Color(1, 1, 1, 1))
	visible = true
	address_input.grab_focus()
	address_input.select_all()

func close() -> void:
	if _testing:
		_http.cancel_request()
	_testing = false
	visible = false

func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()

func _on_address_submitted(_text: String) -> void:
	_on_save_pressed()

func _on_address_changed(_text: String) -> void:
	_warned_insecure = false
	_show_status("", Color(1, 1, 1, 1))

func _set_buttons_enabled(enabled: bool) -> void:
	test_button.disabled = not enabled
	save_button.disabled = not enabled

func _show_status(text: String, color: Color) -> void:
	status_label.text = text
	status_label.modulate = color

func _on_save_pressed() -> void:
	if _testing:
		return
	var validation := Settings.validate_server_url(address_input.text)
	if not bool(validation.get("ok", false)):
		_show_status(str(validation.get("error", "Некорректный адрес сервера")), Color(1.0, 0.45, 0.45))
		return
	var warning := str(validation.get("warning", ""))
	if warning != "" and not _warned_insecure:
		_warned_insecure = true
		_show_status(warning + " Нажмите «Сохранить» ещё раз для подтверждения.", Color(1.0, 0.75, 0.25))
		return
	Settings.set_server_url(address_input.text)
	address_input.text = Settings.server_url
	_warned_insecure = false
	if warning != "":
		_show_status("Сохранено. " + warning, Color(1.0, 0.75, 0.25))
	else:
		_show_status("Сохранено: %s" % Settings.server_url, Color(0.55, 0.9, 0.55))

func _on_test_pressed() -> void:
	if _testing:
		return
	var validation := Settings.validate_server_url(address_input.text)
	if not bool(validation.get("ok", false)):
		_show_status(str(validation.get("error", "Некорректный адрес сервера")), Color(1.0, 0.45, 0.45))
		return
	var url := str(validation.get("url", ""))
	_testing = true
	_set_buttons_enabled(false)
	_show_status("Проверка подключения...", Color(0.8, 0.8, 0.85))
	var headers := PackedStringArray()
	var err := _http.request(url + "/api/characters", headers, HTTPClient.METHOD_GET)
	if err != OK:
		_finish_test(false, 0)
		return
	var result = await _http.request_completed
	if not _testing:
		return
	var result_code := int(result[0])
	var response_code := int(result[1])
	if result_code == HTTPRequest.RESULT_TIMEOUT:
		_finish_test_error("Сервер не отвечает (таймаут)")
		return
	if result_code != HTTPRequest.RESULT_SUCCESS:
		_finish_test_error("Не удалось подключиться к серверу")
		return
	if response_code <= 0:
		_finish_test_error("Сервер вернул некорректный ответ")
		return
	_finish_test(true, response_code)

func _finish_test_error(text: String) -> void:
	_testing = false
	_set_buttons_enabled(true)
	_show_status(text, Color(1.0, 0.45, 0.45))

func _finish_test(ok: bool, response_code: int) -> void:
	_testing = false
	_set_buttons_enabled(true)
	if ok:
		_show_status("Сервер доступен (HTTP %d)" % response_code, Color(0.55, 0.9, 0.55))
	else:
		_show_status("Не удалось подключиться к серверу", Color(1.0, 0.45, 0.45))

extends Control

const NAME_PATTERN := "^[A-Za-zА-Яа-яЁё0-9_]{2,32}$"
const NAME_ERROR_MESSAGE := "Имя: 2–32 символа, буквы, цифры и подчёркивание"
const DEFAULT_FETCH_ERROR := "Не удалось загрузить персонажей"
const DEFAULT_CREATE_ERROR := "Не удалось создать персонажа"
const DEFAULT_DELETE_ERROR := "Не удалось удалить персонажа"
const DEFAULT_UNAUTHORIZED_ERROR := "Сессия недействительна. Войдите снова."

@onready var account_label: Label = $CenterContainer/Panel/Margin/VBox/AccountLabel
@onready var characters_box: VBoxContainer = $CenterContainer/Panel/Margin/VBox/CharactersScroll/Characters
@onready var name_input: LineEdit = $CenterContainer/Panel/Margin/VBox/CreateRow/NameInput
@onready var create_button: Button = $CenterContainer/Panel/Margin/VBox/CreateRow/CreateButton
@onready var status_label: Label = $CenterContainer/Panel/Margin/VBox/Status
@onready var retry_button: Button = $CenterContainer/Panel/Margin/VBox/RetryButton
@onready var play_button: Button = $CenterContainer/Panel/Margin/VBox/Footer/PlayButton
@onready var logout_button: Button = $CenterContainer/Panel/Margin/VBox/Footer/LogoutButton
@onready var delete_dialog: ConfirmationDialog = $DeleteDialog

var _characters: Array = []
var _selected_id: int = -1
var _pending_delete_id: int = -1
var _busy: bool = false
var _name_regex: RegEx = RegEx.create_from_string(NAME_PATTERN)

func _ready() -> void:
	account_label.text = "Аккаунт: %s" % ApiClient.account_name
	create_button.pressed.connect(_on_create_pressed)
	play_button.pressed.connect(_on_play_pressed)
	logout_button.pressed.connect(_on_logout_pressed)
	retry_button.pressed.connect(_on_retry_pressed)
	name_input.text_submitted.connect(_on_name_submitted)
	delete_dialog.confirmed.connect(_on_delete_confirmed)
	delete_dialog.canceled.connect(_on_delete_canceled)
	retry_button.visible = false
	play_button.disabled = true
	if GameFlow.last_error != "":
		_set_status(GameFlow.last_error)
		GameFlow.last_error = ""
	_refresh()

func _on_name_submitted(_text: String) -> void:
	_on_create_pressed()

func _refresh(select_id: int = -1) -> void:
	_set_busy(true)
	_set_retry_visible(false)
	_set_status("Загрузка...")
	var res := await ApiClient.fetch_characters()
	if str(res.get("status", "error")) != "ok":
		if _handle_unauthorized(res):
			return
		_apply_refresh_error(_error_text(res, DEFAULT_FETCH_ERROR))
		return

	_characters = res.get("characters", [])
	if select_id > 0:
		_selected_id = select_id
	elif _find_character(_selected_id) == null:
		_selected_id = -1
	_set_busy(false)
	_rebuild_list()
	play_button.disabled = _selected_id < 0
	_set_retry_visible(false)
	_set_status("")

func _apply_refresh_error(message: String) -> void:
	_characters = []
	_selected_id = -1
	_clear_list()
	_set_busy(false)
	play_button.disabled = true
	create_button.disabled = true
	name_input.editable = false
	_set_status(message)
	_set_retry_visible(true)

func _set_retry_visible(value: bool) -> void:
	retry_button.visible = value
	retry_button.disabled = not value

func _on_retry_pressed() -> void:
	if _busy:
		return
	_refresh()

func _error_text(res: Dictionary, fallback: String) -> String:
	var message := str(res.get("error", ""))
	if message == "":
		message = str(res.get("message", ""))
	if message == "":
		return fallback
	return message

func _handle_unauthorized(res: Dictionary) -> bool:
	if str(res.get("kind", "")) != "unauthorized":
		return false
	var message := _error_text(res, DEFAULT_UNAUTHORIZED_ERROR)
	_set_busy(false)
	_set_retry_visible(false)
	_set_status(message)
	ApiClient.clear_session()
	GameFlow.drop_to_menu(message)
	return true

func _find_character(character_id: int):
	if character_id < 0:
		return null
	for c in _characters:
		if int(c.get("id", -1)) == character_id:
			return c
	return null

func _clear_list() -> void:
	for child in characters_box.get_children():
		characters_box.remove_child(child)
		child.queue_free()

func _rebuild_list() -> void:
	_clear_list()

	var limit := maxi(ApiClient.max_characters, 1)
	for i in limit:
		if i < _characters.size():
			characters_box.add_child(_make_character_row(_characters[i]))
		else:
			characters_box.add_child(_make_empty_slot())

	var has_free_slot := _characters.size() < limit
	create_button.disabled = not has_free_slot or _busy
	name_input.editable = has_free_slot

func _make_character_row(character: Dictionary) -> Control:
	var id := int(character.get("id", -1))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var select_button := Button.new()
	select_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	select_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var marker := "▶ " if id == _selected_id else "   "
	select_button.text = "%s%s   •   ур. %d   •   %.1f, %.1f" % [
		marker,
		str(character.get("name", "?")),
		int(character.get("level", 1)),
		float(character.get("x", 0.0)),
		float(character.get("z", 0.0)),
	]
	select_button.pressed.connect(_select_character.bind(id))
	row.add_child(select_button)

	var delete_button := Button.new()
	delete_button.text = "Удалить"
	delete_button.pressed.connect(_on_delete_pressed.bind(id))
	row.add_child(delete_button)

	return row

func _make_empty_slot() -> Control:
	var label := Label.new()
	label.text = "— пустой слот —"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.modulate = Color(1.0, 1.0, 1.0, 0.45)
	return label

func _select_character(character_id: int) -> void:
	if _busy:
		return
	_selected_id = character_id
	play_button.disabled = false
	_rebuild_list()

func _set_busy(value: bool) -> void:
	_busy = value
	create_button.disabled = value
	play_button.disabled = value or _selected_id < 0
	logout_button.disabled = value
	name_input.editable = not value

func _set_status(text: String) -> void:
	status_label.text = text

func _is_valid_name(character_name: String) -> bool:
	var found := _name_regex.search(character_name)
	return (
		found != null
		and found.get_start() == 0
		and found.get_end() == character_name.length()
	)

func _on_create_pressed() -> void:
	if _busy:
		return
	var character_name := name_input.text.strip_edges()
	if not _is_valid_name(character_name):
		_set_status(NAME_ERROR_MESSAGE)
		return

	_set_busy(true)
	_set_status("Создание персонажа...")
	var res := await ApiClient.create_character(character_name)
	if str(res.get("status", "error")) != "ok":
		if _handle_unauthorized(res):
			return
		_set_busy(false)
		_rebuild_list()
		_set_status(_error_text(res, DEFAULT_CREATE_ERROR))
		return

	name_input.clear()
	var created: Dictionary = res.get("character", {})
	var new_id := int(created.get("id", -1))
	await _refresh(new_id)

func _on_delete_pressed(character_id: int) -> void:
	if _busy:
		return
	var character = _find_character(character_id)
	if character == null:
		return
	_pending_delete_id = character_id
	delete_dialog.dialog_text = "Удалить персонажа «%s»? Это действие нельзя отменить." % str(character.get("name", "?"))
	delete_dialog.popup_centered()

func _on_delete_canceled() -> void:
	_pending_delete_id = -1

func _on_delete_confirmed() -> void:
	var character_id := _pending_delete_id
	_pending_delete_id = -1
	if character_id < 0:
		return
	await _delete_character(character_id)

func _delete_character(character_id: int) -> void:
	if _busy:
		return
	_set_busy(true)
	_set_status("Удаление персонажа...")
	var res := await ApiClient.delete_character(character_id)
	if str(res.get("status", "error")) != "ok":
		if _handle_unauthorized(res):
			return
		_set_busy(false)
		_set_status(_error_text(res, DEFAULT_DELETE_ERROR))
		return
	if _selected_id == character_id:
		_selected_id = -1
	await _refresh()

func _on_play_pressed() -> void:
	if _busy or _selected_id < 0:
		return
	var character = _find_character(_selected_id)
	if character == null:
		return
	_set_busy(true)
	_set_status("Подключение...")
	GameFlow.start_session(str(_selected_id), str(character.get("name", "")))

func _on_logout_pressed() -> void:
	if _busy:
		return
	_set_status("Выход...")
	await ApiClient.logout()
	GameFlow.drop_to_menu("")

extends Control

@onready var account_label: Label = $CenterContainer/Panel/Margin/VBox/AccountLabel
@onready var characters_box: VBoxContainer = $CenterContainer/Panel/Margin/VBox/CharactersScroll/Characters
@onready var name_input: LineEdit = $CenterContainer/Panel/Margin/VBox/CreateRow/NameInput
@onready var create_button: Button = $CenterContainer/Panel/Margin/VBox/CreateRow/CreateButton
@onready var status_label: Label = $CenterContainer/Panel/Margin/VBox/Status
@onready var play_button: Button = $CenterContainer/Panel/Margin/VBox/Footer/PlayButton
@onready var logout_button: Button = $CenterContainer/Panel/Margin/VBox/Footer/LogoutButton

var _characters: Array = []
var _selected_id: int = -1
var _busy: bool = false

func _ready() -> void:
	account_label.text = "Аккаунт: %s" % ApiClient.account_name
	create_button.pressed.connect(_on_create_pressed)
	play_button.pressed.connect(_on_play_pressed)
	logout_button.pressed.connect(_on_logout_pressed)
	name_input.text_submitted.connect(_on_name_submitted)
	play_button.disabled = true
	if GameFlow.last_error != "":
		_set_status(GameFlow.last_error)
		GameFlow.last_error = ""
	_refresh()

func _on_name_submitted(_text: String) -> void:
	_on_create_pressed()

func _refresh(select_id: int = -1) -> void:
	_set_busy(true)
	_set_status("Загрузка...")
	var res := await ApiClient.fetch_characters()
	if str(res.get("status", "error")) != "ok":
		_set_busy(false)
		_set_status(str(res.get("error", "Не удалось загрузить персонажей")))
		return

	_characters = res.get("characters", [])
	if select_id > 0:
		_selected_id = select_id
	elif _find_character(_selected_id) == null:
		_selected_id = -1
	_set_busy(false)
	_rebuild_list()
	play_button.disabled = _selected_id < 0
	_set_status("")

func _find_character(character_id: int):
	if character_id < 0:
		return null
	for c in _characters:
		if int(c.get("id", -1)) == character_id:
			return c
	return null

func _rebuild_list() -> void:
	for child in characters_box.get_children():
		characters_box.remove_child(child)
		child.queue_free()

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

func _on_create_pressed() -> void:
	if _busy:
		return
	var character_name := name_input.text.strip_edges()
	if character_name.length() < 2:
		_set_status("Имя должно быть не короче 2 символов")
		return

	_set_busy(true)
	_set_status("Создание персонажа...")
	var res := await ApiClient.create_character(character_name)
	if str(res.get("status", "error")) != "ok":
		_set_busy(false)
		_rebuild_list()
		_set_status(str(res.get("error", "Не удалось создать персонажа")))
		return

	name_input.clear()
	var created: Dictionary = res.get("character", {})
	var new_id := int(created.get("id", -1))
	_busy = false
	await _refresh(new_id)

func _on_delete_pressed(character_id: int) -> void:
	if _busy:
		return
	_set_busy(true)
	_set_status("Удаление персонажа...")
	var res := await ApiClient.delete_character(character_id)
	_busy = false
	if str(res.get("status", "error")) != "ok":
		_set_busy(false)
		_set_status(str(res.get("error", "Не удалось удалить персонажа")))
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

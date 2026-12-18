extends SceneTree

const CHARACTER_SELECT_PATH := "res://character_select/character_select.tscn"
const MENU_PATH := "res://menu/menu.tscn"
const NAME_ERROR := "Имя: 2–32 символа, буквы, цифры и подчёркивание"
const UNAUTHORIZED_ERROR := "Сессия недействительна. Войдите снова."

const PATH_BOX := "CenterContainer/Panel/Margin/VBox/CharactersScroll/Characters"
const PATH_STATUS := "CenterContainer/Panel/Margin/VBox/Status"
const PATH_RETRY := "CenterContainer/Panel/Margin/VBox/RetryButton"
const PATH_NAME_INPUT := "CenterContainer/Panel/Margin/VBox/CreateRow/NameInput"
const PATH_CREATE_BUTTON := "CenterContainer/Panel/Margin/VBox/CreateRow/CreateButton"
const PATH_PLAY_BUTTON := "CenterContainer/Panel/Margin/VBox/Footer/PlayButton"

class MockApi:
	extends Node

	var server := TCPServer.new()
	var port: int = 0
	var clients: Array = []
	var expected_token: String = "valid-token"
	var characters: Array = []
	var next_id: int = 50
	var fetch_error: String = ""
	var delete_error: String = ""
	var delete_error_status: int = 0
	var fetch_requests: int = 0
	var create_requests: int = 0
	var delete_requests: Array[int] = []
	var last_create_name: String = ""
	var _name_regex: RegEx = RegEx.create_from_string("^[A-Za-zА-Яа-яЁё0-9_]{2,32}$")

	func start() -> int:
		if server.listen(0, "127.0.0.1") != OK:
			return 0
		port = server.get_local_port()
		return port

	func stop() -> void:
		server.stop()
		for c in clients:
			var peer: StreamPeerTCP = c["peer"]
			if peer != null:
				peer.disconnect_from_host()
		clients.clear()

	func _process(_delta: float) -> void:
		while server.is_connection_available():
			var peer := server.take_connection()
			peer.set_no_delay(true)
			clients.append({"peer": peer, "buf": PackedByteArray(), "handled": false})
		for i in range(clients.size() - 1, -1, -1):
			var c: Dictionary = clients[i]
			var peer: StreamPeerTCP = c["peer"]
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				clients.remove_at(i)
				continue
			if bool(c["handled"]):
				continue
			var avail := peer.get_available_bytes()
			if avail > 0:
				var res := peer.get_partial_data(avail)
				if int(res[0]) == OK:
					var buf: PackedByteArray = c["buf"]
					buf.append_array(res[1])
					c["buf"] = buf
			_process_http(c)

	func _find_header_end(buf: PackedByteArray) -> int:
		if buf.size() < 4:
			return -1
		for i in range(buf.size() - 3):
			if buf[i] == 13 and buf[i + 1] == 10 and buf[i + 2] == 13 and buf[i + 3] == 10:
				return i + 4
		return -1

	func _process_http(c: Dictionary) -> void:
		var buf: PackedByteArray = c["buf"]
		var end := _find_header_end(buf)
		if end < 0:
			return
		var header_text := buf.slice(0, end).get_string_from_utf8()
		var lines := header_text.split("\r\n")
		if lines.is_empty():
			return
		var parts := lines[0].split(" ")
		if parts.size() < 2:
			return
		var method := parts[0]
		var path := parts[1].split("?")[0]
		var headers := {}
		for j in range(1, lines.size()):
			var line := lines[j]
			var idx := line.find(":")
			if idx > 0:
				headers[line.substr(0, idx).strip_edges().to_lower()] = line.substr(idx + 1).strip_edges()
		var content_length := int(headers.get("content-length", "0"))
		if buf.size() < end + content_length:
			return
		var body := buf.slice(end, end + content_length).get_string_from_utf8()
		c["buf"] = buf.slice(end + content_length)
		c["handled"] = true
		_handle_request(c, method, path, headers, body)

	func _valid_name(character_name: String) -> bool:
		var found := _name_regex.search(character_name)
		return (
			found != null
			and found.get_start() == 0
			and found.get_end() == character_name.length()
		)

	func _handle_request(
		c: Dictionary,
		method: String,
		path: String,
		headers: Dictionary,
		body: String
	) -> void:
		var auth := str(headers.get("authorization", ""))
		if auth != "Bearer " + expected_token:
			_respond_json(c, 401, {"error": "Unauthorized"})
			return
		if path == "/api/characters":
			if method == "GET":
				fetch_requests += 1
				if fetch_error != "":
					_respond_json(c, 500, {"error": fetch_error})
					return
				_respond_json(c, 200, {
					"characters": characters.duplicate(true),
					"max_characters": 10,
				})
				return
			if method == "POST":
				create_requests += 1
				var data = JSON.parse_string(body)
				if typeof(data) != TYPE_DICTIONARY:
					_respond_json(c, 400, {"error": "Некорректные данные персонажа"})
					return
				var cname := str(data.get("name", "")).strip_edges()
				last_create_name = cname
				if cname == "blocked_by_server":
					_respond_json(c, 400, {"error": "Имя заблокировано модерацией"})
					return
				if not _valid_name(cname):
					_respond_json(c, 400, {"error": NAME_ERROR})
					return
				if cname == "taken":
					_respond_json(c, 409, {"error": "Имя персонажа уже занято"})
					return
				var character := {
					"id": next_id,
					"name": cname,
					"level": 1,
					"x": 0.0,
					"z": 0.0,
				}
				next_id += 1
				characters.append(character)
				_respond_json(c, 201, {"character": character})
				return
		if path.begins_with("/api/characters/") and method == "DELETE":
			var segments := path.split("/")
			var character_id := int(segments[3]) if segments.size() > 3 else -1
			delete_requests.append(character_id)
			if delete_error != "":
				var status := delete_error_status if delete_error_status > 0 else 409
				_respond_json(c, status, {"error": delete_error})
				return
			var index := -1
			for i in characters.size():
				if int(characters[i].get("id", -1)) == character_id:
					index = i
					break
			if index < 0:
				_respond_json(c, 404, {"error": "Персонаж не найден"})
				return
			characters.remove_at(index)
			_respond_json(c, 200, {"ok": true})
			return
		_respond_text(c, 404, "Not Found", "text/plain")

	func _respond_json(c: Dictionary, status: int, obj: Dictionary) -> void:
		_respond_text(c, status, JSON.stringify(obj), "application/json")

	func _respond_text(c: Dictionary, status: int, text: String, content_type: String) -> void:
		var body := text.to_utf8_buffer()
		var head := (
			"HTTP/1.1 %d %s\r\n" % [status, _status_text(status)] +
			"Content-Type: %s\r\n" % content_type +
			"Content-Length: %d\r\n" % body.size() +
			"Connection: close\r\n\r\n"
		)
		var out := head.to_utf8_buffer()
		out.append_array(body)
		(c["peer"] as StreamPeerTCP).put_data(out)

	func _status_text(status: int) -> String:
		match status:
			200: return "OK"
			201: return "Created"
			400: return "Bad Request"
			401: return "Unauthorized"
			404: return "Not Found"
			409: return "Conflict"
			500: return "Internal Server Error"
		return "Status"


var failures: Array[String] = []
var settings
var api
var flow
var mock: MockApi
var port: int = 0
var off_url: String = ""

func check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error(message)

func _wait_until(cond: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if cond.call():
			return true
		await process_frame
	return cond.call()

func _wait_scene(path: String, timeout: float) -> bool:
	return await _wait_until(
		func(): return current_scene != null and current_scene.scene_file_path == path,
		timeout
	)

func _character(character_id: int, character_name: String) -> Dictionary:
	return {
		"id": character_id,
		"name": character_name,
		"level": 1,
		"x": 0.0,
		"z": 0.0,
	}

func _reset_state(characters: Array) -> void:
	mock.expected_token = "valid-token"
	mock.characters = characters.duplicate(true)
	mock.next_id = 50
	mock.fetch_error = ""
	mock.delete_error = ""
	mock.delete_error_status = 0
	mock.fetch_requests = 0
	mock.create_requests = 0
	mock.delete_requests.clear()
	mock.last_create_name = ""
	api.token = "valid-token"
	api.account_name = "Hero"
	api.max_characters = 10
	settings.server_url = "http://127.0.0.1:%d" % port

func _open_select() -> Control:
	flow.last_error = ""
	flow.go_to_character_select()
	var opened := await _wait_scene(CHARACTER_SELECT_PATH, 2.0)
	check(opened, "экран выбора персонажа открыт")
	await process_frame
	return current_scene

func _wait_loaded(scene: Control) -> bool:
	return await _wait_until(
		func(): return not scene._busy and not scene.retry_button.visible,
		2.0
	)

func _select_button(box: VBoxContainer, index: int) -> Button:
	return box.get_child(index).get_child(0) as Button

func _delete_button(box: VBoxContainer, index: int) -> Button:
	return box.get_child(index).get_child(1) as Button

func _init() -> void:
	await process_frame
	settings = get_root().get_node("Settings")
	api = get_root().get_node("ApiClient")
	flow = get_root().get_node("GameFlow")
	api.request_timeout = 1.0
	api.probe_timeout = 0.5

	var off_server := TCPServer.new()
	off_server.listen(0, "127.0.0.1")
	off_url = "http://127.0.0.1:%d" % off_server.get_local_port()
	off_server.stop()

	mock = MockApi.new()
	get_root().add_child(mock)
	port = mock.start()
	check(port > 0, "mock server start")

	await _test_validation_and_create_errors()
	await _test_delete_confirmation_and_last_character()
	await _test_network_error_and_retry()
	await _test_refresh_error_after_delete()
	await _test_unauthorized_requests()

	mock.stop()
	mock.queue_free()
	if failures.is_empty():
		print("character_select_probe: OK")
		quit(0)
	else:
		print("character_select_probe: FAILED (%d) %s" % [failures.size(), str(failures)])
		quit(1)

func _test_validation_and_create_errors() -> void:
	_reset_state([_character(1, "Hero"), _character(2, "Маг_2")])
	var scene := await _open_select()
	check(await _wait_loaded(scene), "список персонажей загружен")
	var box: VBoxContainer = scene.get_node(PATH_BOX)
	var status: Label = scene.get_node(PATH_STATUS)
	var retry: Button = scene.get_node(PATH_RETRY)
	var name_input: LineEdit = scene.get_node(PATH_NAME_INPUT)
	var create_button: Button = scene.get_node(PATH_CREATE_BUTTON)
	var play_button: Button = scene.get_node(PATH_PLAY_BUTTON)

	check(not retry.visible, "кнопка повтора скрыта при успехе")
	check(box.get_child_count() == 10, "список отрисован")

	for valid_name in ["Ab", "Герой_1", "Ёжик", "a".repeat(32), "Я".repeat(32), "123_"]:
		check(scene._is_valid_name(valid_name), "валидное имя отклонено: %s" % valid_name)
	for invalid_name in ["a", "", " a", "a b", "a-b", "a!", "é", "a".repeat(33), "Я".repeat(33), "ab\n"]:
		check(not scene._is_valid_name(invalid_name), "невалидное имя принято: %s" % invalid_name.c_escape())

	var create_before: int = mock.create_requests
	name_input.text = "a!"
	create_button.pressed.emit()
	await process_frame
	check(status.text == NAME_ERROR, "текст валидации имени: %s" % status.text)
	check(mock.create_requests == create_before, "невалидное имя не отправляется на сервер")

	name_input.text = "  Новый_1  "
	create_button.pressed.emit()
	check(
		await _wait_until(
			func(): return mock.create_requests == create_before + 1 and not scene._busy,
			2.0
		),
		"создание персонажа"
	)
	check(mock.last_create_name == "Новый_1", "имя обрезано перед отправкой: %s" % mock.last_create_name)
	check(scene._selected_id == 50 and not play_button.disabled, "новый персонаж выбран")
	check(scene._find_character(50) != null, "новый персонаж есть в списке")
	check(name_input.text == "" and status.text == "", "после создания поле очищено")

	name_input.text = "taken"
	create_button.pressed.emit()
	check(
		await _wait_until(
			func(): return status.text == "Имя персонажа уже занято" and not create_button.disabled,
			2.0
		),
		"ошибка сервера 409 показана дословно: %s" % status.text
	)

	name_input.text = "blocked_by_server"
	create_button.pressed.emit()
	check(
		await _wait_until(
			func(): return status.text == "Имя заблокировано модерацией" and not create_button.disabled,
			2.0
		),
		"ошибка сервера 400 показана дословно: %s" % status.text
	)

func _test_delete_confirmation_and_last_character() -> void:
	_reset_state([_character(1, "Hero"), _character(2, "Маг_2")])
	var scene := await _open_select()
	check(await _wait_loaded(scene), "список для удаления загружен")
	var box: VBoxContainer = scene.get_node(PATH_BOX)
	var status: Label = scene.get_node(PATH_STATUS)
	var retry: Button = scene.get_node(PATH_RETRY)
	var play_button: Button = scene.get_node(PATH_PLAY_BUTTON)
	var create_button: Button = scene.get_node(PATH_CREATE_BUTTON)
	var dialog: ConfirmationDialog = scene.get_node("DeleteDialog")

	_select_button(box, 0).pressed.emit()
	await process_frame
	check(scene._selected_id == 1 and not play_button.disabled, "персонаж выбран")

	_delete_button(box, 0).pressed.emit()
	await process_frame
	check(dialog.visible, "диалог подтверждения открыт")
	check(dialog.dialog_text.contains("Hero"), "диалог содержит имя: %s" % dialog.dialog_text)
	check(dialog.dialog_text.contains("Удалить"), "диалог спрашивает об удалении: %s" % dialog.dialog_text)
	check(mock.delete_requests.is_empty(), "один клик не удаляет персонажа")
	check(scene._characters.size() == 2, "список не изменился до подтверждения")
	check(scene._selected_id == 1 and not play_button.disabled, "выбор сохранён до подтверждения")

	dialog.get_cancel_button().pressed.emit()
	await process_frame
	check(not dialog.visible, "диалог закрыт после отмены")
	check(mock.delete_requests.is_empty(), "отмена не отправляет удаление")
	check(scene._characters.size() == 2, "отмена не меняет список")
	check(scene._selected_id == 1 and not play_button.disabled, "отмена не меняет выбор")

	_delete_button(box, 0).pressed.emit()
	await process_frame
	check(dialog.visible, "диалог открыт повторно")
	dialog.get_ok_button().pressed.emit()
	check(
		await _wait_until(
			func(): return mock.delete_requests.size() == 1 and mock.delete_requests[0] == 1,
			2.0
		),
		"подтверждение отправляет удаление"
	)
	check(
		await _wait_until(
			func(): return not scene._busy and scene._characters.size() == 1,
			2.0
		),
		"список обновлён после удаления"
	)
	check(scene._selected_id == -1 and play_button.disabled, "выбор сброшен после удаления выбранного")
	check(status.text == "" and not retry.visible, "статус очищен после успешного обновления")

	_select_button(box, 0).pressed.emit()
	await process_frame
	check(scene._selected_id == 2 and not play_button.disabled, "выбран оставшийся персонаж")
	_delete_button(box, 0).pressed.emit()
	await process_frame
	dialog.get_ok_button().pressed.emit()
	check(
		await _wait_until(func(): return mock.delete_requests.size() == 2, 2.0),
		"удаление последнего персонажа отправлено"
	)
	check(
		await _wait_until(
			func(): return not scene._busy and scene._characters.is_empty(),
			2.0
		),
		"список пуст после удаления последнего персонажа"
	)
	check(scene._selected_id == -1 and play_button.disabled, "Play заблокирован после удаления последнего")
	check(box.get_child_count() == 10 and box.get_child(0) is Label, "показаны пустые слоты")
	check(not create_button.disabled, "создание доступно после удаления последнего")
	check(status.text == "" and not retry.visible, "интерфейс консистентен после удаления последнего")

func _test_network_error_and_retry() -> void:
	_reset_state([_character(1, "Hero")])
	settings.server_url = off_url
	api.request_timeout = 0.4
	var scene := await _open_select()
	check(
		await _wait_until(
			func(): return not scene._busy and scene.retry_button.visible,
			2.0
		),
		"ошибка сети показывает кнопку повтора"
	)
	var box: VBoxContainer = scene.get_node(PATH_BOX)
	var status: Label = scene.get_node(PATH_STATUS)
	var retry: Button = scene.get_node(PATH_RETRY)
	var play_button: Button = scene.get_node(PATH_PLAY_BUTTON)
	var create_button: Button = scene.get_node(PATH_CREATE_BUTTON)
	var name_input: LineEdit = scene.get_node(PATH_NAME_INPUT)

	check(status.text.contains("Не удалось подключиться"), "сетевая ошибка отображена: %s" % status.text)
	check(retry.visible and not retry.disabled, "кнопка повтора доступна")
	check(scene._selected_id == -1 and play_button.disabled, "Play заблокирован при ошибке сети")
	check(box.get_child_count() == 0, "устаревший список очищен при ошибке сети")
	check(create_button.disabled and not name_input.editable, "создание заблокировано до загрузки")

	settings.server_url = "http://127.0.0.1:%d" % port
	retry.pressed.emit()
	check(
		await _wait_until(
			func(): return not scene._busy and scene._characters.size() == 1,
			2.0
		),
		"повтор загружает список"
	)
	check(not retry.visible and status.text == "", "после успеха повтор скрыт, ошибка очищена")
	check(not create_button.disabled and name_input.editable, "создание доступно после успеха")
	check(play_button.disabled, "Play остаётся заблокирован без выбора")

func _test_refresh_error_after_delete() -> void:
	_reset_state([_character(7, "Потерянный")])
	var scene := await _open_select()
	check(await _wait_loaded(scene), "список для сценария ошибки refresh загружен")
	var box: VBoxContainer = scene.get_node(PATH_BOX)
	var status: Label = scene.get_node(PATH_STATUS)
	var retry: Button = scene.get_node(PATH_RETRY)
	var play_button: Button = scene.get_node(PATH_PLAY_BUTTON)
	var create_button: Button = scene.get_node(PATH_CREATE_BUTTON)
	var name_input: LineEdit = scene.get_node(PATH_NAME_INPUT)
	var dialog: ConfirmationDialog = scene.get_node("DeleteDialog")

	_select_button(box, 0).pressed.emit()
	await process_frame
	mock.fetch_error = "Сбой загрузки"
	_delete_button(box, 0).pressed.emit()
	await process_frame
	dialog.get_ok_button().pressed.emit()
	check(
		await _wait_until(
			func(): return not scene._busy and status.text.contains("Сбой загрузки"),
			2.0
		),
		"ошибка refresh после удаления отображена: %s" % status.text
	)
	check(mock.delete_requests.size() == 1, "удаление выполнено до ошибки refresh")
	check(scene._characters.is_empty(), "список очищен при ошибке refresh")
	check(scene._selected_id == -1 and play_button.disabled, "выбор сброшен при ошибке refresh")
	check(box.get_child_count() == 0, "строки списка удалены при ошибке refresh")
	check(retry.visible and not retry.disabled, "кнопка повтора при ошибке refresh")
	check(create_button.disabled and not name_input.editable, "создание заблокировано при ошибке refresh")

	mock.fetch_error = ""
	retry.pressed.emit()
	check(
		await _wait_until(
			func(): return not scene._busy and not retry.visible,
			2.0
		),
		"повтор после ошибки refresh выполнен"
	)
	check(scene._characters.is_empty(), "после повтора список пуст (персонаж был удалён)")
	check(play_button.disabled and status.text == "", "после повтора состояние консистентно")
	check(not create_button.disabled and name_input.editable, "создание доступно после повтора")

func _test_unauthorized_requests() -> void:
	_reset_state([_character(1, "Hero")])
	var scene := await _open_select()
	check(await _wait_loaded(scene), "401 fetch: список загружен")
	mock.expected_token = "other-token"
	scene._refresh()
	check(await _wait_scene(MENU_PATH, 2.0), "401 fetch: возврат в меню")
	await process_frame
	check(api.token == "" and api.account_name == "", "401 fetch: сессия очищена")
	check(flow.state == flow.State.MENU, "401 fetch: состояние MENU")
	check(
		(current_scene.get_node("Status") as Label).text == UNAUTHORIZED_ERROR,
		"401 fetch: текст ошибки в меню: %s" % (current_scene.get_node("Status") as Label).text
	)

	_reset_state([_character(1, "Hero")])
	scene = await _open_select()
	check(await _wait_loaded(scene), "401 create: список загружен")
	mock.expected_token = "other-token"
	var name_input: LineEdit = scene.get_node(PATH_NAME_INPUT)
	var create_button: Button = scene.get_node(PATH_CREATE_BUTTON)
	name_input.text = "Новый"
	create_button.pressed.emit()
	check(await _wait_scene(MENU_PATH, 2.0), "401 create: возврат в меню")
	await process_frame
	check(api.token == "" and api.account_name == "", "401 create: сессия очищена")
	check(
		(current_scene.get_node("Status") as Label).text == UNAUTHORIZED_ERROR,
		"401 create: текст ошибки в меню: %s" % (current_scene.get_node("Status") as Label).text
	)

	_reset_state([_character(3, "Удаляемый")])
	scene = await _open_select()
	check(await _wait_loaded(scene), "401 delete: список загружен")
	var box: VBoxContainer = scene.get_node(PATH_BOX)
	var dialog: ConfirmationDialog = scene.get_node("DeleteDialog")
	_select_button(box, 0).pressed.emit()
	await process_frame
	_delete_button(box, 0).pressed.emit()
	await process_frame
	mock.expected_token = "other-token"
	dialog.get_ok_button().pressed.emit()
	check(await _wait_scene(MENU_PATH, 2.0), "401 delete: возврат в меню")
	await process_frame
	check(api.token == "" and api.account_name == "", "401 delete: сессия очищена")
	check(
		(current_scene.get_node("Status") as Label).text == UNAUTHORIZED_ERROR,
		"401 delete: текст ошибки в меню: %s" % (current_scene.get_node("Status") as Label).text
	)
	check(mock.delete_requests.is_empty(), "401 delete: запрос отклонён до удаления")

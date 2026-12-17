extends Node

const DEFAULT_TIMEOUT := 8.0
const CHUNK_TIMEOUT := 8.0
const PROBE_TIMEOUT := 3.0

var request_timeout: float = DEFAULT_TIMEOUT
var chunk_timeout: float = CHUNK_TIMEOUT
var probe_timeout: float = PROBE_TIMEOUT
var _chunk_requests := {}
var _next_chunk_request_id := 0

var token: String = ""
var account_name: String = ""
var max_characters: int = 10

func _auth_headers(extra: Array = []) -> PackedStringArray:
	var headers := PackedStringArray()
	for h in extra:
		headers.append(str(h))
	if token != "":
		headers.append("Authorization: Bearer " + token)
	return headers

func _error_result(kind: String, code: int, data: Dictionary, message: String) -> Dictionary:
	return {
		"status": "error",
		"kind": kind,
		"code": code,
		"data": data,
		"message": message,
	}

func _read_json(text: String) -> Dictionary:
	if text.strip_edges() == "":
		return {"ok": true, "data": {}}
	var parser := JSON.new()
	if parser.parse(text) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return {"ok": false, "data": {}}
	return {"ok": true, "data": parser.data}

func _decode_http(result_code: int, response_code: int, body: PackedByteArray) -> Dictionary:
	if result_code != HTTPRequest.RESULT_SUCCESS:
		if result_code == HTTPRequest.RESULT_TIMEOUT:
			return _error_result(
				"timeout", 0, {}, "Сервер не отвечает. Попробуйте ещё раз."
			)
		return _error_result(
			"network", 0, {}, "Не удалось подключиться к серверу. Проверьте адрес и соединение."
		)

	var text := body.get_string_from_utf8()
	var parsed := _read_json(text)
	var data: Dictionary = parsed.data
	var server_message := str(data.get("error", "")).strip_edges()

	if response_code >= 200 and response_code < 300:
		if not bool(parsed.ok):
			return _error_result(
				"invalid_response", response_code, {}, "Сервер вернул некорректный ответ."
			)
		return {
			"status": "ok",
			"kind": "",
			"code": response_code,
			"data": data,
			"message": "",
		}

	if response_code == 400:
		var message := server_message if server_message != "" else "Сервер отклонил запрос."
		return _error_result("client", response_code, data, message)
	if response_code == 401:
		var message := server_message if server_message != "" else "Сессия недействительна. Войдите снова."
		if message == "Unauthorized":
			message = "Сессия недействительна. Войдите снова."
		return _error_result("unauthorized", response_code, data, message)
	if response_code == 403:
		var message := server_message if server_message != "" else "Доступ запрещён."
		return _error_result("forbidden", response_code, data, message)
	if response_code == 404:
		var message := server_message if server_message != "" else "Запрошенный ресурс не найден."
		return _error_result("not_found", response_code, data, message)
	if response_code == 408:
		var message := server_message if server_message != "" else "Сервер не ответил вовремя."
		return _error_result("timeout", response_code, data, message)
	if response_code == 409:
		var message := server_message if server_message != "" else "Конфликт состояния. Попробуйте ещё раз."
		return _error_result("conflict", response_code, data, message)
	if response_code == 429:
		var message := server_message if server_message != "" else "Слишком много запросов. Попробуйте позже."
		return _error_result("rate_limited", response_code, data, message)
	if response_code >= 500:
		var message := "Ошибка сервера (HTTP %d). Попробуйте позже." % response_code
		if server_message != "":
			message = "Ошибка сервера (HTTP %d): %s" % [response_code, server_message]
		return _error_result("server", response_code, data, message)
	var message := server_message if server_message != "" else "Ошибка запроса (HTTP %d)." % response_code
	return _error_result("http", response_code, data, message)

func _request(
	method: int,
	path: String,
	body: Dictionary = {},
	auth: bool = false,
	timeout_sec: float = -1.0
) -> Dictionary:
	var url := Settings.build_http_url(path)
	var extra_headers := ["Content-Type: application/json"]
	var headers := _auth_headers(extra_headers) if auth else PackedStringArray(extra_headers)
	var body_text := ""
	if not body.is_empty():
		body_text = JSON.stringify(body)

	var http := HTTPRequest.new()
	http.timeout = timeout_sec if timeout_sec > 0.0 else request_timeout
	add_child(http)
	var err := http.request(url, headers, method, body_text)
	if err != OK:
		http.queue_free()
		return _error_result(
			"network", 0, {}, "Не удалось подключиться к серверу. Проверьте адрес и соединение."
		)

	var result = await http.request_completed
	if not is_instance_valid(http):
		return _error_result("network", 0, {}, "Соединение прервано.")
	http.queue_free()
	if typeof(result) != TYPE_ARRAY or result.size() < 4:
		return _error_result("network", 0, {}, "Соединение прервано.")
	return _decode_http(int(result[0]), int(result[1]), result[3] as PackedByteArray)

func login(username: String, password: String) -> Dictionary:
	var res: Dictionary = await _request(HTTPClient.METHOD_POST, "/api/login", {
		"username": username,
		"password": password,
	})
	if str(res.get("status", "error")) != "ok":
		push_warning("HTTP ошибка входа: %d | %s" % [int(res.get("code", 0)), str(res.get("kind", ""))])
		return {
			"status": "error",
			"message": "login_failed",
			"kind": str(res.get("kind", "network")),
			"error": str(res.get("message", "Не удалось войти. Попробуйте ещё раз.")),
		}

	var data: Dictionary = res.data
	var new_token := str(data.get("token", ""))
	if new_token == "":
		return {
			"status": "error",
			"message": "login_failed",
			"kind": "invalid_response",
			"error": "Сервер вернул некорректный ответ. Попробуйте ещё раз.",
		}
	token = new_token
	account_name = str(data.get("username", username))
	max_characters = int(data.get("max_characters", 10))
	return {"status": "success", "message": "login_successful"}

func fetch_characters() -> Dictionary:
	var res: Dictionary = await _request(HTTPClient.METHOD_GET, "/api/characters", {}, true)
	if str(res.get("status", "error")) != "ok":
		return {
			"status": "error",
			"kind": str(res.get("kind", "network")),
			"error": str(res.get("message", "Не удалось загрузить персонажей.")),
		}
	var list = res.data.get("characters", [])
	max_characters = int(res.data.get("max_characters", max_characters))
	return {"status": "ok", "characters": list if typeof(list) == TYPE_ARRAY else []}

func create_character(character_name: String) -> Dictionary:
	var res: Dictionary = await _request(HTTPClient.METHOD_POST, "/api/characters", {
		"name": character_name,
	}, true)
	if str(res.get("status", "error")) != "ok":
		return {
			"status": "error",
			"kind": str(res.get("kind", "network")),
			"error": str(res.get("message", "Не удалось создать персонажа.")),
		}
	return {"status": "ok", "character": res.data.get("character", {})}

func delete_character(character_id: int) -> Dictionary:
	var res: Dictionary = await _request(
		HTTPClient.METHOD_DELETE,
		"/api/characters/%d" % character_id,
		{},
		true
	)
	if str(res.get("status", "error")) != "ok":
		return {
			"status": "error",
			"kind": str(res.get("kind", "network")),
			"error": str(res.get("message", "Не удалось удалить персонажа.")),
		}
	return {"status": "ok"}

func logout(all_sessions: bool = false) -> void:
	if token != "":
		await _request(HTTPClient.METHOD_POST, "/api/logout", {"all": all_sessions}, true)
	clear_session()

func clear_session() -> void:
	token = ""
	account_name = ""
	max_characters = 10

func _decode_chunk(result_code: int, response_code: int, body: PackedByteArray) -> Dictionary:
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return {"status": "error", "code": 0}
	if response_code == 404:
		return {"status": "missing", "code": 404}
	if response_code != 200:
		return {"status": "error", "code": response_code}
	var parsed := _read_json(body.get_string_from_utf8())
	if not bool(parsed.ok):
		return {"status": "error", "code": response_code}
	if body.get_string_from_utf8().strip_edges() == "":
		return {"status": "error", "code": response_code}
	return {"status": "ok", "code": 200, "chunk": parsed.data}

func request_chunk(cx: int, cz: int, on_done: Callable) -> int:
	_next_chunk_request_id += 1
	var request_id := _next_chunk_request_id
	var http := HTTPRequest.new()
	http.timeout = chunk_timeout
	add_child(http)
	_chunk_requests[request_id] = {"http": http, "callback": on_done}
	http.request_completed.connect(_on_chunk_request_completed.bind(request_id))

	var url := Settings.build_http_url("/api/chunk/%d/%d" % [cx, cz])
	var headers := PackedStringArray()
	if token != "":
		headers.append("Authorization: Bearer " + token)
	var err := http.request(url, headers)
	if err != OK:
		call_deferred("_fail_chunk_request", request_id)
	return request_id

func cancel_chunk_request(request_id: int) -> void:
	if not _chunk_requests.has(request_id):
		return
	var record: Dictionary = _chunk_requests[request_id]
	_chunk_requests.erase(request_id)
	var http = record.get("http")
	if http != null and is_instance_valid(http):
		http.cancel_request()
		http.queue_free()

func _fail_chunk_request(request_id: int) -> void:
	_finish_chunk_request(request_id, {"status": "error", "code": 0})

func _on_chunk_request_completed(
	result_code: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray,
	request_id: int
) -> void:
	if not _chunk_requests.has(request_id):
		return
	_finish_chunk_request(
		request_id, _decode_chunk(result_code, response_code, body)
	)

func _finish_chunk_request(request_id: int, res: Dictionary) -> void:
	if not _chunk_requests.has(request_id):
		return
	var record: Dictionary = _chunk_requests[request_id]
	_chunk_requests.erase(request_id)
	var http = record.get("http")
	if http != null and is_instance_valid(http):
		http.queue_free()
	var callback: Callable = record.get("callback", Callable())
	if callback.is_valid():
		callback.call(res)

func fetch_chunk(cx: int, cz: int) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = chunk_timeout
	add_child(http)
	var url := Settings.build_http_url("/api/chunk/%d/%d" % [cx, cz])
	var headers := PackedStringArray()
	if token != "":
		headers.append("Authorization: Bearer " + token)
	var err := http.request(url, headers)
	if err != OK:
		http.queue_free()
		return {"status": "error", "code": 0}

	var result = await http.request_completed
	http.queue_free()
	return _decode_chunk(int(result[0]), int(result[1]), result[3] as PackedByteArray)

func probe_websocket(character_id: String) -> Dictionary:
	var url := Settings.build_http_url("/ws")
	var headers := _auth_headers()
	if character_id != "":
		headers.append("X-Character-Id: " + character_id)
	var http := HTTPRequest.new()
	http.timeout = probe_timeout
	add_child(http)
	var err := http.request(url, headers, HTTPClient.METHOD_GET)
	if err != OK:
		http.queue_free()
		return _error_result(
			"network", 0, {}, "Не удалось подключиться к серверу. Проверьте адрес и соединение."
		)

	var result = await http.request_completed
	if not is_instance_valid(http):
		return _error_result("network", 0, {}, "Соединение прервано.")
	http.queue_free()
	if typeof(result) != TYPE_ARRAY or result.size() < 4:
		return _error_result("network", 0, {}, "Соединение прервано.")

	var result_code := int(result[0])
	if result_code != HTTPRequest.RESULT_SUCCESS:
		if result_code == HTTPRequest.RESULT_TIMEOUT:
			return _error_result("timeout", 0, {}, "Сервер не отвечает. Попробуйте ещё раз.")
		return _error_result(
			"network", 0, {}, "Не удалось подключиться к серверу. Проверьте адрес и соединение."
		)

	var response_code := int(result[1])
	var body_text := (result[3] as PackedByteArray).get_string_from_utf8().strip_edges()
	if response_code == 401:
		return _error_result("unauthorized", 401, {}, "Сессия истекла. Войдите снова.")
	if response_code == 409:
		return _error_result("conflict", 409, {}, "Персонаж уже в игре на другом подключении.")
	if response_code == 400:
		var lower := body_text.to_lower()
		if lower.contains("character required"):
			return _error_result("character", 400, {}, "Персонаж не найден или недоступен.")
		if lower.contains("upgrade") or lower.contains("websocket"):
			return {"status": "ok", "kind": "", "code": 400, "data": {}, "message": ""}
		return _error_result("client", 400, {}, "Сервер отклонил запрос.")
	if response_code == 404:
		return _error_result(
			"handshake", 404, {}, "Сервер не поддерживает WebSocket-подключение (HTTP 404)."
		)
	if response_code >= 500:
		return _error_result(
			"server", response_code, {}, "Ошибка сервера (HTTP %d). Попробуйте позже." % response_code
		)
	if response_code >= 200 and response_code < 300:
		return {"status": "ok", "kind": "", "code": response_code, "data": {}, "message": ""}
	return _error_result(
		"handshake", response_code, {}, "Не удалось подключиться к серверу (HTTP %d)." % response_code
	)

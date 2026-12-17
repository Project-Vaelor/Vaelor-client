extends Node

var _http_request: HTTPRequest
var _chunk_requests := {}
var _next_chunk_request_id := 0

var token: String = ""
var account_name: String = ""
var max_characters: int = 10

func _ready() -> void:
	_http_request = HTTPRequest.new()
	_http_request.timeout = 15.0
	add_child(_http_request)

func _auth_headers(extra: Array = []) -> PackedStringArray:
	var headers := PackedStringArray()
	for h in extra:
		headers.append(str(h))
	if token != "":
		headers.append("Authorization: Bearer " + token)
	return headers

func _request(method: int, path: String, body: Dictionary = {}, auth: bool = false) -> Dictionary:
	var url := Settings.build_http_url(path)
	var extra_headers := ["Content-Type: application/json"]
	var headers := _auth_headers(extra_headers) if auth else PackedStringArray(extra_headers)
	var body_text := ""
	if not body.is_empty():
		body_text = JSON.stringify(body)

	var err := _http_request.request(url, headers, method, body_text)
	if err != OK:
		return {"status": "error", "code": 0, "data": {}}

	var result = await _http_request.request_completed
	var response_code := int(result[1])
	var text := (result[3] as PackedByteArray).get_string_from_utf8()
	var data = {}
	if text != "":
		var parsed = JSON.parse_string(text)
		if typeof(parsed) == TYPE_DICTIONARY:
			data = parsed
	var ok := int(result[0]) == HTTPRequest.RESULT_SUCCESS and response_code >= 200 and response_code < 300
	return {
		"status": "ok" if ok else "error",
		"code": response_code,
		"data": data,
	}

func login(username: String, password: String) -> Dictionary:
	var res := await _request(HTTPClient.METHOD_POST, "/api/login", {
		"username": username,
		"password": password,
	})
	if res.status != "ok":
		push_warning("HTTP ошибка входа: %d | %s" % [res.code, str(res.data)])
		return {"status": "error", "message": "login_failed"}

	var data: Dictionary = res.data
	token = str(data.get("token", ""))
	account_name = str(data.get("username", username))
	max_characters = int(data.get("max_characters", 10))
	return {"status": "success", "message": "login_successful"}

func fetch_characters() -> Dictionary:
	var res := await _request(HTTPClient.METHOD_GET, "/api/characters", {}, true)
	if res.status != "ok":
		return {
			"status": "error",
			"error": str(res.data.get("error", "Не удалось загрузить персонажей")),
		}
	var list = res.data.get("characters", [])
	max_characters = int(res.data.get("max_characters", max_characters))
	return {"status": "ok", "characters": list if typeof(list) == TYPE_ARRAY else []}

func create_character(character_name: String) -> Dictionary:
	var res := await _request(HTTPClient.METHOD_POST, "/api/characters", {
		"name": character_name,
	}, true)
	if res.status != "ok":
		return {
			"status": "error",
			"error": str(res.data.get("error", "Не удалось создать персонажа")),
		}
	return {"status": "ok", "character": res.data.get("character", {})}

func delete_character(character_id: int) -> Dictionary:
	var res := await _request(
		HTTPClient.METHOD_DELETE,
		"/api/characters/%d" % character_id,
		{},
		true
	)
	if res.status != "ok":
		return {
			"status": "error",
			"error": str(res.data.get("error", "Не удалось удалить персонажа")),
		}
	return {"status": "ok"}

func logout(all_sessions: bool = false) -> void:
	if token != "":
		await _request(HTTPClient.METHOD_POST, "/api/logout", {"all": all_sessions}, true)
	_clear_session()

func _clear_session() -> void:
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
	var data = JSON.parse_string(body.get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		return {"status": "error", "code": response_code}
	return {"status": "ok", "code": 200, "chunk": data}

func request_chunk(cx: int, cz: int, on_done: Callable) -> int:
	_next_chunk_request_id += 1
	var request_id := _next_chunk_request_id
	var http := HTTPRequest.new()
	http.timeout = 15.0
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
	http.timeout = 15.0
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

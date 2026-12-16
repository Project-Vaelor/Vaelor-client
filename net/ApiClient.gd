extends Node

var _http_request: HTTPRequest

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
		return {"status": "error"}

	var result = await http.request_completed
	http.queue_free()

	var response_code: int = result[1]
	if int(result[0]) != HTTPRequest.RESULT_SUCCESS:
		return {"status": "error"}
	if response_code == 404:
		return {"status": "missing"}
	if response_code != 200:
		return {"status": "error"}

	var data = JSON.parse_string((result[3] as PackedByteArray).get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		return {"status": "error"}
	return {"status": "ok", "chunk": data}

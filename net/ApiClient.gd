extends Node

var _http_request: HTTPRequest

var token: String

func _ready() -> void:
	_http_request = HTTPRequest.new()
	add_child(_http_request)

func login(username: String, password: String) -> Dictionary:
	var url = "http://" + Settings.server_url + "/api/login"
	var headers = ["Content-Type: application/json"]
	var body = JSON.stringify({"username": username, "password": password})

	_http_request.request(url, headers, HTTPClient.METHOD_POST, body)

	var result = await _http_request.request_completed
	var response_code = result[1]
	var body_data = result[3].get_string_from_utf8()

	if response_code == 200:
		var _data = JSON.parse_string(body_data)
		token = _data.get("token")
		return {"status": "success", "message": "login_successful"}
	push_warning("HTTP ошибка входа: %d | %s" % [response_code, body_data])
	return {"status": "error", "message": "login_failed"}

func fetch_chunk(cx: int, cz: int) -> Dictionary:
	var http := HTTPRequest.new()
	add_child(http)
	var url = "http://%s/api/chunk/%d/%d" % [Settings.server_url, cx, cz]
	var err := http.request(url, ["Authorization: " + token])
	if err != OK:
		http.queue_free()
		return {"status": "error"}

	var result = await http.request_completed
	http.queue_free()

	var response_code: int = result[1]
	if response_code == 404:
		return {"status": "missing"}
	if response_code != 200:
		return {"status": "error"}

	var data = JSON.parse_string((result[3] as PackedByteArray).get_string_from_utf8())
	if typeof(data) != TYPE_DICTIONARY:
		return {"status": "error"}
	return {"status": "ok", "chunk": data}

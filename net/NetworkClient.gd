extends Node

signal connected
signal disconnected(reason: String)
signal message(packet: Dictionary)

const DEFAULT_CONNECT_TIMEOUT := 5.0
const DEFAULT_HEARTBEAT_INTERVAL := 5.0
const DEFAULT_RECEIVE_TIMEOUT := 8.0

var connect_timeout: float = DEFAULT_CONNECT_TIMEOUT
var heartbeat_interval: float = DEFAULT_HEARTBEAT_INTERVAL
var receive_timeout: float = DEFAULT_RECEIVE_TIMEOUT
var last_error_kind: String = ""

var _websocket: WebSocketPeer
var _state: int = 0
var _connect_elapsed: float = 0.0
var _receive_elapsed: float = 0.0
var _connection_id: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func connect_to_server() -> void:
	close()
	var generation := _connection_id
	last_error_kind = ""
	_state = 1
	_connect_elapsed = 0.0
	_receive_elapsed = 0.0

	var probe: Dictionary = await ApiClient.probe_websocket(GameFlow.character_id)
	if generation != _connection_id or _state != 1:
		return
	if str(probe.get("status", "error")) != "ok":
		var reason := str(probe.get("message", ""))
		if reason == "":
			reason = "Не удалось подключиться к серверу."
		_emit_disconnect(generation, reason, str(probe.get("kind", "network")))
		return

	_websocket = WebSocketPeer.new()
	_websocket.heartbeat_interval = heartbeat_interval
	var headers := PackedStringArray()
	if ApiClient.token != "":
		headers.append("Authorization: Bearer " + ApiClient.token)
	if GameFlow.character_id != "":
		headers.append("X-Character-Id: " + GameFlow.character_id)
	_websocket.handshake_headers = headers
	var err := _websocket.connect_to_url(Settings.get_ws_url())
	if err != OK:
		_websocket = null
		_state = 3
		last_error_kind = "network"
		call_deferred("_emit_disconnect", generation, "Не удалось начать подключение к серверу.", "network")
		return
	_connect_elapsed = 0.0
	_receive_elapsed = 0.0

func close() -> void:
	_connection_id += 1
	if _websocket != null:
		_websocket.close(1000, "")
	_websocket = null
	_state = 0
	_connect_elapsed = 0.0
	_receive_elapsed = 0.0
	last_error_kind = ""

func is_online() -> bool:
	return _state == 2

func send(packet: Dictionary) -> void:
	if _state != 2 or _websocket == null:
		return
	_websocket.send_text(JSON.stringify(packet))

func _emit_disconnect(generation: int, reason: String, kind: String) -> void:
	if generation != _connection_id:
		return
	_state = 3
	last_error_kind = kind
	disconnected.emit(reason)

func _drop_connection(reason: String, kind: String) -> void:
	if _state != 2:
		return
	_state = 3
	var ws := _websocket
	_websocket = null
	if ws != null:
		ws.close(1000, "")
	last_error_kind = kind
	disconnected.emit(reason)

func _diagnose_handshake_failure(generation: int) -> void:
	if generation != _connection_id:
		return
	var res: Dictionary = await ApiClient.probe_websocket(GameFlow.character_id)
	if generation != _connection_id:
		return
	var kind := str(res.get("kind", "network"))
	var message := str(res.get("message", ""))
	if str(res.get("status", "error")) == "ok":
		kind = "handshake"
		message = "Не удалось установить WebSocket-соединение с сервером."
	elif message == "":
		message = "Не удалось установить WebSocket-соединение с сервером."
	_emit_disconnect(generation, message, kind)

func _process(delta: float) -> void:
	if _websocket == null:
		return

	_websocket.poll()
	var ws_state := _websocket.get_ready_state()

	if _state == 1:
		_connect_elapsed += delta
	elif _state == 2:
		_receive_elapsed += delta

	if ws_state == WebSocketPeer.STATE_OPEN:
		if _state != 2:
			_state = 2
			_receive_elapsed = 0.0
			connected.emit()
			if _websocket == null:
				return
		var got_packet := false
		while _websocket.get_available_packet_count() > 0:
			got_packet = true
			var packet := _websocket.get_packet()
			if not _websocket.was_string_packet():
				continue
			var data = JSON.parse_string(packet.get_string_from_utf8())
			if typeof(data) != TYPE_DICTIONARY:
				continue
			message.emit(data)
			if _websocket == null or _state != 2:
				return
		if got_packet:
			_receive_elapsed = 0.0
		elif _receive_elapsed >= receive_timeout:
			_drop_connection("Соединение с сервером потеряно: сервер не отвечает.", "timeout")
		return

	if ws_state == WebSocketPeer.STATE_CLOSED:
		var prev := _state
		var generation := _connection_id
		var close_code := _websocket.get_close_code()
		var close_reason := _websocket.get_close_reason()
		_websocket = null
		if prev == 1:
			_state = 3
			_diagnose_handshake_failure(generation)
		elif prev == 2:
			_state = 3
			var reason := "Соединение с сервером потеряно."
			if close_reason != "":
				reason += " " + close_reason
			elif close_code > 0:
				reason += " (код %d)" % close_code
			last_error_kind = "network"
			disconnected.emit(reason)
		return

	if _state == 1 and _connect_elapsed >= connect_timeout:
		var generation := _connection_id
		var ws := _websocket
		_websocket = null
		_state = 3
		if ws != null:
			ws.close(1000, "")
		_diagnose_handshake_failure(generation)

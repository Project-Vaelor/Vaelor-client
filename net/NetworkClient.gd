extends Node

signal connected
signal disconnected(reason: String)
signal message(packet: Dictionary)

const CONNECT_TIMEOUT := 5.0

var _websocket: WebSocketPeer
var _state: int = 0
var _connect_time: float = 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func connect_to_server() -> void:
	close()
	_websocket = WebSocketPeer.new()
	var headers := PackedStringArray()
	if ApiClient.token != "":
		headers.append("Authorization: Bearer " + ApiClient.token)
	if GameFlow.character_id != "":
		headers.append("X-Character-Id: " + GameFlow.character_id)
	_websocket.handshake_headers = headers
	var err := _websocket.connect_to_url(Settings.get_ws_url())
	if err != OK:
		_state = 3
		disconnected.emit("Не удалось начать подключение")
		return
	_state = 1
	_connect_time = Time.get_ticks_msec() / 1000.0

func close() -> void:
	if _websocket:
		_websocket.close()
	_websocket = null
	_state = 0

func is_online() -> bool:
	return _state == 2

func send(message: Dictionary) -> void:
	if _state != 2 or _websocket == null:
		return
	_websocket.send_text(JSON.stringify(message))

func _process(_delta: float) -> void:
	if _websocket == null:
		return

	_websocket.poll()
	var ws_state := _websocket.get_ready_state()

	if ws_state == WebSocketPeer.STATE_OPEN:
		if _state != 2:
			_state = 2
			connected.emit()

		while _websocket.get_available_packet_count() > 0:
			var text := _websocket.get_packet().get_string_from_utf8()
			var data = JSON.parse_string(text)
			if typeof(data) != TYPE_DICTIONARY:
				continue
			message.emit(data)

	elif ws_state == WebSocketPeer.STATE_CLOSED:
		var prev := _state
		_state = 3
		_websocket = null
		if prev == 1:
			disconnected.emit("Не удалось подключиться к серверу")
		elif prev == 2:
			disconnected.emit("Соединение потеряно")

	elif _state == 1 and Time.get_ticks_msec() / 1000.0 - _connect_time > CONNECT_TIMEOUT:
		_state = 3
		_websocket.close()
		_websocket = null
		disconnected.emit("Сервер не отвечает")

extends Node

signal state_changed(new_state: int)
signal connection_failed(reason: String)

enum State { MENU, CHARACTER_SELECT, CONNECTING, IN_GAME, CONNECTION_LOST }

const WELCOME_TIMEOUT := 10.0

var state: int = State.MENU
var last_error: String = ""
var character_id: String = ""
var character_name: String = ""
var welcome_timeout: float = WELCOME_TIMEOUT

var _connected: bool = false
var _welcome_elapsed: float = 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Network.disconnected.connect(_on_network_disconnected)
	Network.connected.connect(_on_network_connected)
	Network.message.connect(_on_network_message)

func _process(delta: float) -> void:
	if state != State.CONNECTING or not _connected:
		return
	_welcome_elapsed += delta
	if _welcome_elapsed >= welcome_timeout:
		_fail_connecting("Сервер не прислал приветствие за %.0f с." % welcome_timeout)

func go_to_character_select() -> void:
	last_error = ""
	_connected = false
	_welcome_elapsed = 0.0
	state = State.CHARACTER_SELECT
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://character_select/character_select.tscn")

func start_session(char_id: String, char_name: String) -> void:
	character_id = char_id
	character_name = char_name
	last_error = ""
	_connected = false
	_welcome_elapsed = 0.0
	state = State.CONNECTING
	state_changed.emit(state)
	Network.connect_to_server.call_deferred()
	if state == State.CONNECTING:
		get_tree().change_scene_to_file("res://loading/loading_screen.tscn")

func retry_session() -> void:
	if character_id == "":
		return
	start_session(character_id, character_name)

func cancel_connecting() -> void:
	if state != State.CONNECTING:
		return
	drop_to_character_select("")

func drop_to_connection_lost(reason: String) -> void:
	Network.close()
	GameState.reset()
	_connected = false
	_welcome_elapsed = 0.0
	last_error = reason
	state = State.CONNECTION_LOST
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://net/connection_lost.tscn")

func drop_to_character_select(reason: String) -> void:
	Network.close()
	GameState.reset()
	_connected = false
	_welcome_elapsed = 0.0
	character_id = ""
	character_name = ""
	last_error = reason
	state = State.CHARACTER_SELECT
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://character_select/character_select.tscn")

func drop_to_menu(reason: String) -> void:
	Network.close()
	GameState.reset()
	_connected = false
	_welcome_elapsed = 0.0
	character_id = ""
	character_name = ""
	last_error = reason
	state = State.MENU
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://menu/menu.tscn")

func _fail_connecting(reason: String) -> void:
	if state != State.CONNECTING:
		return
	Network.close()
	GameState.reset()
	_connected = false
	_welcome_elapsed = 0.0
	last_error = reason
	connection_failed.emit(reason)

func _on_network_connected() -> void:
	if state != State.CONNECTING:
		return
	_connected = true
	_welcome_elapsed = 0.0

func _on_network_message(packet: Dictionary) -> void:
	match str(packet.get("type", "")):
		"welcome":
			if state != State.CONNECTING:
				return
			GameState.apply_welcome(packet)
			_dispatch_events(packet.get("events"))
			_enter_game()
		"snapshot":
			if state != State.IN_GAME:
				return
			GameState.apply_snapshot(packet)
			_dispatch_events(packet.get("events"))
		"delta":
			if state != State.IN_GAME:
				return
			GameState.apply_delta(packet)
			_dispatch_events(packet.get("events"))
		"chunk_enter":
			if state != State.IN_GAME:
				return
			GameState.apply_chunk_enter(packet)
		"chunk_leave":
			if state != State.IN_GAME:
				return
			GameState.apply_chunk_leave(packet)

func _enter_game() -> void:
	_connected = false
	_welcome_elapsed = 0.0
	state = State.IN_GAME
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://main.tscn")

func _on_network_disconnected(reason: String) -> void:
	var kind := Network.last_error_kind
	if state == State.CONNECTING:
		if kind == "unauthorized":
			ApiClient.clear_session()
			drop_to_menu(reason)
		else:
			_fail_connecting(reason)
		return
	if state == State.IN_GAME:
		if kind == "unauthorized":
			ApiClient.clear_session()
			drop_to_menu(reason)
		else:
			drop_to_connection_lost(reason)

func _dispatch_events(events) -> void:
	if events == null:
		return
	for ev in events:
		if typeof(ev) != TYPE_DICTIONARY:
			continue
		var ev_type := str(ev.get("type", ""))
		if EventBus.has_signal(ev_type):
			EventBus.emit_signal(ev_type, ev)

extends Node

signal state_changed(new_state: int)

enum State { MENU, CHARACTER_SELECT, CONNECTING, IN_GAME }

var state: int = State.MENU
var last_error: String = ""
var character_id: String = ""
var character_name: String = ""

func _ready() -> void:
	Network.disconnected.connect(_on_network_disconnected)
	Network.message.connect(_on_network_message)

func go_to_character_select() -> void:
	last_error = ""
	state = State.CHARACTER_SELECT
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://character_select/character_select.tscn")

func start_session(char_id: String, char_name: String) -> void:
	character_id = char_id
	character_name = char_name
	last_error = ""
	state = State.CONNECTING
	state_changed.emit(state)
	Network.connect_to_server()
	if state == State.CONNECTING:
		get_tree().change_scene_to_file("res://loading/loading_screen.tscn")

func drop_to_character_select(reason: String) -> void:
	Network.close()
	GameState.reset()
	character_id = ""
	character_name = ""
	last_error = reason
	state = State.CHARACTER_SELECT
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://character_select/character_select.tscn")

func drop_to_menu(reason: String) -> void:
	Network.close()
	GameState.reset()
	character_id = ""
	character_name = ""
	last_error = reason
	state = State.MENU
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://menu/menu.tscn")

func _on_network_message(packet: Dictionary) -> void:
	match str(packet.get("type", "")):
		"welcome":
			GameState.apply_welcome(packet)
			_dispatch_events(packet.get("events"))
			_enter_game()
		"snapshot":
			GameState.apply_snapshot(packet)
			_dispatch_events(packet.get("events"))
		"delta":
			GameState.apply_delta(packet)
			_dispatch_events(packet.get("events"))
		"chunk_enter":
			GameState.apply_chunk_enter(packet)
		"chunk_leave":
			GameState.apply_chunk_leave(packet)

func _enter_game() -> void:
	state = State.IN_GAME
	state_changed.emit(state)
	get_tree().change_scene_to_file("res://main.tscn")

func _on_network_disconnected(reason: String) -> void:
	if ApiClient.token != "":
		drop_to_character_select(reason)
	else:
		drop_to_menu(reason)

func _dispatch_events(events) -> void:
	if events == null:
		return
	for ev in events:
		if typeof(ev) != TYPE_DICTIONARY:
			continue
		var ev_type := str(ev.get("type", ""))
		if EventBus.has_signal(ev_type):
			EventBus.emit_signal(ev_type, ev)

extends Node

signal state_changed(new_state: int)

enum State { MENU, CONNECTING, IN_GAME }

var state: int = State.MENU
var last_error: String = ""

func _ready() -> void:
	Network.disconnected.connect(_on_network_disconnected)
	Network.message.connect(_on_network_message)

func start_session() -> void:
	last_error = ""
	state = State.CONNECTING
	state_changed.emit(state)
	Network.connect_to_server()

func drop_to_menu(reason: String) -> void:
	Network.close()
	GameState.reset()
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

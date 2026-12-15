extends CanvasLayer

@onready var label = $MarginContainer/VBoxContainer/Label

@onready var chatlog: RichTextLabel = $RichTextLabel
@onready var chatinput: LineEdit = $LineEdit

var _input_enabled: bool = true

func _ready() -> void:
	EventBus.chat_message.connect(chat_log)
	EventBus.interact_success.connect(_on_interact_success)
	EventBus.interact_error.connect(_on_interact_error)
	chatinput.text_submitted.connect(send_chat_msg)

func show_text(text: String):
	label.text = text
	label.visible = true

func chat_log(payload: Dictionary):
	chatlog.append_text("\n [%s]/[%s] %s" % [payload.get("role", ""), payload.get("username", "?"), payload.get("text", "")])

func _on_interact_success(payload: Dictionary):
	chatlog.append_text("\nСервер: %s" % payload.get("message", ""))

func _on_interact_error(payload: Dictionary):
	var owner_id := str(payload.get("player_id", ""))
	if owner_id == "" or owner_id == GameState.player_id:
		chatlog.append_text("\nСервер: %s" % payload.get("message", ""))

func set_input_enabled(value: bool) -> void:
	_input_enabled = value
	if not value and chatinput.has_focus():
		chatinput.release_focus()

func _unhandled_input(event: InputEvent) -> void:
	if not _input_enabled:
		return
	if event.is_action_pressed("ui_accept") and not chatinput.has_focus():
		chatinput.grab_focus()
		get_viewport().set_input_as_handled()

func send_chat_msg(msg: String) -> void:
	chatinput.release_focus()
	if msg.strip_edges().is_empty():
		chatinput.clear()
		return

	Network.send({"type": "chat_message", "text": msg})
	chatinput.clear()

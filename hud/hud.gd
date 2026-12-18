extends CanvasLayer

const MAX_CHAT_LINES := 100
const MAX_CHAT_TEXT_LENGTH := 300
const MAX_USERNAME_LENGTH := 64
const ROLE_LABELS := {
	"player": "Игрок",
	"moderator": "Модератор",
	"observer": "Наблюдатель",
}
const ROLE_COLORS := {
	"player": "#d8e0ea",
	"moderator": "#73b8ff",
	"observer": "#ffd166",
}

@onready var label = $MarginContainer/VBoxContainer/Label

@onready var chatlog: RichTextLabel = $RichTextLabel
@onready var chatinput: LineEdit = $LineEdit

var _input_enabled: bool = true
var _chat_lines: Array[String] = []

func _ready() -> void:
	chatlog.bbcode_enabled = true
	chatlog.scroll_following = true
	EventBus.chat_message.connect(chat_log)
	EventBus.interact_success.connect(_on_interact_success)
	EventBus.interact_error.connect(_on_interact_error)
	chatinput.text_submitted.connect(send_chat_msg)
	chatinput.placeholder_text = "Enter — чат"

func show_text(text: String):
	label.text = text
	label.visible = true

func _escape_bbcode(text: String) -> String:
	return text.replace("[", "[lb]")

func _sanitize_text(text: String, max_length: int) -> String:
	var clean := text.replace("\r", " ").replace("\n", " ")
	return _escape_bbcode(clean.left(max_length))

func _append_chat_line(line: String) -> void:
	_chat_lines.append(line)
	while _chat_lines.size() > MAX_CHAT_LINES:
		_chat_lines.pop_front()
	chatlog.text = "\n".join(_chat_lines)
	call_deferred("_scroll_to_bottom")

func _scroll_to_bottom() -> void:
	if not is_instance_valid(chatlog):
		return
	var bar := chatlog.get_v_scroll_bar()
	if bar != null:
		bar.value = bar.max_value

func chat_log(payload: Dictionary):
	var username := str(payload.get("username", "?"))
	var player_id := str(payload.get("player_id", ""))
	var text := _sanitize_text(str(payload.get("text", "")), MAX_CHAT_TEXT_LENGTH)

	if username == "server" or player_id == "server":
		_append_chat_line("[color=#f0c674][Сервер][/color] %s" % text)
		return

	var safe_username := _sanitize_text(username, MAX_USERNAME_LENGTH)
	var role := str(payload.get("role", ""))
	var role_label := str(ROLE_LABELS.get(role, role))
	var role_color := str(ROLE_COLORS.get(role, "#9fb4d0"))
	if role_label != "":
		_append_chat_line(
			"[color=%s][%s] %s:[/color] %s"
			% [role_color, _sanitize_text(role_label, 32), safe_username, text]
		)
	else:
		_append_chat_line("[color=#d8e0ea]%s:[/color] %s" % [safe_username, text])

func _is_local_event(payload: Dictionary) -> bool:
	var owner_id := str(payload.get("player_id", ""))
	return owner_id != "" and owner_id == str(GameState.player_id)

func _on_interact_success(payload: Dictionary):
	if not _is_local_event(payload):
		return
	var message := _sanitize_text(
		str(payload.get("message", "")), MAX_CHAT_TEXT_LENGTH
	)
	_append_chat_line("[color=#8fd18f][i]%s[/i][/color]" % message)

func _on_interact_error(payload: Dictionary):
	if not _is_local_event(payload):
		return
	var message := _sanitize_text(
		str(payload.get("message", "")), MAX_CHAT_TEXT_LENGTH
	)
	_append_chat_line("[color=#ff8f8f]%s[/color]" % message)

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

extends Control

@onready var username_input: LineEdit = $Username
@onready var password_input: LineEdit = $Password
@onready var status_label: Label = get_node_or_null("Status")
@onready var play_button: Button = $Button
@onready var network_settings: CanvasLayer = get_node_or_null("NetworkSettings")
@onready var credits_screen: CanvasLayer = get_node_or_null("CreditsScreen")

func _ready() -> void:
	if GameFlow.last_error != "":
		_show_status(GameFlow.last_error)
		GameFlow.last_error = ""
	elif status_label:
		status_label.text = ""

func _on_play_button_pressed() -> void:
	if GameFlow.state == GameFlow.State.CONNECTING:
		return
	if play_button:
		play_button.disabled = true
	_show_status("Вход...")

	var data: Dictionary = await ApiClient.login(username_input.text, password_input.text)
	if str(data.get("status", "error")) != "success":
		_show_status(str(data.get("error", "Не удалось войти. Попробуйте ещё раз.")))
		if play_button:
			play_button.disabled = false
		return

	_show_status("Загрузка персонажей...")
	GameFlow.go_to_character_select()

func _show_status(text: String) -> void:
	if status_label:
		status_label.text = text

func _on_settings_pressed() -> void:
	if network_settings:
		network_settings.open()

func _on_credits_pressed() -> void:
	if credits_screen:
		credits_screen.open()

extends SceneTree

var _failures: Array[String] = []

func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		push_error(message)

func _init() -> void:
	await process_frame
	var gs = get_root().get_node("GameState")
	gs.player_id = "local"
	var hud = load("res://hud/hud.tscn").instantiate()
	get_root().add_child(hud)
	await process_frame

	_test_escaping_and_formatting(hud)
	_test_event_filtering(hud, gs)
	_test_log_limit_and_scroll(hud)

	hud.queue_free()
	await process_frame
	if _failures.is_empty():
		print("chat_probe: OK")
		quit(0)
	else:
		print("chat_probe: FAILED (%d) %s" % [_failures.size(), str(_failures)])
		quit(1)

func _test_escaping_and_formatting(hud) -> void:
	hud.chat_log({
		"type": "chat_message",
		"player_id": "2",
		"username": "evil",
		"role": "player",
		"text": "[b]bold[/b] [color=red]red[/color] [img]x[/img] [font_size=100]big[/font_size]",
	})
	var parsed: String = hud.chatlog.get_parsed_text()
	_check(parsed.contains("[b]bold[/b]"), "BBCode [b] должен остаться текстом: %s" % parsed)
	_check(parsed.contains("[color=red]red[/color]"), "BBCode [color] должен остаться текстом: %s" % parsed)
	_check(parsed.contains("[img]x[/img]"), "BBCode [img] должен остаться текстом: %s" % parsed)
	_check(parsed.contains("[font_size=100]big[/font_size]"), "BBCode [font_size] должен остаться текстом: %s" % parsed)

	hud.chat_log({"type": "chat_message", "player_id": "server", "username": "server", "text": "NPC spawned"})
	parsed = hud.chatlog.get_parsed_text()
	_check(parsed.contains("[Сервер] NPC spawned"), "системное сообщение без []/server: %s" % parsed)
	_check(not parsed.contains("[]/server"), "старый формат []/server не должен появляться: %s" % parsed)

	hud.chat_log({"type": "chat_message", "player_id": "2", "username": "hero", "role": "moderator", "text": "hi"})
	parsed = hud.chatlog.get_parsed_text()
	_check(parsed.contains("[Модератор]") and parsed.contains("hero:") and parsed.contains("hi"), "роль и имя в чате: %s" % parsed)
	hud.chat_log({"type": "chat_message", "player_id": "3", "username": "admin", "role": "observer", "text": "observer-msg"})
	parsed = hud.chatlog.get_parsed_text()
	_check(parsed.contains("[Наблюдатель] admin:") and parsed.contains("observer-msg"), "роль OBSERVER отображается как OBSERVER: %s" % parsed)

func _test_event_filtering(hud, gs) -> void:
	gs.player_id = "local"
	hud._on_interact_success({"player_id": "other", "message": "чужой успех"})
	var parsed: String = hud.chatlog.get_parsed_text()
	_check(not parsed.contains("чужой успех"), "чужой interact_success не отображается")
	hud._on_interact_success({"player_id": "local", "message": "свой успех"})
	_check(hud.chatlog.get_parsed_text().contains("свой успех"), "свой interact_success отображается")

	hud._on_interact_error({"message": "ошибка без владельца"})
	_check(not hud.chatlog.get_parsed_text().contains("ошибка без владельца"), "interact_error без player_id не отображается всем")
	hud._on_interact_error({"player_id": "other", "message": "чужая ошибка"})
	_check(not hud.chatlog.get_parsed_text().contains("чужая ошибка"), "чужая interact_error не отображается")
	hud._on_interact_error({"player_id": "local", "message": "своя ошибка"})
	_check(hud.chatlog.get_parsed_text().contains("своя ошибка"), "своя interact_error отображается")

func _test_log_limit_and_scroll(hud) -> void:
	hud._chat_lines.clear()
	for i in range(hud.MAX_CHAT_LINES + 15):
		hud.chat_log({"player_id": "2", "username": "u", "role": "player", "text": "msg-%d" % i})
	_check(hud._chat_lines.size() == hud.MAX_CHAT_LINES, "лог ограничен по числу строк: %d" % hud._chat_lines.size())
	var parsed: String = hud.chatlog.get_parsed_text()
	_check(not parsed.contains("msg-0\n") and not parsed.contains("msg-14\n"), "старые строки удалены")
	_check(parsed.contains("msg-%d" % (hud.MAX_CHAT_LINES + 14)), "новые строки остаются")
	_check(hud.chatlog.scroll_following, "scroll_following включён")
	_check(hud.chatinput.placeholder_text.contains("Enter"), "подсказка ввода чата: %s" % hud.chatinput.placeholder_text)

extends SceneTree

var _failures: Array[String] = []

func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		push_error(message)

func _init() -> void:
	await process_frame
	_test_credits_data()
	await _test_credits_screen_and_menu()
	if _failures.is_empty():
		print("credits_probe: OK")
		quit(0)
	else:
		print("credits_probe: FAILED (%d) %s" % [_failures.size(), str(_failures)])
		quit(1)

func _test_credits_data() -> void:
	var screen_script = load("res://credits/credits_screen.gd")
	var screen = screen_script.new()
	var data: Dictionary = screen.load_credits()
	screen.free()
	_check(not data.is_empty(), "credits.json загружается")
	var code: Dictionary = data.get("code", {})
	_check(str(code.get("license", "")) == "MPL-2.0", "лицензия кода MPL-2.0: %s" % str(code))
	_check(str(code.get("source", "")).contains("github.com/Project-Vaelor/Vaelor-client"), "ссылка на исходники клиента")

	var assets: Array = data.get("assets", [])
	_check(not assets.is_empty(), "есть записи об ассетах")
	var covered := {}
	var campfire_ok := false
	for entry in assets:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		for path in entry.get("paths", []):
			covered[str(path)] = true
		if str(entry.get("author", "")) == "Lrp" and str(entry.get("license", "")) == "CC-BY-4.0":
			if str(entry.get("license_url", "")).contains("creativecommons.org/licenses/by/4.0") and str(entry.get("source", "")) != "":
				campfire_ok = true
	_check(campfire_ok, "campfire: Lrp / CC-BY-4.0 / ссылка на лицензию и источник")
	for path in [
		"aux_scene.tscn",
		"crate.tscn",
		"remote_player.gd",
		"remote_player.tscn",
		"props/campfire/campfire.gd",
		"props/campfire/campfire.tscn",
		"props/tree/tree_birch.tscn",
		"models/characters/man/Male_Casual.glb",
		"models/props/campfire/campfire.glb",
	]:
		_check(covered.has(path), "ассет покрыт credits: %s" % path)

	var reuse := FileAccess.get_file_as_string("res://assets/REUSE.toml")
	_check(reuse.contains('SPDX-License-Identifier = "CC-BY-4.0"'), "REUSE.toml содержит CC-BY-4.0")
	_check(not reuse.contains("NC-ND") and not reuse.contains("CC-BY-NC"), "в REUSE.toml нет NC/ND")
	_check(FileAccess.file_exists("res://assets/LICENSES/CC-BY-4.0.txt"), "в ассетах есть текст CC-BY-4.0")

func _test_credits_screen_and_menu() -> void:
	var menu = load("res://menu/menu.tscn").instantiate()
	get_root().add_child(menu)
	await process_frame
	var credits_button = menu.get_node_or_null("CreditsButton")
	var credits_screen = menu.get_node_or_null("CreditsScreen")
	_check(credits_button != null, "в меню есть кнопка Лицензии")
	_check(credits_screen != null, "в меню есть экран лицензий")
	if credits_button != null and credits_screen != null:
		_check(not credits_screen.visible, "экран лицензий скрыт по умолчанию")
		credits_button.pressed.emit()
		_check(credits_screen.visible, "кнопка открывает экран лицензий")
		var content: VBoxContainer = credits_screen.get_node("CenterContainer/Panel/Margin/VBox/ScrollContainer/Content")
		_check(content.get_child_count() > 0, "credits-экран заполнен")
		var parsed_text := ""
		for child in content.find_children("*", "Label", true, false):
			parsed_text += str(child.text) + "\n"
		_check(parsed_text.contains("MPL-2.0"), "экран показывает MPL-2.0")
		_check(parsed_text.contains("Lrp") and parsed_text.contains("CC-BY-4.0"), "экран показывает автора костра и CC-BY-4.0")
		_check(parsed_text.contains("[Сервер]") == false, "credits не содержит мусора чата")
		credits_screen.get_node("CenterContainer/Panel/Margin/VBox/CloseButton").pressed.emit()
		_check(not credits_screen.visible, "кнопка Закрыть скрывает экран")
	menu.queue_free()
	await process_frame

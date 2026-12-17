extends CanvasLayer

const CREDITS_PATH := "res://credits.json"

@onready var content: VBoxContainer = $CenterContainer/Panel/Margin/VBox/ScrollContainer/Content
@onready var close_button: Button = $CenterContainer/Panel/Margin/VBox/CloseButton

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	close_button.pressed.connect(close)
	_populate()

func open() -> void:
	visible = true

func close() -> void:
	visible = false

func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()

func load_credits() -> Dictionary:
	if not FileAccess.file_exists(CREDITS_PATH):
		return {}
	var file := FileAccess.open(CREDITS_PATH, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return parsed

func _populate() -> void:
	for child in content.get_children():
		content.remove_child(child)
		child.queue_free()

	var data := load_credits()
	var code = data.get("code")
	if typeof(code) == TYPE_DICTIONARY and not code.is_empty():
		_add_heading("Код")
		_add_entry(code)

	var assets = data.get("assets")
	if typeof(assets) == TYPE_ARRAY and not assets.is_empty():
		_add_heading("Ассеты и атрибуция")
		for entry in assets:
			if typeof(entry) == TYPE_DICTIONARY:
				_add_entry(entry)

	var generator := str(data.get("generator", ""))
	if generator == "reuse":
		_add_text(
			"Credits сгенерированы из REUSE-разметки (reuse %s)."
			% str(data.get("reuse_version", "")),
			Color(0.62, 0.68, 0.78, 1.0),
		)

func _add_heading(text: String) -> void:
	var heading := Label.new()
	heading.text = text
	heading.add_theme_font_size_override("font_size", 20)
	heading.add_theme_color_override("font_color", Color(1.0, 0.84, 0.45, 1.0))
	content.add_child(heading)

func _add_text(text: String, color: Color = Color(0.88, 0.9, 0.95, 1.0)) -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", color)
	content.add_child(label)

func _add_link(prefix: String, url: String) -> void:
	if url.strip_edges() == "":
		return
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var label := Label.new()
	label.text = prefix
	row.add_child(label)
	var link := LinkButton.new()
	link.text = url
	link.uri = url
	link.underline = LinkButton.UNDERLINE_MODE_ALWAYS
	link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	link.tooltip_text = url
	link.pressed.connect(_on_link_pressed.bind(url))
	row.add_child(link)
	content.add_child(row)

func _on_link_pressed(url: String) -> void:
	OS.shell_open(url)

func _add_entry(entry: Dictionary) -> void:
	var panel := PanelContainer.new()
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)
	content.add_child(panel)

	var title := Label.new()
	title.text = str(entry.get("name", "Без названия"))
	title.add_theme_font_size_override("font_size", 16)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)

	var author := str(entry.get("author", ""))
	var copyright := str(entry.get("copyright", ""))
	if author != "":
		var author_text := "Автор: %s" % author
		if copyright != "":
			author_text += " (%s)" % copyright
		_add_child_label(box, author_text)

	var files_count := int(entry.get("files_count", 0))
	if files_count > 0:
		_add_child_label(
			box,
			"Файлов в REUSE-разметке: %d" % files_count,
			Color(0.72, 0.78, 0.86, 1.0),
		)

	var license_id := str(entry.get("license", ""))
	if license_id != "":
		_add_child_label(box, "Лицензия: %s" % license_id)
		if license_id == "CC-BY-4.0":
			_add_child_label(
				box,
				"Требуется указание автора, ссылки на лицензию и отметки об изменениях.",
				Color(0.72, 0.78, 0.86, 1.0),
			)

	var paths = entry.get("paths")
	if typeof(paths) == TYPE_ARRAY and not paths.is_empty():
		var path_strings: PackedStringArray = PackedStringArray()
		for path in paths:
			path_strings.append(str(path))
		_add_child_label(box, "Файлы: %s" % ", ".join(path_strings), Color(0.72, 0.78, 0.86, 1.0))

	var modifications := str(entry.get("modifications", ""))
	if modifications != "":
		_add_child_label(box, "Изменения: %s" % modifications)

	var source := str(entry.get("source", ""))
	if source != "":
		_add_link_to(box, "Источник: ", source)
	var license_url := str(entry.get("license_url", ""))
	if license_url != "":
		_add_link_to(box, "Текст лицензии: ", license_url)

func _add_child_label(box: VBoxContainer, text: String, color: Color = Color(0.88, 0.9, 0.95, 1.0)) -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", color)
	box.add_child(label)

func _add_link_to(box: VBoxContainer, prefix: String, url: String) -> void:
	if url.strip_edges() == "":
		return
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = prefix
	row.add_child(label)
	var link := LinkButton.new()
	link.text = url
	link.uri = url
	link.underline = LinkButton.UNDERLINE_MODE_ALWAYS
	link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	link.tooltip_text = url
	link.pressed.connect(_on_link_pressed.bind(url))
	row.add_child(link)
	box.add_child(row)

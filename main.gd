extends Node3D

const REMOTE_SCENE := preload("res://assets/remote_player.tscn")
const REMOTE_SCRIPT := preload("res://assets/remote_player.gd")
const ROLE_COLORS := {
	1: Color(1.0, 1.0, 1.0),
	2: Color(0.45, 0.72, 1.0),
	3: Color(1.0, 0.82, 0.25),
}

@onready var hud: CanvasLayer = $CanvasLayer
@onready var loading = $LoadingLayer/LoadingScreen
@onready var pause_menu = $PauseMenu
@onready var player = $Player
@onready var chunk_manager = $ChunkManager
@onready var chunk_error_overlay = $ChunkErrorOverlay

var _remote_nodes := {}
var _streaming_enabled := false
var _player_initialized := false
var _last_refresh_cell := Vector2i(1 << 30, 1 << 30)
var _last_server_cell := Vector2i(1 << 30, 1 << 30)

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	GameState.entities_changed.connect(_sync_entities)
	GameState.cells_changed.connect(_on_cells_changed)
	GameState.snapshot_applied.connect(_on_snapshot_applied)
	GameState.local_updated.connect(player.apply_server_state)
	GameState.local_updated.connect(_on_local_updated)
	pause_menu.opened_changed.connect(_on_pause_opened)
	chunk_manager.failures_changed.connect(_update_chunk_error_ui)
	chunk_error_overlay.retry_requested.connect(_on_chunk_retry_pressed)
	loading.cancel_requested.connect(_on_loading_cancel)
	hud.show_text("Player: %s" % GameState.username)
	loading.set_character(GameState.username)
	loading.set_status("Загрузка мира...")

	await _load_around_player()
	if not is_inside_tree():
		return

	player.setup(chunk_manager)
	_player_initialized = true
	_streaming_enabled = true
	_sync_entities()
	_refresh_chunks(true)
	_update_chunk_error_ui()
	pause_menu.enable()
	loading.close()

func _exit_tree() -> void:
	if GameState.entities_changed.is_connected(_sync_entities):
		GameState.entities_changed.disconnect(_sync_entities)
	if GameState.cells_changed.is_connected(_on_cells_changed):
		GameState.cells_changed.disconnect(_on_cells_changed)
	if GameState.snapshot_applied.is_connected(_on_snapshot_applied):
		GameState.snapshot_applied.disconnect(_on_snapshot_applied)
	if GameState.local_updated.is_connected(player.apply_server_state):
		GameState.local_updated.disconnect(player.apply_server_state)
	if GameState.local_updated.is_connected(_on_local_updated):
		GameState.local_updated.disconnect(_on_local_updated)
	if pause_menu.opened_changed.is_connected(_on_pause_opened):
		pause_menu.opened_changed.disconnect(_on_pause_opened)
	if chunk_manager.failures_changed.is_connected(_update_chunk_error_ui):
		chunk_manager.failures_changed.disconnect(_update_chunk_error_ui)
	if chunk_error_overlay.retry_requested.is_connected(_on_chunk_retry_pressed):
		chunk_error_overlay.retry_requested.disconnect(_on_chunk_retry_pressed)

func _on_pause_opened(is_open: bool) -> void:
	player.set_controls_enabled(not is_open)
	hud.set_input_enabled(not is_open)

func _is_valid_cell(cell: Vector2i) -> bool:
	return cell.x <= (1 << 29)

func _player_cell() -> Vector2i:
	if _player_initialized:
		return chunk_manager.cell_of(player.global_position.x, player.global_position.z)
	var own = GameState.players.get(GameState.player_id)
	if own == null:
		return Vector2i(1 << 30, 1 << 30)
	return chunk_manager.cell_of(float(own.x), float(own.z))

func _load_around_player() -> void:
	var center := _player_cell()
	if not _is_valid_cell(center):
		return
	chunk_manager.sync(center, GameState.cells.keys())
	_last_refresh_cell = center
	_last_server_cell = center
	var cells: Array = chunk_manager.wanted_cells()
	var total := cells.size()
	loading.set_progress(0, total)
	var deadline := Time.get_ticks_msec() + 15000
	while true:
		var pending := 0
		for cell in cells:
			if chunk_manager.is_pending(cell):
				pending += 1
		loading.set_progress(total - pending, total)
		if pending == 0 or Time.get_ticks_msec() > deadline:
			break
		await get_tree().process_frame

func _on_cells_changed() -> void:
	if not _streaming_enabled:
		return
	_refresh_chunks(true)

func _on_snapshot_applied() -> void:
	if not _streaming_enabled:
		return
	_refresh_chunks(true)

func _on_local_updated(ent: Dictionary) -> void:
	if not _streaming_enabled:
		return
	var server_cell: Vector2i = chunk_manager.cell_of(
		float(ent.get("x", 0.0)), float(ent.get("z", 0.0))
	)
	if server_cell != _last_server_cell:
		_last_server_cell = server_cell
		_refresh_chunks(true)

func _refresh_chunks(force: bool = false) -> void:
	var center := _player_cell()
	if not _is_valid_cell(center):
		return
	if not force and center == _last_refresh_cell:
		return
	_last_refresh_cell = center
	chunk_manager.sync(center, GameState.cells.keys())

func _update_chunk_error_ui() -> void:
	if chunk_error_overlay == null:
		return
	var failed: Dictionary = chunk_manager.failures()
	if failed.is_empty():
		chunk_error_overlay.hide_error()
		return
	var missing := 0
	for cell in failed:
		if str(failed[cell].get("status", "")) == "missing":
			missing += 1
	var detail := "ошибок загрузки: %d" % failed.size()
	if missing > 0:
		detail += ", нет на сервере: %d" % missing
	chunk_error_overlay.show_error(
		"Не удалось загрузить чанки (%s). Нажмите «Повторить»." % detail
	)

func _on_chunk_retry_pressed() -> void:
	chunk_manager.retry_failed()
	_refresh_chunks(true)

func _on_loading_cancel() -> void:
	if _streaming_enabled:
		return
	GameFlow.drop_to_character_select("")

func _sync_entities() -> void:
	var wanted := {}
	for id in GameState.players:
		if str(id) != GameState.player_id:
			wanted["p:" + str(id)] = true
	for id in GameState.npcs:
		wanted["n:" + str(id)] = true

	for key in _remote_nodes.keys():
		if not wanted.has(key):
			_remote_nodes[key].queue_free()
			_remote_nodes.erase(key)

	for key in wanted:
		if not _remote_nodes.has(key):
			var node := _create_remote_node(key)
			node.name = key.replace(":", "_")
			add_child(node)
			_remote_nodes[key] = node
			node.position = _entity_spawn_pos(key)

func _create_remote_node(key: String) -> Node3D:
	if key.begins_with("p:"):
		var node: Node3D = REMOTE_SCENE.instantiate()
		var ent = GameState.players.get(key.substr(2))
		if ent != null:
			node.add_child(_make_nameplate(ent))
		return node

	if key.begins_with("n:"):
		var ent = GameState.npcs.get(key.substr(2))
		if ent != null:
			var scene_path := str(ent.get("scene", ""))
			if scene_path != "" and ResourceLoader.exists(scene_path):
				var packed := load(scene_path) as PackedScene
				if packed != null:
					var model := packed.instantiate()
					if model is Node3D:
						_disable_collisions(model)
						_align_model_feet(model)
						var wrapper := Node3D.new()
						wrapper.set_script(REMOTE_SCRIPT)
						wrapper.add_child(model)
						return wrapper
					model.queue_free()
	return REMOTE_SCENE.instantiate()

func _make_nameplate(ent: Dictionary) -> Label3D:
	var level := int(ent.get("access_level", 1))
	var role := str(ent.get("role", "player"))
	var color: Color = ROLE_COLORS.get(level, ROLE_COLORS[1])
	var label := Label3D.new()
	label.text = "[%s] %s" % [role, str(ent.get("username", ""))]
	label.modulate = color
	label.outline_modulate = Color(0.0, 0.0, 0.0, 1.0)
	label.outline_size = 12
	label.font_size = 48
	label.pixel_size = 0.005
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position = Vector3(0.0, 1.25, 0.0)
	return label

func _align_model_feet(model: Node3D) -> void:
	var bounds := []
	_collect_model_bounds(model, model.transform, bounds)
	if bounds.is_empty():
		return
	var box: AABB = bounds[0]
	var half_height: float = REMOTE_SCRIPT.CAPSULE_HALF_HEIGHT
	model.position.y -= box.position.y + half_height

func _collect_model_bounds(node: Node, xf: Transform3D, bounds: Array) -> void:
	if node is MeshInstance3D and node.mesh != null:
		var box: AABB = xf * node.mesh.get_aabb()
		if bounds.is_empty():
			bounds.append(box)
		else:
			bounds[0] = (bounds[0] as AABB).merge(box)
	for child in node.get_children():
		var child_xf := xf
		if child is Node3D:
			child_xf = xf * child.transform
		_collect_model_bounds(child, child_xf, bounds)

func _disable_collisions(node: Node) -> void:
	if node is CollisionObject3D:
		node.collision_layer = 0
		node.collision_mask = 0
	for child in node.get_children():
		_disable_collisions(child)

func _entity_spawn_pos(key: String) -> Vector3:
	var id := key.substr(2)
	var ent = null
	if key.begins_with("p:"):
		ent = GameState.players.get(id)
	elif key.begins_with("n:"):
		ent = GameState.npcs.get(id)
	if ent == null:
		return Vector3.ZERO
	return Vector3(float(ent.x), float(ent.y), float(ent.z))

func _process(delta: float) -> void:
	if _streaming_enabled:
		var center := _player_cell()
		if _is_valid_cell(center) and center != _last_refresh_cell:
			_refresh_chunks()
	var rt: float = GameState.render_tick()
	for key in _remote_nodes:
		var sample: Dictionary = GameState.sample(key, rt)
		if sample.is_empty():
			continue
		_remote_nodes[key].set_interpolated(sample.p, sample.yaw, delta)

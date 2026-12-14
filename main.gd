extends Node3D

const REMOTE_SCENE := preload("res://assets/remote_player.tscn")

@onready var hud: CanvasLayer = $CanvasLayer
@onready var player = $Player
@onready var chunk_manager = $ChunkManager

var _remote_nodes := {}

func _ready() -> void:
	GameState.entities_changed.connect(_sync_entities)
	GameState.cells_changed.connect(_refresh_chunks)
	GameState.local_updated.connect(player.apply_server_state)
	hud.show_text("Player: %s" % GameState.player_id)

	var center := _player_cell()
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			await chunk_manager.load_cell(center + Vector2i(dx, dz))

	player.setup(chunk_manager)
	_sync_entities()
	_refresh_chunks()

func _exit_tree() -> void:
	if GameState.entities_changed.is_connected(_sync_entities):
		GameState.entities_changed.disconnect(_sync_entities)
	if GameState.cells_changed.is_connected(_refresh_chunks):
		GameState.cells_changed.disconnect(_refresh_chunks)
	if GameState.local_updated.is_connected(player.apply_server_state):
		GameState.local_updated.disconnect(player.apply_server_state)

func _player_cell() -> Vector2i:
	var own = GameState.players.get(GameState.player_id)
	if own == null:
		return Vector2i(1 << 30, 1 << 30)
	return chunk_manager.cell_of(float(own.x), float(own.z))

func _refresh_chunks() -> void:
	var center := _player_cell()
	if center.x > (1 << 29):
		return
	var radius: int = chunk_manager.VISUAL_RADIUS
	for dx in range(-radius, radius + 1):
		for dz in range(-radius, radius + 1):
			chunk_manager.load_cell(center + Vector2i(dx, dz))
	var unload_radius: int = chunk_manager.UNLOAD_RADIUS
	for cell in chunk_manager.loaded_cells():
		if maxi(absi(cell.x - center.x), absi(cell.y - center.y)) > unload_radius:
			chunk_manager.unload_cell(cell)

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
			var node := REMOTE_SCENE.instantiate()
			node.name = key.replace(":", "_")
			add_child(node)
			_remote_nodes[key] = node
			node.position = _entity_spawn_pos(key)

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

func _process(_delta: float) -> void:
	var rt: float = GameState.render_tick()
	for key in _remote_nodes:
		var sample: Dictionary = GameState.sample(key, rt)
		if sample.is_empty():
			continue
		_remote_nodes[key].set_interpolated(sample.p, sample.yaw)

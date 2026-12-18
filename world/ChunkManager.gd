extends Node3D

const TerrainMesh = preload("res://world/terrain_mesh.gd")
const CELL_SIZE := 32.0
const GROUND_COLOR := Color(0.309804, 0.427451, 0.309804)
const VISUAL_RADIUS := 1
const UNLOAD_RADIUS := 2
const MISSING_RETRY_MS := 30_000
const ERROR_RETRY_BASE_MS := 1_000
const ERROR_RETRY_MAX_MS := 30_000
const RETRY_POLL_SEC := 0.25
const INACTIVE_OBJECT_TRANSPARENCY := 0.7

signal failures_changed

var _cells := {}
var _loading := {}
var _failed := {}
var _attempt_counts := {}
var _wanted := {}
var _next_attempt_id := 0
var _retry_elapsed := 0.0
var _object_nodes := {}
var _cell_object_ids := {}
var _object_known_active := {}

func _ready() -> void:
	if not GameState.entities_changed.is_connected(_on_entities_changed):
		GameState.entities_changed.connect(_on_entities_changed)
	if not GameState.state_reset.is_connected(_on_state_reset):
		GameState.state_reset.connect(_on_state_reset)
	if not EventBus.interact_success.is_connected(_on_interact_success):
		EventBus.interact_success.connect(_on_interact_success)

func loaded_cells() -> Array:
	return _cells.keys()

func wanted_cells() -> Array:
	return _wanted.keys()

func has_cell(cell: Vector2i) -> bool:
	return _cells.has(cell)

func is_pending(cell: Vector2i) -> bool:
	return _loading.has(cell)

func is_failed(cell: Vector2i) -> bool:
	return _failed.has(cell)

func is_missing(cell: Vector2i) -> bool:
	return _failed.has(cell) and str(_failed[cell].get("status", "")) == "missing"

func failures() -> Dictionary:
	return _failed.duplicate(true)

func cell_size() -> float:
	return CELL_SIZE

func cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / CELL_SIZE), floori(z / CELL_SIZE))

static func cell_distance(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))

func sync(center: Vector2i, available_cells: Array) -> void:
	var wanted := {}
	for cell in available_cells:
		if typeof(cell) != TYPE_VECTOR2I:
			if typeof(cell) == TYPE_ARRAY and cell.size() >= 2:
				cell = Vector2i(int(cell[0]), int(cell[1]))
			else:
				continue
		if cell_distance(cell, center) <= VISUAL_RADIUS:
			wanted[cell] = true
	_wanted = wanted

	var changed := false
	for cell in _failed.keys():
		if not wanted.has(cell):
			_failed.erase(cell)
			_attempt_counts.erase(cell)
			changed = true
	for cell in _cells.keys():
		if cell_distance(cell, center) > UNLOAD_RADIUS:
			unload_cell(cell)
	for cell in _loading.keys():
		if cell_distance(cell, center) > UNLOAD_RADIUS:
			unload_cell(cell)
	if changed:
		failures_changed.emit()

	for cell in wanted:
		load_cell(cell)

func load_cell(cell: Vector2i, force: bool = false) -> void:
	if _cells.has(cell) or _loading.has(cell):
		return
	var now := Time.get_ticks_msec()
	if not force and _failed.has(cell):
		if now < int(_failed[cell].get("retry_at", 0)):
			return
	if force:
		_attempt_counts.erase(cell)
	_next_attempt_id += 1
	var attempt_id := _next_attempt_id
	_loading[cell] = {"attempt": attempt_id, "request": 0}
	var request_id := ApiClient.request_chunk(
		cell.x, cell.y, _on_chunk_loaded.bind(cell, attempt_id)
	)
	if _loading.has(cell) and int(_loading[cell].get("attempt", -1)) == attempt_id:
		_loading[cell]["request"] = request_id

func unload_cell(cell: Vector2i) -> void:
	if _cell_object_ids.has(cell):
		for object_id in _cell_object_ids[cell]:
			_object_nodes.erase(object_id)
			_object_known_active.erase(object_id)
		_cell_object_ids.erase(cell)
	var changed := false
	if _loading.has(cell):
		var info: Dictionary = _loading[cell]
		_loading.erase(cell)
		var request_id := int(info.get("request", 0))
		if request_id != 0:
			ApiClient.cancel_chunk_request(request_id)
	_attempt_counts.erase(cell)
	if _failed.erase(cell):
		changed = true
	var data = _cells.get(cell)
	if data != null:
		var node = data.get("node")
		if node != null and is_instance_valid(node):
			if node.get_parent() == self:
				remove_child(node)
			node.queue_free()
		_cells.erase(cell)
	if changed:
		failures_changed.emit()

func retry_failed() -> void:
	for cell in _failed.keys():
		if not _wanted.has(cell):
			continue
		_attempt_counts.erase(cell)
		load_cell(cell, true)

func _on_chunk_loaded(res: Dictionary, cell: Vector2i, attempt_id: int) -> void:
	if not _loading.has(cell) or int(_loading[cell].get("attempt", -1)) != attempt_id:
		return
	_loading.erase(cell)
	if not is_inside_tree():
		return
	var status := str(res.get("status", "error"))
	if status == "ok":
		var raw = res.get("chunk", null)
		if typeof(raw) != TYPE_DICTIONARY or not _validate_chunk(raw):
			_record_failure(cell, "invalid")
			return
		_attempt_counts.erase(cell)
		if _failed.erase(cell):
			failures_changed.emit()
		if not _cells.has(cell):
			_build_cell(cell, raw)
		return
	if status == "cancelled":
		return
	_record_failure(cell, status)

func _record_failure(cell: Vector2i, status: String) -> void:
	var attempts := int(_attempt_counts.get(cell, 0)) + 1
	_attempt_counts[cell] = attempts
	_failed[cell] = {
		"status": status,
		"attempts": attempts,
		"retry_at": Time.get_ticks_msec() + _retry_delay_ms(status, attempts),
	}
	failures_changed.emit()

func _retry_delay_ms(status: String, attempts: int) -> int:
	if status == "missing":
		return MISSING_RETRY_MS
	var exponent := clampi(attempts - 1, 0, 10)
	return mini(ERROR_RETRY_BASE_MS * (1 << exponent), ERROR_RETRY_MAX_MS)

func _process(delta: float) -> void:
	if _failed.is_empty():
		return
	_retry_elapsed += delta
	if _retry_elapsed < RETRY_POLL_SEC:
		return
	_retry_elapsed = 0.0
	var now := Time.get_ticks_msec()
	for cell in _failed.keys():
		if not _wanted.has(cell):
			continue
		if now < int(_failed[cell].get("retry_at", 0)):
			continue
		load_cell(cell)

func _exit_tree() -> void:
	for cell in _loading.keys():
		var info: Dictionary = _loading[cell]
		var request_id := int(info.get("request", 0))
		if request_id != 0:
			ApiClient.cancel_chunk_request(request_id)
	_loading.clear()
	if GameState.entities_changed.is_connected(_on_entities_changed):
		GameState.entities_changed.disconnect(_on_entities_changed)
	if GameState.state_reset.is_connected(_on_state_reset):
		GameState.state_reset.disconnect(_on_state_reset)
	if EventBus.interact_success.is_connected(_on_interact_success):
		EventBus.interact_success.disconnect(_on_interact_success)

func _on_entities_changed() -> void:
	apply_object_states()

func _on_state_reset() -> void:
	_object_known_active.clear()

func object_node(object_id: String) -> Node3D:
	var node = _object_nodes.get(object_id)
	if node != null and is_instance_valid(node):
		return node as Node3D
	return null

## Синхронизирует визуальное и физическое состояние объектов с GameState.
func apply_object_states() -> void:
	for object_id in _object_nodes.keys():
		var node = _object_nodes[object_id]
		if node == null or not is_instance_valid(node):
			_object_nodes.erase(object_id)
			continue
		var default_active := bool(node.get_meta("default_active", true))
		_apply_object_filters(node, object_id, default_active)

func _object_is_active(object_id: String, default_active: bool) -> bool:
	if GameState.objects.has(object_id):
		var state = GameState.objects[object_id]
		var active := true
		if typeof(state) == TYPE_DICTIONARY:
			active = bool(state.get("active", true))
		_object_known_active[object_id] = active
		return active
	if _object_known_active.has(object_id):
		return bool(_object_known_active[object_id])
	return default_active

func _apply_object_filters(node: Node3D, object_id: String, default_active: bool) -> void:
	var active := _object_is_active(object_id, default_active)
	node.set_meta("object_id", object_id)
	node.set_meta("object_active", active)
	_set_object_collisions(node, active)
	_set_object_visual_active(node, active)

func _prepare_object_collisions(node: Node) -> void:
	if node is CollisionObject3D:
		if not node.has_meta("object_layer"):
			node.set_meta("object_layer", node.collision_layer | 2)
			node.set_meta("object_mask", node.collision_mask)
	for child in node.get_children():
		_prepare_object_collisions(child)

func _set_object_collisions(node: Node, active: bool) -> void:
	if node is CollisionObject3D:
		if active:
			node.collision_layer = int(node.get_meta("object_layer", node.collision_layer))
			node.collision_mask = int(node.get_meta("object_mask", node.collision_mask))
		else:
			node.collision_layer = 0
			node.collision_mask = 0
	for child in node.get_children():
		_set_object_collisions(child, active)

func _set_object_visual_active(node: Node, active: bool) -> void:
	if node is GeometryInstance3D:
		node.transparency = 0.0 if active else INACTIVE_OBJECT_TRANSPARENCY
	if node is Light3D:
		node.visible = active
	if node is GPUParticles3D:
		node.emitting = active
	for child in node.get_children():
		_set_object_visual_active(child, active)

func _on_interact_success(payload: Dictionary) -> void:
	var object_id := str(payload.get("object_id", ""))
	if object_id == "":
		return
	apply_object_states()
	var node := object_node(object_id)
	if node == null or not node.is_inside_tree():
		return
	_spawn_feedback_light(node.global_position)

func _spawn_feedback_light(pos: Vector3) -> void:
	if not is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.86, 0.45)
	light.light_energy = 2.5
	light.omni_range = 4.0
	light.position = pos + Vector3(0.0, 0.8, 0.0)
	add_child(light)
	var tween := create_tween()
	tween.tween_property(light, "light_energy", 0.0, 0.45)
	tween.tween_callback(light.queue_free)

func _validate_chunk(raw) -> bool:
	if typeof(raw) != TYPE_DICTIONARY:
		return false
	var terrain = raw.get("terrain", {})
	if typeof(terrain) != TYPE_DICTIONARY:
		return false
	if str(terrain.get("type", "flat")) != "heightmap":
		return true
	var samples = terrain.get("samples", null)
	if typeof(samples) != TYPE_ARRAY or samples.size() < 2:
		return false
	var w := int(samples[0])
	var hgt := int(samples[1])
	if w < 2 or hgt < 2:
		return false
	var heights = terrain.get("heights", null)
	if typeof(heights) != TYPE_ARRAY or heights.size() < w * hgt:
		return false
	if float(terrain.get("step", 1.0)) <= 0.0:
		return false
	var origin = terrain.get("origin", null)
	if origin != null:
		if typeof(origin) != TYPE_ARRAY or origin.size() < 2:
			return false
	return true

func _build_cell(cell: Vector2i, raw: Dictionary) -> void:
	var root := Node3D.new()
	root.name = "Chunk_%d_%d" % [cell.x, cell.y]
	add_child(root)

	var terrain := _parse_terrain(raw.get("terrain", {}), cell)
	_build_terrain(terrain, cell, root)

	var colliders: Array = []
	var items: Array = []
	items.append_array(_as_array(raw.get("props")))
	items.append_array(_as_array(raw.get("objects")))
	_cell_object_ids[cell] = []
	for item in items:
		for col in _as_array(item.get("colliders")):
			colliders.append(_parse_collider(col))
		_spawn_prop(item, root, cell)

	_cells[cell] = {"terrain": terrain, "colliders": colliders, "node": root}

func height_at(x: float, z: float) -> float:
	var cell := cell_of(x, z)
	var data = _cells.get(cell)
	if data == null:
		return NAN
	return _terrain_height(data.terrain, cell, x, z)

func colliders_near(x: float, z: float) -> Array:
	var out: Array = []
	var c := cell_of(x, z)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var data = _cells.get(Vector2i(c.x + dx, c.y + dz))
			if data != null:
				out.append_array(data.colliders)
	return out

func _terrain_height(t: Dictionary, cell: Vector2i, x: float, z: float) -> float:
	var x0c: float = float(cell.x) * CELL_SIZE
	var z0c: float = float(cell.y) * CELL_SIZE
	if x < x0c or x > x0c + CELL_SIZE or z < z0c or z > z0c + CELL_SIZE:
		return NAN
	if str(t.get("type", "flat")) == "flat":
		return float(t.get("ground_y", 0.0))

	var samples: Vector2i = t.samples
	var w: int = samples.x
	var hgt: int = samples.y
	var step: float = float(t.step)
	var heights: PackedFloat32Array = t.heights
	if w < 2 or hgt < 2 or step <= 0.0 or heights.size() < w * hgt:
		return NAN
	var origin: Vector2 = t.origin
	var fx: float = (x - origin.x) / step
	var fz: float = (z - origin.y) / step
	if fx < 0.0 or fz < 0.0 or fx > float(w - 1) or fz > float(hgt - 1):
		return NAN
	var ix: int = mini(int(fx), w - 2)
	var iz: int = mini(int(fz), hgt - 2)
	var tx: float = fx - float(ix)
	var tz: float = fz - float(iz)
	var i: int = iz * w + ix
	var h00: float = heights[i]
	var h10: float = heights[i + 1]
	var h01: float = heights[i + w]
	var h11: float = heights[i + w + 1]
	var top: float = h00 + (h10 - h00) * tx
	var bottom: float = h01 + (h11 - h01) * tx
	return top + (bottom - top) * tz

func _parse_terrain(raw: Dictionary, cell: Vector2i) -> Dictionary:
	if raw.get("type", "flat") == "flat":
		return {"type": "flat", "ground_y": float(raw.get("ground_y", 0.0))}

	var samples_raw = raw.get("samples", [2, 2])
	var w := 2
	var hgt := 2
	if typeof(samples_raw) == TYPE_ARRAY and samples_raw.size() >= 2:
		w = int(samples_raw[0])
		hgt = int(samples_raw[1])
	var heights := PackedFloat32Array()
	var heights_raw = raw.get("heights", [])
	if typeof(heights_raw) == TYPE_ARRAY:
		for v in heights_raw:
			heights.append(float(v))
	var origin_raw = raw.get("origin", [cell.x * CELL_SIZE, cell.y * CELL_SIZE])
	var origin := Vector2(float(cell.x) * CELL_SIZE, float(cell.y) * CELL_SIZE)
	if typeof(origin_raw) == TYPE_ARRAY and origin_raw.size() >= 2:
		origin = Vector2(float(origin_raw[0]), float(origin_raw[1]))
	return {
		"type": "heightmap",
		"samples": Vector2i(w, hgt),
		"step": float(raw.get("step", 1.0)),
		"origin": origin,
		"heights": heights,
	}

func _as_array(value) -> Array:
	return value if typeof(value) == TYPE_ARRAY else []

func _parse_collider(raw: Dictionary) -> Dictionary:
	var center: Array = raw.get("center", [0, 0, 0])
	var out := {
		"type": str(raw.get("type", "box")),
		"center": Vector3(float(center[0]), float(center[1]), float(center[2])),
	}
	if out.type == "box":
		var s: Array = raw.get("size", [1, 1, 1])
		out["size"] = Vector3(float(s[0]), float(s[1]), float(s[2]))
	else:
		out["radius"] = float(raw.get("radius", 0.5))
		out["height"] = float(raw.get("height", 1.0))
	return out

func _spawn_prop(item: Dictionary, root: Node3D, cell: Vector2i) -> void:
	var scene_path := str(item.get("scene", ""))
	if scene_path == "" or not ResourceLoader.exists(scene_path):
		push_warning("Нет сцены пропа: %s" % scene_path)
		return
	var packed: PackedScene = load(scene_path)
	if packed == null:
		return
	var inst := packed.instantiate() as Node3D
	if inst == null:
		return

	var pos: Array = item.get("pos", [0, 0, 0])
	var rot: Array = item.get("rot", [0, 0, 0])
	inst.position = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
	inst.rotation = Vector3(float(rot[0]), float(rot[1]), float(rot[2]))
	root.add_child(inst)

	if item.has("id"):
		var object_id := str(item["id"])
		var default_active := bool(item.get("active", true))
		inst.set_meta("object_id", object_id)
		inst.set_meta("default_active", default_active)
		_prepare_object_collisions(inst)
		_object_nodes[object_id] = inst
		if not _cell_object_ids.has(cell):
			_cell_object_ids[cell] = []
		_cell_object_ids[cell].append(object_id)
		_apply_object_filters(inst, object_id, default_active)

func _build_terrain(terrain: Dictionary, cell: Vector2i, root: Node3D) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = GROUND_COLOR
	mat.roughness = 0.9
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	if str(terrain.get("type", "flat")) == "flat":
		var body := StaticBody3D.new()
		body.collision_layer = 1
		body.position = Vector3(
			float(cell.x) * CELL_SIZE + CELL_SIZE * 0.5,
			float(terrain.ground_y) - 0.25,
			float(cell.y) * CELL_SIZE + CELL_SIZE * 0.5
		)
		var mesh_inst := MeshInstance3D.new()
		var box_mesh := BoxMesh.new()
		box_mesh.size = Vector3(CELL_SIZE, 0.5, CELL_SIZE)
		mesh_inst.mesh = box_mesh
		mesh_inst.material_override = mat
		body.add_child(mesh_inst)
		var shape_node := CollisionShape3D.new()
		var box_shape := BoxShape3D.new()
		box_shape.size = Vector3(CELL_SIZE, 0.5, CELL_SIZE)
		shape_node.shape = box_shape
		body.add_child(shape_node)
		root.add_child(body)
		return

	var samples: Vector2i = terrain.samples
	var w: int = samples.x
	var hgt: int = samples.y
	var step: float = float(terrain.step)
	var heights: PackedFloat32Array = terrain.heights
	var origin: Vector2 = terrain.origin
	if w < 2 or hgt < 2 or step <= 0.0 or heights.size() < w * hgt:
		push_warning("ChunkManager: некорректная heightmap-терраин в клетке %d,%d" % [cell.x, cell.y])
		return

	var array_mesh := TerrainMesh.build(heights, w, hgt, step)

	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = array_mesh
	mesh_inst.material_override = mat
	mesh_inst.position = Vector3(origin.x, 0.0, origin.y)
	root.add_child(mesh_inst)

	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape_node := CollisionShape3D.new()
	if is_equal_approx(step, 1.0):
		var hmap := HeightMapShape3D.new()
		hmap.map_width = w
		hmap.map_depth = hgt
		hmap.map_data = heights
		shape_node.shape = hmap
		body.position = Vector3(
			origin.x + float(w - 1) * step * 0.5,
			0.0,
			origin.y + float(hgt - 1) * step * 0.5
		)
	else:
		shape_node.shape = array_mesh.create_trimesh_shape()
		body.position = Vector3(origin.x, 0.0, origin.y)
	body.add_child(shape_node)
	root.add_child(body)

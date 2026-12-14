extends Node3D

const CELL_SIZE := 32.0
const GROUND_COLOR := Color(0.309804, 0.427451, 0.309804)
const VISUAL_RADIUS := 2
const UNLOAD_RADIUS := 3

var _cells := {}
var _loading := {}
var _missing := {}

func loaded_cells() -> Array:
	return _cells.keys()

func has_cell(cell: Vector2i) -> bool:
	return _cells.has(cell)

func cell_size() -> float:
	return CELL_SIZE

func cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori(x / CELL_SIZE), floori(z / CELL_SIZE))

func load_cell(cell: Vector2i) -> void:
	if _cells.has(cell) or _loading.has(cell) or _missing.has(cell):
		return
	_loading[cell] = true
	var res: Dictionary = await ApiClient.fetch_chunk(cell.x, cell.y)
	_loading.erase(cell)
	var status := str(res.get("status", "error"))
	if status == "missing":
		_missing[cell] = true
		return
	if status != "ok" or _cells.has(cell):
		return
	_build_cell(cell, res.chunk)

func unload_cell(cell: Vector2i) -> void:
	var data = _cells.get(cell)
	if data == null:
		return
	if data.node != null:
		data.node.queue_free()
	_cells.erase(cell)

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
	for item in items:
		for col in _as_array(item.get("colliders")):
			colliders.append(_parse_collider(col))
		_spawn_prop(item, root)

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
	var origin: Vector2 = t.origin
	var fx: float = (x - origin.x) / step
	var fz: float = (z - origin.y) / step
	if fx < 0.0 or fz < 0.0 or fx > float(w - 1) or fz > float(hgt - 1):
		return NAN
	var ix: int = mini(int(fx), w - 2)
	var iz: int = mini(int(fz), hgt - 2)
	var tx: float = fx - float(ix)
	var tz: float = fz - float(iz)
	var heights: PackedFloat32Array = t.heights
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

	var samples: Array = raw.get("samples", [2, 2])
	var heights := PackedFloat32Array()
	for v in raw.get("heights", []):
		heights.append(float(v))
	var origin: Array = raw.get("origin", [cell.x * CELL_SIZE, cell.y * CELL_SIZE])
	return {
		"type": "heightmap",
		"samples": Vector2i(int(samples[0]), int(samples[1])),
		"step": float(raw.get("step", 1.0)),
		"origin": Vector2(float(origin[0]), float(origin[1])),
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

func _spawn_prop(item: Dictionary, root: Node3D) -> void:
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
	if item.has("id"):
		inst.set_meta("object_id", str(item["id"]))
		if inst is CollisionObject3D:
			inst.collision_layer = inst.collision_layer | 2
	root.add_child(inst)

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

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in hgt:
		for i in w:
			var hl := heights[j * w + maxi(i - 1, 0)]
			var hr := heights[j * w + mini(i + 1, w - 1)]
			var hu := heights[maxi(j - 1, 0) * w + i]
			var hd := heights[mini(j + 1, hgt - 1) * w + i]
			var normal := Vector3(-(hr - hl) / (2.0 * step), 1.0, -(hd - hu) / (2.0 * step))
			st.set_normal(normal.normalized())
			st.set_uv(Vector2(float(i) / float(w - 1), float(j) / float(hgt - 1)))
			st.add_vertex(Vector3(i * step, heights[j * w + i], j * step))
	for j in hgt - 1:
		for i in w - 1:
			var a := j * w + i
			var b := a + 1
			var c := a + w
			var d := c + 1
			st.add_index(a)
			st.add_index(b)
			st.add_index(c)
			st.add_index(b)
			st.add_index(d)
			st.add_index(c)
	var array_mesh := st.commit()

	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = array_mesh
	mesh_inst.material_override = mat
	mesh_inst.position = Vector3(origin.x, 0.0, origin.y)
	root.add_child(mesh_inst)

	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.position = Vector3(origin.x, 0.0, origin.y)
	var shape_node := CollisionShape3D.new()
	var hmap := HeightMapShape3D.new()
	hmap.map_width = w
	hmap.map_depth = hgt
	hmap.map_data = heights
	shape_node.shape = hmap
	body.add_child(shape_node)
	root.add_child(body)

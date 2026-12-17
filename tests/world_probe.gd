extends SceneTree

var _failures: Array[String] = []

func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		push_error(message)

func _init() -> void:
	await process_frame
	await _test_terrain()
	await _test_heightmap_collision()
	_test_chunk_failures()
	_test_teleport_unload()
	_test_state_signal_order()
	if _failures.is_empty():
		print("world_probe: OK")
		quit(0)
	else:
		print("world_probe: FAILED (%d)" % _failures.size())
		quit(1)

func _make_flat(cell: Vector2i, ground_y: float) -> Dictionary:
	return {
		"terrain": {"type": "flat", "ground_y": ground_y},
		"props": [],
		"objects": [],
	}

func _make_heightmap(cell: Vector2i, w: int, hgt: int, step: float, origin: Vector2, height: float) -> Dictionary:
	var heights: Array = []
	heights.resize(w * hgt)
	heights.fill(height)
	return {
		"terrain": {
			"type": "heightmap",
			"samples": [w, hgt],
			"step": step,
			"origin": [origin.x, origin.y],
			"heights": heights,
		},
		"props": [],
		"objects": [],
	}

func _test_terrain() -> void:
	var TerrainMesh = load("res://world/terrain_mesh.gd")
	var bad: ArrayMesh = TerrainMesh.build(PackedFloat32Array([0.0]), 1, 1, 1.0)
	_check(bad.get_surface_count() == 0, "TerrainMesh: samples < 2 должен вернуть пустой меш")
	var good: ArrayMesh = TerrainMesh.build(PackedFloat32Array([0.0, 0.0, 0.0, 0.0]), 2, 2, 1.0)
	_check(good.get_surface_count() == 1, "TerrainMesh: корректный heightmap должен построить поверхность")

	var cm = load("res://world/ChunkManager.gd").new()
	get_root().add_child(cm)
	await process_frame
	cm._build_cell(Vector2i(0, 0), _make_flat(Vector2i(0, 0), 2.5))
	cm._build_cell(Vector2i(1, 0), _make_flat(Vector2i(1, 0), 3.5))
	_check(is_equal_approx(cm.height_at(0.0, 0.0), 2.5), "height_at: угол клетки")
	_check(is_equal_approx(cm.height_at(31.999, 31.999), 2.5), "height_at: граница клетки изнутри")
	_check(is_equal_approx(cm.height_at(32.0, 16.0), 3.5), "height_at: общая граница клеток")
	_check(is_equal_approx(cm.height_at(63.999, 0.0), 3.5), "height_at: дальний угол клетки")
	_check(is_nan(cm.height_at(-0.001, 0.0)), "height_at: отсутствующая клетка")

	var hm := _make_heightmap(Vector2i(2, 0), 3, 3, 1.0, Vector2(64.0, 0.0), 4.0)
	hm.terrain.heights = [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
	cm._build_cell(Vector2i(2, 0), hm)
	_check(is_equal_approx(cm.height_at(64.0, 0.0), 0.0), "height_at: origin heightmap")
	_check(is_equal_approx(cm.height_at(66.0, 2.0), 8.0), "height_at: край heightmap")
	_check(is_equal_approx(cm.height_at(65.0, 1.0), 4.0), "height_at: центр heightmap")
	_check(is_nan(cm.height_at(66.1, 0.0)), "height_at: за пределами heightmap")
	cm.queue_free()
	await process_frame

func _test_heightmap_collision() -> void:
	var cm = load("res://world/ChunkManager.gd").new()
	get_root().add_child(cm)
	var cell := Vector2i(1, 0)
	cm._build_cell(cell, _make_heightmap(cell, 33, 33, 1.0, Vector2(32.0, 0.0), 3.0))
	var cell2 := Vector2i(2, 0)
	cm._build_cell(cell2, _make_heightmap(cell2, 3, 3, 2.0, Vector2(64.0, 0.0), 4.0))
	await physics_frame
	await physics_frame
	var space = cm.get_world_3d().direct_space_state
	for p in [Vector2(32.1, 16.0), Vector2(63.9, 16.0), Vector2(48.0, 0.1), Vector2(48.0, 31.9)]:
		var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, 100.0, p.y), Vector3(p.x, -100.0, p.y))
		q.collision_mask = 1
		var hit: Dictionary = space.intersect_ray(q)
		_check(not hit.is_empty() and absf(float(hit.position.y) - 3.0) < 0.01, "heightmap collision: попадание внутри клетки %s" % str(p))
	for p in [Vector2(31.9, 16.0), Vector2(64.1, 16.0), Vector2(48.0, 32.1)]:
		var q2 := PhysicsRayQueryParameters3D.create(Vector3(p.x, 100.0, p.y), Vector3(p.x, -100.0, p.y))
		q2.collision_mask = 1
		var hit2: Dictionary = space.intersect_ray(q2)
		_check(hit2.is_empty(), "heightmap collision: не должно быть попадания вне клетки %s" % str(p))
	for p in [Vector2(64.1, 2.0), Vector2(67.9, 2.0)]:
		var q3 := PhysicsRayQueryParameters3D.create(Vector3(p.x, 100.0, p.y), Vector3(p.x, -100.0, p.y))
		q3.collision_mask = 1
		var hit3: Dictionary = space.intersect_ray(q3)
		_check(not hit3.is_empty() and absf(float(hit3.position.y) - 4.0) < 0.01, "heightmap collision: step != 1 %s" % str(p))
	cm.queue_free()
	await process_frame

func _test_chunk_failures() -> void:
	var cm = load("res://world/ChunkManager.gd").new()
	get_root().add_child(cm)
	await process_frame
	var cell := Vector2i(5, 5)
	cm._record_failure(cell, "missing")
	_check(cm.is_missing(cell), "missing: клетка помечена missing")
	var failed: Dictionary = cm.failures()
	_check(failed.has(cell), "missing: клетка в failures")
	var retry_at := int(failed[cell].get("retry_at", 0))
	_check(retry_at > Time.get_ticks_msec(), "missing: retry_at в будущем")
	_check(retry_at < Time.get_ticks_msec() + 120000, "missing: 404 не кешируется навсегда")
	_check(cm._retry_delay_ms("missing", 1) == cm.MISSING_RETRY_MS, "missing: TTL")
	_check(cm._retry_delay_ms("error", 2) == 2000, "error: экспоненциальный ретрай")
	_check(cm._retry_delay_ms("error", 20) == cm.ERROR_RETRY_MAX_MS, "error: ограничение ретрая")
	cm.unload_cell(cell)
	_check(not cm.is_failed(cell), "missing: unload сбрасывает ошибку")
	cm.queue_free()
	await process_frame

func _test_teleport_unload() -> void:
	var cm = load("res://world/ChunkManager.gd").new()
	get_root().add_child(cm)
	await process_frame
	cm._build_cell(Vector2i(0, 0), _make_flat(Vector2i(0, 0), 1.0))
	cm._build_cell(Vector2i(1, 0), _make_flat(Vector2i(1, 0), 1.0))
	_check(cm.loaded_cells().size() == 2, "teleport: клетки загружены до синхронизации")
	cm.sync(Vector2i(20, 20), [])
	_check(cm.loaded_cells().is_empty(), "teleport: старые клетки выгружены")
	_check(cm.wanted_cells().is_empty(), "teleport: wanted пуст")
	cm.queue_free()
	await process_frame

func _test_state_signal_order() -> void:
	var gs = get_root().get_node("GameState")
	var order: Array[String] = []
	var on_local := func(_ent: Dictionary) -> void: order.append("local")
	var on_cells := func() -> void: order.append("cells")
	var on_snapshot := func() -> void: order.append("snapshot")
	gs.local_updated.connect(on_local)
	gs.cells_changed.connect(on_cells)
	gs.snapshot_applied.connect(on_snapshot)
	gs.reset()
	gs.player_id = "p1"
	gs.apply_chunk_enter({
		"tick": 1,
		"cells": [[0, 0]],
		"players": {"p1": {"x": 1.0, "y": 0.0, "z": 2.0}},
	})
	_check(order == ["local", "cells"], "GameState: local_updated до cells_changed")
	order.clear()
	gs.apply_snapshot({
		"tick": 2,
		"players": {"p1": {"x": 3.0, "y": 0.0, "z": 4.0}},
	})
	_check(order == ["local", "snapshot"], "GameState: snapshot_applied после local_updated")
	gs.reset()
	gs.local_updated.disconnect(on_local)
	gs.cells_changed.disconnect(on_cells)
	gs.snapshot_applied.disconnect(on_snapshot)

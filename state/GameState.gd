extends Node

signal entities_changed
signal cells_changed
signal local_updated(ent: Dictionary)
signal snapshot_applied
signal state_reset

const INTERP_TICKS := 2.0
const MAX_FRAMES := 90

var player_id: String = ""
var username: String = ""
var tick: int = 0
var tick_rate: int = 30
var movement: Dictionary = {}

var cells := {}
var players := {}
var npcs := {}
var objects := {}

var _frames: Array = []

func reset() -> void:
	player_id = ""
	username = ""
	tick = 0
	movement = {}
	cells.clear()
	players.clear()
	npcs.clear()
	objects.clear()
	_frames.clear()
	state_reset.emit()

func apply_welcome(data: Dictionary) -> void:
	reset()
	player_id = str(data.get("player_id", ""))
	username = str(data.get("username", ""))
	tick = int(data.get("tick", 0))
	tick_rate = int(data.get("tick_rate", 30))
	movement = data.get("movement", {})
	for c in data.get("cells", []):
		cells[Vector2i(int(c[0]), int(c[1]))] = true
	_merge_entities(data)
	_record_frame(tick)
	cells_changed.emit()
	entities_changed.emit()
	_emit_local()

func apply_snapshot(data: Dictionary) -> void:
	tick = int(data.get("tick", tick))
	players.clear()
	npcs.clear()
	objects.clear()
	_merge_entities(data)
	_record_frame(tick)
	entities_changed.emit()
	_emit_local()
	snapshot_applied.emit()

func apply_delta(data: Dictionary) -> void:
	tick = int(data.get("tick", tick))
	_merge_entities(data, _as_dict(data.get("removed")))
	_record_frame(tick)
	entities_changed.emit()
	_emit_local()

func apply_chunk_enter(data: Dictionary) -> void:
	tick = int(data.get("tick", tick))
	for c in data.get("cells", []):
		cells[Vector2i(int(c[0]), int(c[1]))] = true
	_merge_entities(data)
	_record_frame(tick)
	entities_changed.emit()
	_emit_local()
	cells_changed.emit()

func apply_chunk_leave(data: Dictionary) -> void:
	tick = int(data.get("tick", tick))
	for c in data.get("cells", []):
		cells.erase(Vector2i(int(c[0]), int(c[1])))
	_merge_entities({}, _as_dict(data.get("removed")))
	_record_frame(tick)
	entities_changed.emit()
	_emit_local()
	cells_changed.emit()

func _as_dict(value) -> Dictionary:
	return value if typeof(value) == TYPE_DICTIONARY else {}

func _ids(value) -> Array:
	return value if typeof(value) == TYPE_ARRAY else []

func _merge_entities(data: Dictionary, removed: Dictionary = {}) -> void:
	var data_players := _as_dict(data.get("players"))
	for id in data_players:
		players[id] = data_players[id]
	var data_npcs := _as_dict(data.get("npcs"))
	for id in data_npcs:
		npcs[id] = data_npcs[id]
	var data_objects := _as_dict(data.get("objects"))
	for id in data_objects:
		objects[id] = data_objects[id]
	for id in _ids(removed.get("players")):
		players.erase(id)
	for id in _ids(removed.get("npcs")):
		npcs.erase(id)
	for id in _ids(removed.get("objects")):
		objects.erase(id)

func _emit_local() -> void:
	if players.has(player_id):
		local_updated.emit(players[player_id])

func _record_frame(frame_tick: int) -> void:
	var ents := {}
	for id in players:
		var e: Dictionary = players[id]
		ents["p:" + str(id)] = {
			"p": Vector3(float(e.x), float(e.y), float(e.z)),
			"yaw": float(e.get("yaw", 0.0)),
		}
	for id in npcs:
		var n: Dictionary = npcs[id]
		ents["n:" + str(id)] = {
			"p": Vector3(float(n.x), float(n.y), float(n.z)),
			"yaw": float(n.get("yaw", 0.0)),
		}

	if _frames.size() > 0:
		var last: Dictionary = _frames[_frames.size() - 1]
		if last.tick == frame_tick:
			_frames[_frames.size() - 1] = {"tick": frame_tick, "ents": ents}
			return
		if last.tick > frame_tick:
			return
	_frames.append({"tick": frame_tick, "ents": ents})
	while _frames.size() > MAX_FRAMES:
		_frames.pop_front()

func latest_tick() -> int:
	if _frames.is_empty():
		return 0
	return int(_frames[_frames.size() - 1].tick)

func render_tick() -> float:
	return float(latest_tick()) - INTERP_TICKS

func sample(key: String, rt: float) -> Dictionary:
	if _frames.is_empty():
		return {}

	var before := 0
	for i in _frames.size():
		if float(_frames[i].tick) <= rt:
			before = i
		else:
			break

	var f0: Dictionary = _frames[before]
	var e0 = f0.ents.get(key)

	if before + 1 >= _frames.size():
		if e0 != null:
			return e0
		for i in range(before - 1, -1, -1):
			var prev = _frames[i].ents.get(key)
			if prev != null:
				return prev
		return {}

	var f1: Dictionary = _frames[before + 1]
	var e1 = f1.ents.get(key)
	if e0 == null:
		if e1 != null:
			return e1
		for i in range(before + 2, _frames.size()):
			var nxt = _frames[i].ents.get(key)
			if nxt != null:
				return nxt
		for i in range(before - 1, -1, -1):
			var prev = _frames[i].ents.get(key)
			if prev != null:
				return prev
		return {}
	if e1 == null:
		return e0

	var span := float(f1.tick - f0.tick)
	if span <= 0.0:
		return e1
	var t := clampf((rt - float(f0.tick)) / span, 0.0, 1.0)
	return {
		"p": (e0.p as Vector3).lerp(e1.p as Vector3, t),
		"yaw": lerp_angle(float(e0.yaw), float(e1.yaw), t),
	}

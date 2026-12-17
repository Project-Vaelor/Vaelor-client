extends Node

signal entities_changed
signal cells_changed
signal local_updated(ent: Dictionary)
signal snapshot_applied
signal state_reset

const INTERP_TICKS := 2.0
const MAX_FRAMES := 24
const MAX_EXTRAPOLATION_TICKS := 3.0
const MAX_EXTRAPOLATION_DELTA := 4.0
const MAX_EXTRAPOLATION_DISTANCE := 1.0
const MAX_CLOCK_SNAP_TICKS := 5.0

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
var _timeline_ready: bool = false
var _timeline_tick: float = 0.0
var _timeline_msec: int = 0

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
	_timeline_ready = false
	_timeline_tick = 0.0
	_timeline_msec = 0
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

	var sync_timeline := _frames.is_empty()
	if _frames.size() > 0:
		var last: Dictionary = _frames[_frames.size() - 1]
		if last.tick == frame_tick:
			_frames[_frames.size() - 1] = {"tick": frame_tick, "ents": ents}
			return
		if last.tick > frame_tick:
			return
		sync_timeline = true
	_frames.append({"tick": frame_tick, "ents": ents})
	while _frames.size() > MAX_FRAMES:
		_frames.pop_front()
	if sync_timeline:
		_sync_timeline(frame_tick, Time.get_ticks_msec())

func _sync_timeline(frame_tick: int, now_msec: int) -> void:
	var target := float(frame_tick) - INTERP_TICKS
	if not _timeline_ready:
		_timeline_tick = target
		_timeline_msec = now_msec
		_timeline_ready = true
		return
	var current := _render_tick_at(now_msec)
	var error := target - current
	if absf(error) > MAX_CLOCK_SNAP_TICKS:
		_timeline_tick = target
		_timeline_msec = now_msec
	elif error > 0.0:
		# Плавно догоняем серверное время, если пакеты пришли с запозданием.
		_timeline_tick = current + minf(error, 0.25)
		_timeline_msec = now_msec

func _render_tick_at(now_msec: int) -> float:
	if not _timeline_ready:
		return 0.0
	var elapsed := float(now_msec - _timeline_msec) / 1000.0
	return _timeline_tick + elapsed * float(maxi(tick_rate, 1))

func latest_tick() -> int:
	if _frames.is_empty():
		return 0
	return int(_frames[_frames.size() - 1].tick)

func render_tick(now_msec: int = -1) -> float:
	if now_msec < 0:
		now_msec = Time.get_ticks_msec()
	return _render_tick_at(now_msec)

func _find_frame_index(rt: float) -> int:
	var lo := 0
	var hi := _frames.size() - 1
	var result := -1
	while lo <= hi:
		var mid := (lo + hi) >> 1
		if float(_frames[mid].tick) <= rt:
			result = mid
			lo = mid + 1
		else:
			hi = mid - 1
	return result

func _find_entity_frame_forward(start: int, key: String) -> int:
	var index := maxi(start, 0)
	while index < _frames.size():
		if _frames[index].ents.get(key) != null:
			return index
		index += 1
	return -1

func _find_entity_frame_backward(start: int, key: String) -> int:
	var index := mini(start, _frames.size() - 1)
	while index >= 0:
		if _frames[index].ents.get(key) != null:
			return index
		index -= 1
	return -1

func _extrapolate_sample(
	key: String, before: int, rt: float, e_last: Dictionary
) -> Dictionary:
	var last_tick := float(_frames[before].tick)
	var ext_ticks := clampf(rt - last_tick, 0.0, MAX_EXTRAPOLATION_TICKS)
	if ext_ticks <= 0.0:
		return e_last
	var prev := _find_entity_frame_backward(before - 1, key)
	if prev < 0:
		return e_last
	var e_prev: Dictionary = _frames[prev].ents[key]
	var span := float(_frames[before].tick - _frames[prev].tick)
	if span <= 0.0:
		return e_last
	var delta_p: Vector3 = (e_last.p as Vector3) - (e_prev.p as Vector3)
	if delta_p.length() > MAX_EXTRAPOLATION_DELTA:
		return e_last
	var delta_yaw := wrapf(float(e_last.yaw) - float(e_prev.yaw), -PI, PI)
	var ratio := ext_ticks / span
	var damping := 1.0 - 0.5 * (ext_ticks / MAX_EXTRAPOLATION_TICKS)
	var offset := delta_p * ratio * damping
	if offset.length() > MAX_EXTRAPOLATION_DISTANCE:
		offset = offset.normalized() * MAX_EXTRAPOLATION_DISTANCE
	return {
		"p": (e_last.p as Vector3) + offset,
		"yaw": float(e_last.yaw) + delta_yaw * ratio * damping,
	}

func sample(key: String, rt: float) -> Dictionary:
	if _frames.is_empty():
		return {}

	var before := _find_frame_index(rt)
	if before < 0:
		var first := _find_entity_frame_forward(0, key)
		if first < 0:
			return {}
		return _frames[first].ents[key]

	var e0 = _frames[before].ents.get(key)
	if e0 == null:
		var future := _find_entity_frame_forward(before + 1, key)
		if future < 0:
			return {}
		return _frames[future].ents[key]

	if before + 1 >= _frames.size():
		return _extrapolate_sample(key, before, rt, e0)

	var e1 = _frames[before + 1].ents.get(key)
	if e1 == null:
		return e0

	var span := float(_frames[before + 1].tick - _frames[before].tick)
	if span <= 0.0:
		return e1
	var t := clampf((rt - float(_frames[before].tick)) / span, 0.0, 1.0)
	return {
		"p": (e0.p as Vector3).lerp(e1.p as Vector3, t),
		"yaw": lerp_angle(float(e0.yaw), float(e1.yaw), t),
	}

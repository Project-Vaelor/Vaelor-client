extends SceneTree

var _failures: Array[String] = []
var _gs

func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		push_error(message)

func _approx(a: float, b: float, eps: float = 0.001) -> bool:
	return absf(a - b) <= eps

func _player(x: float, z: float = 0.0, yaw: float = 0.0) -> Dictionary:
	return {"x": x, "y": 0.0, "z": z, "yaw": yaw}

func _welcome(tick: int, players: Dictionary = {}) -> void:
	_gs.reset()
	_gs.apply_welcome({
		"player_id": "local",
		"username": "Hero",
		"tick": tick,
		"tick_rate": 60,
		"movement": {},
		"cells": [[0, 0]],
		"players": players,
		"npcs": {},
		"objects": {},
	})

func _delta(tick: int, players: Dictionary = {}, removed_players: Array = []) -> void:
	_gs.apply_delta({
		"tick": tick,
		"players": players,
		"npcs": {},
		"objects": {},
		"removed": {"players": removed_players, "npcs": [], "objects": []},
	})

func _init() -> void:
	await process_frame
	_gs = get_root().get_node("GameState")

	_test_render_clock_is_wall_clock()
	_test_interpolation_between_frames()
	_test_jitter_gaps()
	_test_deletion_and_single_frame()
	_test_extrapolation_and_teleport_guard()
	_test_buffer_is_bounded()

	if _failures.is_empty():
		print("interpolation_probe: OK")
		quit(0)
	else:
		print("interpolation_probe: FAILED (%d) %s" % [_failures.size(), str(_failures)])
		quit(1)

func _test_render_clock_is_wall_clock() -> void:
	_welcome(10, {"p1": _player(0.0)})
	var now := Time.get_ticks_msec()
	var rt_a: float = _gs.render_tick(now)
	var rt_b: float = _gs.render_tick(now + 100)
	_check(_approx(rt_b - rt_a, 6.0), "render_tick должен идти по wall-clock: %f -> %f" % [rt_a, rt_b])
	_check(_approx(rt_a, 8.0, 0.1), "render_tick стартует с задержкой INTERP_TICKS: %f" % rt_a)

func _test_interpolation_between_frames() -> void:
	_welcome(0, {"p1": _player(0.0, 0.0, 0.0)})
	_delta(10, {"p1": _player(10.0, 4.0, 1.0)})
	var mid: Dictionary = _gs.sample("p:p1", 5.0)
	_check(not mid.is_empty() and _approx(float(mid.p.x), 5.0), "interp x at 5: %s" % str(mid))
	_check(not mid.is_empty() and _approx(float(mid.p.z), 2.0), "interp z at 5: %s" % str(mid))
	_check(not mid.is_empty() and _approx(float(mid.yaw), 0.5), "interp yaw at 5: %s" % str(mid))
	var quarter: Dictionary = _gs.sample("p:p1", 2.5)
	_check(_approx(float(quarter.p.x), 2.5), "interp x at 2.5: %s" % str(quarter))

func _test_jitter_gaps() -> void:
	_welcome(0, {"p1": _player(0.0)})
	_delta(4, {"p1": _player(4.0)})
	_delta(10, {"p1": _player(10.0)})
	var a: Dictionary = _gs.sample("p:p1", 2.0)
	_check(_approx(float(a.p.x), 2.0), "gap interp 0..4: %s" % str(a))
	var b: Dictionary = _gs.sample("p:p1", 7.0)
	_check(_approx(float(b.p.x), 7.0), "gap interp 4..10: %s" % str(b))
	var c: Dictionary = _gs.sample("p:p1", 4.0)
	_check(_approx(float(c.p.x), 4.0), "exact frame tick: %s" % str(c))

func _test_deletion_and_single_frame() -> void:
	_welcome(0, {"p1": _player(3.0)})
	_delta(10, {}, ["p1"])
	var before_removal: Dictionary = _gs.sample("p:p1", 5.0)
	_check(not before_removal.is_empty() and _approx(float(before_removal.p.x), 3.0), "до удаления сущность видна: %s" % str(before_removal))
	var after_removal: Dictionary = _gs.sample("p:p1", 10.0)
	_check(after_removal.is_empty(), "после удаления sample пуст: %s" % str(after_removal))
	check_missing(_gs.sample("p:missing", 5.0))

	_welcome(5, {"p1": _player(7.0)})
	for rt in [0.0, 5.0, 20.0]:
		var single: Dictionary = _gs.sample("p:p1", rt)
		_check(not single.is_empty() and _approx(float(single.p.x), 7.0), "single frame rt=%f: %s" % [rt, str(single)])

func check_missing(sample: Dictionary) -> void:
	_check(sample.is_empty(), "неизвестная сущность должна вернуть {}: %s" % str(sample))

func _test_extrapolation_and_teleport_guard() -> void:
	_welcome(0, {"p1": _player(0.0)})
	_delta(1, {"p1": _player(0.1)})
	var near: Dictionary = _gs.sample("p:p1", 2.0)
	_check(not near.is_empty() and float(near.p.x) > 0.1, "экстраполяция должна двигать вперёд: %s" % str(near))
	_check(float(near.p.x) < 0.2, "экстраполяция ограничена: %s" % str(near))
	var far: Dictionary = _gs.sample("p:p1", 20.0)
	var farther: Dictionary = _gs.sample("p:p1", 100.0)
	_check(_approx(float(far.p.x), float(farther.p.x)), "экстраполяция должна упираться в предел: %s / %s" % [str(far), str(farther)])
	_check(float(far.p.x) <= 0.26, "предел экстраполяции слишком большой: %s" % str(far))

	_welcome(0, {"p1": _player(0.0)})
	_delta(1, {"p1": _player(10.0)})
	var teleport: Dictionary = _gs.sample("p:p1", 2.0)
	_check(not teleport.is_empty() and _approx(float(teleport.p.x), 10.0), "телепорт не должен экстраполироваться: %s" % str(teleport))

func _test_buffer_is_bounded() -> void:
	_welcome(0, {"p1": _player(0.0)})
	for i in range(1, 100):
		_delta(i, {"p1": _player(float(i))})
	_check(_gs._frames.size() <= _gs.MAX_FRAMES, "буфер кадров ограничен: %d" % _gs._frames.size())
	_check(_gs._frames.size() >= 2, "буфер должен хранить последние кадры: %d" % _gs._frames.size())

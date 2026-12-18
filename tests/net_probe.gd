extends SceneTree

class MockServer:
	extends Node

	var port: int = 0
	var server := TCPServer.new()
	var clients: Array = []

	func start() -> int:
		if server.listen(0, "127.0.0.1") != OK:
			return 0
		port = server.get_local_port()
		return port

	func stop() -> void:
		server.stop()
		for c in clients:
			var peer: StreamPeerTCP = c["peer"]
			if peer != null:
				peer.disconnect_from_host()
		clients.clear()

	func _process(_delta: float) -> void:
		while server.is_connection_available():
			var peer := server.take_connection()
			peer.set_no_delay(true)
			clients.append({
				"peer": peer,
				"buf": PackedByteArray(),
				"upgraded": false,
				"handled": false,
				"held": false,
				"done": false,
				"no_pong": false,
				"close_at": -1,
				"force_close_at": -1,
				"close_sent": false,
				"char_id": "",
			})
		for i in range(clients.size() - 1, -1, -1):
			var c: Dictionary = clients[i]
			var peer: StreamPeerTCP = c["peer"]
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				clients.remove_at(i)
				continue
			var avail := peer.get_available_bytes()
			if avail > 0:
				var res := peer.get_partial_data(avail)
				if int(res[0]) == OK:
					var buf: PackedByteArray = c["buf"]
					buf.append_array(res[1])
					c["buf"] = buf
			if bool(c["upgraded"]):
				_process_ws(c)
			elif not bool(c["handled"]) and not bool(c["held"]):
				_process_http(c)

	func _find_header_end(buf: PackedByteArray) -> int:
		if buf.size() < 4:
			return -1
		for i in range(buf.size() - 3):
			if buf[i] == 13 and buf[i + 1] == 10 and buf[i + 2] == 13 and buf[i + 3] == 10:
				return i + 4
		return -1

	func _process_http(c: Dictionary) -> void:
		var buf: PackedByteArray = c["buf"]
		var end := _find_header_end(buf)
		if end < 0:
			return
		var header_text := buf.slice(0, end).get_string_from_utf8()
		var lines := header_text.split("\r\n")
		if lines.is_empty():
			return
		var parts := lines[0].split(" ")
		if parts.size() < 2:
			return
		var method := parts[0]
		var path := parts[1].split("?")[0]
		var headers := {}
		for j in range(1, lines.size()):
			var line := lines[j]
			var idx := line.find(":")
			if idx > 0:
				headers[line.substr(0, idx).strip_edges().to_lower()] = line.substr(idx + 1).strip_edges()
		var content_length := int(headers.get("content-length", "0"))
		if buf.size() < end + content_length:
			return
		var body := buf.slice(end, end + content_length).get_string_from_utf8()
		c["buf"] = buf.slice(end + content_length)
		c["handled"] = true
		_handle_request(c, method, path, headers, body)

	func _handle_request(c: Dictionary, method: String, path: String, headers: Dictionary, body: String) -> void:
		var auth := str(headers.get("authorization", ""))
		if path == "/api/login" and method == "POST":
			var data = JSON.parse_string(body)
			if typeof(data) != TYPE_DICTIONARY:
				data = {}
			var user := str(data.get("username", ""))
			if user == "slow":
				return
			if user == "invalid":
				_respond_text(c, 200, "not-json", "text/plain")
				return
			if user == "server":
				_respond_json(c, 500, {"error": "Внутренняя ошибка"})
				return
			if user == "conflict":
				_respond_json(c, 409, {"error": "Аккаунт заблокирован"})
				return
			if user == "bad" or str(data.get("password", "")) != "pass":
				_respond_json(c, 401, {"error": "Неверный логин или пароль"})
				return
			_respond_json(c, 200, {"token": "valid-token", "username": user, "max_characters": 10})
			return
		if path == "/api/characters":
			if auth != "Bearer valid-token":
				_respond_json(c, 401, {"error": "Unauthorized"})
				return
			if method == "POST":
				var data = JSON.parse_string(body)
				if typeof(data) != TYPE_DICTIONARY:
					data = {}
				var cname := str(data.get("name", ""))
				if cname == "slow":
					return
				if cname == "taken":
					_respond_json(c, 409, {"error": "Имя персонажа уже занято"})
					return
				if cname == "server":
					_respond_json(c, 500, {"error": "Ошибка"})
					return
				_respond_json(c, 201, {"character": {"id": 3, "name": cname, "level": 1}})
				return
			if method == "DELETE":
				_respond_json(c, 200, {"status": "ok"})
				return
			_respond_json(c, 200, {
				"characters": [{"id": 1, "name": "Hero", "level": 1}],
				"max_characters": 10,
			})
			return
		if path.begins_with("/api/chunk/"):
			if auth != "Bearer valid-token":
				_respond_text(c, 401, "Unauthorized", "text/plain")
				return
			var seg := path.split("/")
			if seg.size() < 5:
				_respond_text(c, 400, "Bad cell", "text/plain")
				return
			var cx := int(seg[3])
			var cz := int(seg[4])
			if cx == 99:
				_respond_text(c, 500, "boom", "text/plain")
				return
			_respond_json(c, 200, {
				"cell": [cx, cz],
				"terrain": {"type": "flat", "ground_y": 1.0},
				"props": [],
				"objects": [],
			})
			return
		if path == "/ws":
			if auth != "Bearer valid-token":
				_respond_text(c, 401, "Unauthorized", "text/plain")
				return
			var char_id := str(headers.get("x-character-id", ""))
			if char_id == "":
				_respond_text(c, 400, "Character required", "text/plain")
				return
			if char_id == "busy":
				_respond_text(c, 409, "Character already in game", "text/plain")
				return
			if char_id == "slow_ws":
				return
			if str(headers.get("upgrade", "")).to_lower() != "websocket":
				_respond_text(
					c, 400,
					"No WebSocket UPGRADE hdr: None\n Can 'Upgrade' only to 'WebSocket'.",
					"text/plain"
				)
				return
			var key := str(headers.get("sec-websocket-key", ""))
			var ctx := HashingContext.new()
			ctx.start(HashingContext.HASH_SHA1)
			ctx.update((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").to_utf8_buffer())
			var accept := Marshalls.raw_to_base64(ctx.finish())
			var peer: StreamPeerTCP = c["peer"]
			peer.put_data((
				"HTTP/1.1 101 Switching Protocols\r\n" +
				"Upgrade: websocket\r\n" +
				"Connection: Upgrade\r\n" +
				"Sec-WebSocket-Accept: %s\r\n\r\n" % accept
			).to_utf8_buffer())
			c["upgraded"] = true
			c["char_id"] = char_id
			if char_id == "no_welcome":
				return
			_send_welcome(c)
			if char_id == "drop":
				c["close_at"] = Time.get_ticks_msec() + 250
			elif char_id == "silent":
				c["no_pong"] = true
			return
		_respond_text(c, 404, "Not Found", "text/plain")

	func _respond_text(c: Dictionary, status: int, text: String, content_type: String) -> void:
		var body := text.to_utf8_buffer()
		var head := (
			"HTTP/1.1 %d %s\r\n" % [status, _status_text(status)] +
			"Content-Type: %s\r\n" % content_type +
			"Content-Length: %d\r\n" % body.size() +
			"Connection: close\r\n\r\n"
		)
		var out := head.to_utf8_buffer()
		out.append_array(body)
		(c["peer"] as StreamPeerTCP).put_data(out)
		c["done"] = true

	func _respond_json(c: Dictionary, status: int, obj: Dictionary) -> void:
		_respond_text(c, status, JSON.stringify(obj), "application/json")

	func _status_text(status: int) -> String:
		match status:
			200: return "OK"
			201: return "Created"
			400: return "Bad Request"
			401: return "Unauthorized"
			404: return "Not Found"
			409: return "Conflict"
			500: return "Internal Server Error"
		return "Status"

	func _send_welcome(c: Dictionary) -> void:
		var msg := {
			"type": "welcome",
			"player_id": "1",
			"username": "Hero",
			"tick": 1,
			"tick_rate": 60,
			"movement": {},
			"cells": [[0, 0]],
			"players": {"1": {"x": 2.0, "y": 1.0, "z": 3.0}},
			"npcs": {},
			"objects": {},
		}
		_send_ws_frame(c, 0x1, JSON.stringify(msg).to_utf8_buffer())

	func _send_ws_frame(c: Dictionary, opcode: int, payload: PackedByteArray) -> void:
		var out := PackedByteArray()
		out.append(0x80 | opcode)
		var n := payload.size()
		if n < 126:
			out.append(n)
		elif n < 65536:
			out.append(126)
			out.append((n >> 8) & 0xFF)
			out.append(n & 0xFF)
		else:
			out.append(127)
			for shift in [56, 48, 40, 32, 24, 16, 8, 0]:
				out.append((n >> shift) & 0xFF)
		out.append_array(payload)
		var peer: StreamPeerTCP = c["peer"]
		if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			peer.put_data(out)

	func _process_ws(c: Dictionary) -> void:
		var now := Time.get_ticks_msec()
		if int(c["close_at"]) > 0 and now >= int(c["close_at"]) and not bool(c["close_sent"]):
			var payload := PackedByteArray([0x03, 0xE9])
			payload.append_array("Server down".to_utf8_buffer())
			_send_ws_frame(c, 0x8, payload)
			c["close_sent"] = true
			c["close_at"] = -1
			c["force_close_at"] = now + 200
		if int(c["force_close_at"]) > 0 and now >= int(c["force_close_at"]):
			var peer: StreamPeerTCP = c["peer"]
			peer.disconnect_from_host()
			return

		var buf: PackedByteArray = c["buf"]
		while buf.size() >= 2:
			var b0 := buf[0]
			var b1 := buf[1]
			var opcode := b0 & 0x0F
			var masked := (b1 & 0x80) != 0
			var length := b1 & 0x7F
			var pos := 2
			if length == 126:
				if buf.size() < 4:
					break
				length = (buf[2] << 8) | buf[3]
				pos = 4
			elif length == 127:
				if buf.size() < 10:
					break
				length = 0
				for k in range(8):
					length = (length << 8) | buf[2 + k]
				pos = 10
			var mask := PackedByteArray()
			if masked:
				if buf.size() < pos + 4:
					break
				mask = buf.slice(pos, pos + 4)
				pos += 4
			if buf.size() < pos + length:
				break
			var payload := buf.slice(pos, pos + length)
			if masked:
				for k in range(payload.size()):
					payload[k] = payload[k] ^ mask[k % 4]
			buf = buf.slice(pos + length)
			if opcode == 0x9:
				if not bool(c["no_pong"]):
					_send_ws_frame(c, 0xA, payload)
			elif opcode == 0x8:
				if not bool(c["close_sent"]):
					_send_ws_frame(c, 0x8, payload)
				var peer: StreamPeerTCP = c["peer"]
				peer.disconnect_from_host()
				c["buf"] = buf
				return
		c["buf"] = buf


var failures: Array[String] = []
var events: Array = []
var mock: MockServer
var settings
var api
var flow
var net
var port: int = 0
var off_port: int = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error(message)

func _wait_until(cond: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if cond.call():
			return true
		await process_frame
	return cond.call()

func _wait_scene(path: String, timeout: float) -> bool:
	return await _wait_until(func(): return current_scene != null and current_scene.scene_file_path == path, timeout)

func _wait_disconnect(since: int, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < deadline:
		for i in range(since, events.size()):
			if str(events[i].get("type", "")) == "disconnected":
				return true
		await process_frame
	return false

func _last_event(kind: String) -> Dictionary:
	for i in range(events.size() - 1, -1, -1):
		if str(events[i].get("type", "")) == kind:
			return events[i]
	return {}

func _on_disconnected(reason: String) -> void:
	events.append({"type": "disconnected", "reason": reason, "kind": net.last_error_kind, "at": Time.get_ticks_msec()})

func _on_connected() -> void:
	events.append({"type": "connected", "at": Time.get_ticks_msec()})

func _on_message(pkg: Dictionary) -> void:
	events.append({"type": "message", "packet": str(pkg.get("type", "")), "at": Time.get_ticks_msec()})

func _has_message(name: String) -> bool:
	for e in events:
		if str(e.get("type", "")) == "message" and str(e.get("packet", "")) == name:
			return true
	return false

func _run_deferred_fetch(out: Array) -> void:
	var r: Dictionary = await api.fetch_characters()
	out.append(r)

func _init() -> void:
	await process_frame
	settings = get_root().get_node("Settings")
	api = get_root().get_node("ApiClient")
	flow = get_root().get_node("GameFlow")
	net = get_root().get_node("Network")

	var off_server := TCPServer.new()
	off_server.listen(0, "127.0.0.1")
	off_port = off_server.get_local_port()
	off_server.stop()

	mock = MockServer.new()
	get_root().add_child(mock)
	port = mock.start()
	check(port > 0, "mock server start")
	settings.server_url = "http://127.0.0.1:%d" % port
	api.request_timeout = 0.5
	api.probe_timeout = 0.4
	api.token = ""

	await _test_http_api()
	await _test_network_client()
	await _test_game_flow()
	await _test_menu_and_characters()

	mock.stop()
	mock.queue_free()
	if failures.is_empty():
		print("net_probe: OK")
		quit(0)
	else:
		print("net_probe: FAILED (%d) %s" % [failures.size(), str(failures)])
		quit(1)

func _test_http_api() -> void:
	var r: Dictionary = await api.login("bad", "pass")
	check(str(r.get("status", "")) == "error" and str(r.get("kind", "")) == "unauthorized" and str(r.get("error", "")) == "Неверный логин или пароль", "login 401: %s" % str(r))
	r = await api.login("server", "pass")
	check(str(r.get("status", "")) == "error" and str(r.get("kind", "")) == "server" and str(r.get("error", "")).contains("HTTP 500"), "login 500: %s" % str(r))
	r = await api.login("conflict", "pass")
	check(str(r.get("status", "")) == "error" and str(r.get("kind", "")) == "conflict" and str(r.get("error", "")).contains("заблокирован"), "login 409: %s" % str(r))
	r = await api.login("invalid", "pass")
	check(str(r.get("status", "")) == "error" and str(r.get("kind", "")) == "invalid_response", "login invalid body: %s" % str(r))
	r = await api.login("slow", "pass")
	check(str(r.get("status", "")) == "error" and str(r.get("kind", "")) == "timeout" and str(r.get("error", "")).contains("не отвечает"), "login timeout: %s" % str(r))
	r = await api.login("ok", "pass")
	check(str(r.get("status", "")) == "success" and api.token == "valid-token", "login success: %s" % str(r))

	var parallel: Array = []
	_run_deferred_fetch.call_deferred(parallel)
	var second: Dictionary = await api.fetch_characters()
	await _wait_until(func(): return parallel.size() == 1, 2.0)
	check(str(second.get("status", "")) == "ok" and parallel.size() == 1 and str(parallel[0].get("status", "")) == "ok", "parallel fetch: %s / %s" % [str(second), str(parallel)])

	var chars: Dictionary = await api.create_character("taken")
	check(str(chars.get("status", "")) == "error" and str(chars.get("kind", "")) == "conflict" and str(chars.get("error", "")).contains("занято"), "create 409: %s" % str(chars))
	chars = await api.create_character("slow")
	check(str(chars.get("status", "")) == "error" and str(chars.get("kind", "")) == "timeout", "create timeout: %s" % str(chars))

	api.token = "bad-token"
	chars = await api.fetch_characters()
	check(str(chars.get("status", "")) == "error" and str(chars.get("error", "")).contains("Войдите"), "fetch 401 localized: %s" % str(chars))
	api.token = "valid-token"

	var probe: Dictionary = await api.probe_websocket("busy")
	check(str(probe.get("status", "")) == "error" and str(probe.get("kind", "")) == "conflict", "probe 409: %s" % str(probe))
	api.token = "bad-token"
	probe = await api.probe_websocket("1")
	check(str(probe.get("status", "")) == "error" and str(probe.get("kind", "")) == "unauthorized", "probe 401: %s" % str(probe))
	api.token = "valid-token"
	probe = await api.probe_websocket("")
	check(str(probe.get("status", "")) == "error" and str(probe.get("kind", "")) == "character", "probe character: %s" % str(probe))
	probe = await api.probe_websocket("slow_ws")
	check(str(probe.get("status", "")) == "error" and str(probe.get("kind", "")) == "timeout", "probe timeout: %s" % str(probe))
	probe = await api.probe_websocket("1")
	check(str(probe.get("status", "")) == "ok", "probe upgrade ready: %s" % str(probe))

	var chunk: Dictionary = await api.fetch_chunk(0, 0)
	check(str(chunk.get("status", "")) == "ok", "chunk ok: %s" % str(chunk))
	chunk = await api.fetch_chunk(99, 0)
	check(str(chunk.get("status", "")) == "error" and int(chunk.get("code", 0)) == 500, "chunk 500: %s" % str(chunk))

	settings.server_url = "http://127.0.0.1:%d" % off_port
	r = await api.login("ok", "pass")
	check(str(r.get("status", "")) == "error" and str(r.get("kind", "")) == "network" and str(r.get("error", "")).contains("Не удалось подключиться"), "server off login: %s" % str(r))
	settings.server_url = "http://127.0.0.1:%d" % port

func _test_network_client() -> void:
	net.disconnected.connect(_on_disconnected)
	net.connected.connect(_on_connected)
	net.message.connect(_on_message)
	net.receive_timeout = 5.0
	net.heartbeat_interval = 5.0

	api.token = "bad-token"
	flow.character_id = "1"
	events.clear()
	await net.connect_to_server()
	check(await _wait_disconnect(0, 2.0), "net 401 disconnect")
	var ev := _last_event("disconnected")
	check(str(ev.get("kind", "")) == "unauthorized" and str(ev.get("reason", "")).contains("Сессия"), "net 401: %s" % str(ev))

	api.token = "valid-token"
	flow.character_id = "busy"
	events.clear()
	await net.connect_to_server()
	check(await _wait_disconnect(0, 2.0), "net 409 disconnect")
	ev = _last_event("disconnected")
	check(str(ev.get("kind", "")) == "conflict" and str(ev.get("reason", "")).contains("уже в игре"), "net 409: %s" % str(ev))

	flow.character_id = ""
	events.clear()
	await net.connect_to_server()
	check(await _wait_disconnect(0, 2.0), "net character disconnect")
	ev = _last_event("disconnected")
	check(str(ev.get("kind", "")) == "character" and str(ev.get("reason", "")).contains("Персонаж"), "net character: %s" % str(ev))

	flow.character_id = "1"
	events.clear()
	await net.connect_to_server()
	check(await _wait_until(func(): return net.is_online() and _has_message("welcome"), 2.0), "net connect + welcome: %s" % str(events))
	net.close()
	await process_frame
	await process_frame
	check(_last_event("disconnected").is_empty(), "net close silent: %s" % str(events))

	net.receive_timeout = 5.0
	net.heartbeat_interval = 0.2
	flow.character_id = "1"
	events.clear()
	await net.connect_to_server()
	check(await _wait_until(func(): return net.is_online(), 2.0), "heartbeat online")
	await create_timer(0.8).timeout
	check(net.is_online(), "heartbeat stays online with responsive server: %s" % str(events))
	net.close()
	await process_frame

	flow.character_id = "silent"
	events.clear()
	var t0 := Time.get_ticks_msec()
	await net.connect_to_server()
	check(await _wait_disconnect(0, 2.0), "heartbeat silent disconnect")
	ev = _last_event("disconnected")
	check(str(ev.get("kind", "")) in ["network", "timeout"], "heartbeat silent kind: %s" % str(ev))
	check(int(ev.get("at", 0)) - t0 < 1500, "heartbeat detection too slow: %s" % str(ev))

	net.receive_timeout = 0.5
	net.heartbeat_interval = 0.0
	events.clear()
	t0 = Time.get_ticks_msec()
	await net.connect_to_server()
	check(await _wait_disconnect(0, 2.0), "watchdog disconnect")
	ev = _last_event("disconnected")
	check(str(ev.get("kind", "")) == "timeout" and str(ev.get("reason", "")).contains("не отвечает"), "watchdog: %s" % str(ev))
	check(int(ev.get("at", 0)) - t0 < 1500, "watchdog too slow: %s" % str(ev))

	net.receive_timeout = 5.0
	net.heartbeat_interval = 5.0
	flow.character_id = "drop"
	events.clear()
	t0 = Time.get_ticks_msec()
	await net.connect_to_server()
	check(await _wait_disconnect(0, 2.0), "drop disconnect")
	ev = _last_event("disconnected")
	check(str(ev.get("kind", "")) == "network" and str(ev.get("reason", "")).contains("потеряно"), "drop reason: %s" % str(ev))

	settings.server_url = "http://127.0.0.1:%d" % off_port
	api.probe_timeout = 0.3
	flow.character_id = "1"
	events.clear()
	await net.connect_to_server()
	check(await _wait_disconnect(0, 2.0), "server off disconnect")
	ev = _last_event("disconnected")
	check(str(ev.get("kind", "")) == "network" and str(ev.get("reason", "")).contains("Не удалось"), "server off: %s" % str(ev))

	settings.server_url = "http://127.0.0.1:%d" % port
	api.probe_timeout = 0.3
	flow.character_id = "slow_ws"
	events.clear()
	await net.connect_to_server()
	check(await _wait_disconnect(0, 2.0), "slow ws disconnect")
	ev = _last_event("disconnected")
	check(str(ev.get("kind", "")) == "timeout" and str(ev.get("reason", "")).contains("не отвечает"), "slow ws: %s" % str(ev))

	api.probe_timeout = 0.4
	net.disconnected.disconnect(_on_disconnected)
	net.connected.disconnect(_on_connected)
	net.message.disconnect(_on_message)
	net.close()
	flow.character_id = ""

func _test_game_flow() -> void:
	api.token = "valid-token"
	api.request_timeout = 1.0
	api.probe_timeout = 0.4

	flow.start_session("busy", "Hero")
	check(await _wait_until(func(): return flow.last_error != "" and str(flow.last_error).contains("уже в игре"), 2.0), "flow busy error: %s" % flow.last_error)
	check(await _wait_scene("res://loading/loading_screen.tscn", 2.0), "flow busy loading scene")
	var scene = current_scene
	var retry: Button = scene.get_node("CenterContainer/VBox/Buttons/RetryButton")
	var cancel: Button = scene.get_node("CenterContainer/VBox/Buttons/CancelButton")
	var status: Label = scene.get_node("CenterContainer/VBox/StatusLabel")
	check(retry.visible and not retry.disabled, "flow busy retry visible")
	check(cancel.visible and cancel.text == "К персонажам", "flow busy cancel: %s" % cancel.text)
	check(str(flow.last_error) in status.text, "flow busy status: %s" % status.text)
	cancel.pressed.emit()
	check(await _wait_scene("res://character_select/character_select.tscn", 2.0), "flow busy cancel scene")

	flow.welcome_timeout = 0.4
	flow.start_session("no_welcome", "Hero")
	check(await _wait_until(func(): return flow.last_error != "" and str(flow.last_error).contains("приветствие"), 2.5), "flow welcome timeout: %s" % flow.last_error)
	check(flow.state == flow.State.CONNECTING, "flow welcome keeps connecting")
	check(await _wait_scene("res://loading/loading_screen.tscn", 1.0), "flow welcome loading scene")
	if current_scene and current_scene.scene_file_path == "res://loading/loading_screen.tscn":
		check(current_scene.get_node("CenterContainer/VBox/Buttons/RetryButton").visible, "flow welcome retry visible")
		check(not net.is_online(), "flow welcome network closed")
		current_scene.get_node("CenterContainer/VBox/Buttons/CancelButton").pressed.emit()
	check(await _wait_scene("res://character_select/character_select.tscn", 2.0), "flow welcome cancel scene")
	flow.welcome_timeout = 10.0

	flow.start_session("drop", "Hero")
	check(await _wait_until(func(): return flow.state == flow.State.IN_GAME, 3.0), "flow drop enter game")
	check(await _wait_until(func(): return flow.state == flow.State.CONNECTION_LOST, 3.0), "flow drop lost state")
	check(await _wait_scene("res://net/connection_lost.tscn", 2.0), "flow drop lost scene")
	check(flow.character_id == "drop", "flow drop keeps character id")
	if current_scene and current_scene.scene_file_path == "res://net/connection_lost.tscn":
		var reason: Label = current_scene.get_node("CenterContainer/Panel/Margin/VBox/Reason")
		check(str(reason.text).contains("потеряно") or str(reason.text).contains("Server down"), "flow drop reason: %s" % reason.text)
		current_scene.get_node("CenterContainer/Panel/Margin/VBox/Buttons/RetryButton").pressed.emit()
	check(await _wait_until(func(): return flow.state == flow.State.IN_GAME, 3.0), "flow drop retry game")
	check(await _wait_until(func(): return flow.state == flow.State.CONNECTION_LOST, 3.0), "flow drop retry lost")
	check(await _wait_scene("res://net/connection_lost.tscn", 2.0), "flow drop retry lost scene")
	if current_scene and current_scene.scene_file_path == "res://net/connection_lost.tscn":
		current_scene.get_node("CenterContainer/Panel/Margin/VBox/Buttons/CharactersButton").pressed.emit()
	check(await _wait_scene("res://character_select/character_select.tscn", 2.0), "flow drop to characters scene")
	check(flow.character_id == "", "flow drop clears character")

	settings.server_url = "http://127.0.0.1:%d" % off_port
	api.probe_timeout = 0.3
	flow.start_session("1", "Hero")
	check(await _wait_until(func(): return flow.last_error != "" and str(flow.last_error).contains("Не удалось подключиться"), 2.0), "flow server off: %s" % flow.last_error)
	check(await _wait_scene("res://loading/loading_screen.tscn", 2.0), "flow server off loading")
	if current_scene and current_scene.scene_file_path == "res://loading/loading_screen.tscn":
		check(current_scene.get_node("CenterContainer/VBox/Buttons/RetryButton").visible, "flow server off retry visible")
		check(current_scene.get_node("CenterContainer/VBox/StatusLabel").text.contains("Не удалось подключиться"), "flow server off status")
		await process_frame
		current_scene.get_node("CenterContainer/VBox/Buttons/CancelButton").pressed.emit()
	check(await _wait_scene("res://character_select/character_select.tscn", 2.0), "flow server off cancel scene")

	settings.server_url = "http://127.0.0.1:%d" % port
	api.probe_timeout = 0.3
	flow.start_session("slow_ws", "Hero")
	check(await _wait_until(func(): return flow.last_error != "" and str(flow.last_error).contains("не отвечает"), 2.0), "flow slow ws: %s" % flow.last_error)
	check(await _wait_scene("res://loading/loading_screen.tscn", 1.0), "flow slow ws loading")
	await process_frame
	if current_scene and current_scene.scene_file_path == "res://loading/loading_screen.tscn":
		current_scene.get_node("CenterContainer/VBox/Buttons/CancelButton").pressed.emit()
	check(await _wait_scene("res://character_select/character_select.tscn", 2.0), "flow slow ws cancel scene")

	api.probe_timeout = 0.4
	api.token = "bad-token"
	flow.start_session("1", "Hero")
	check(await _wait_until(func(): return flow.state == flow.State.MENU, 2.0), "flow unauthorized menu state")
	check(await _wait_scene("res://menu/menu.tscn", 2.0), "flow unauthorized menu scene")
	check(api.token == "", "flow unauthorized clears session")
	if current_scene and current_scene.scene_file_path == "res://menu/menu.tscn":
		var menu_status: Label = current_scene.get_node("Status")
		check(str(menu_status.text).contains("Сессия"), "flow unauthorized menu reason: %s" % menu_status.text)

func _test_menu_and_characters() -> void:
	api.request_timeout = 0.5
	api.token = ""
	flow.last_error = ""
	if current_scene == null or current_scene.scene_file_path != "res://menu/menu.tscn":
		change_scene_to_file("res://menu/menu.tscn")
		check(await _wait_scene("res://menu/menu.tscn", 2.0), "menu scene")
	await process_frame
	var scene = current_scene
	var user: LineEdit = scene.get_node("Username")
	var passw: LineEdit = scene.get_node("Password")
	var button: Button = scene.get_node("Button")
	var status: Label = scene.get_node("Status")

	user.text = "bad"
	passw.text = "pass"
	button.pressed.emit()
	check(await _wait_until(func(): return status.text == "Неверный логин или пароль" and not button.disabled, 2.0), "menu bad login: %s" % status.text)

	settings.server_url = "http://127.0.0.1:%d" % off_port
	user.text = "ok"
	passw.text = "pass"
	button.pressed.emit()
	check(await _wait_until(func(): return status.text.contains("Не удалось подключиться") and not button.disabled, 2.0), "menu server off: %s" % status.text)
	check(status.text != "Неверный логин или пароль", "menu server off not masked")

	settings.server_url = "http://127.0.0.1:%d" % port
	api.request_timeout = 0.4
	user.text = "slow"
	passw.text = "pass"
	var t0 := Time.get_ticks_msec()
	button.pressed.emit()
	check(await _wait_until(func(): return status.text.contains("не отвечает") and not button.disabled, 2.0), "menu timeout: %s" % status.text)
	check(Time.get_ticks_msec() - t0 < 1500, "menu timeout too slow")

	api.request_timeout = 2.0
	user.text = "ok"
	passw.text = "pass"
	button.pressed.emit()
	check(await _wait_scene("res://character_select/character_select.tscn", 3.0), "menu login to character select")
	check(api.token == "valid-token", "menu stores token")
	await process_frame
	scene = current_scene
	var list_box: VBoxContainer = scene.get_node("CenterContainer/Panel/Margin/VBox/CharactersScroll/Characters")
	check(await _wait_until(func(): return list_box.get_child_count() > 0, 2.0), "character list loaded")
	var name_input: LineEdit = scene.get_node("CenterContainer/Panel/Margin/VBox/CreateRow/NameInput")
	var create_button: Button = scene.get_node("CenterContainer/Panel/Margin/VBox/CreateRow/CreateButton")
	var cs_status: Label = scene.get_node("CenterContainer/Panel/Margin/VBox/Status")
	name_input.text = "taken"
	create_button.pressed.emit()
	check(await _wait_until(func(): return cs_status.text.contains("занято") and not create_button.disabled, 2.0), "character create 409: %s" % cs_status.text)
	api.token = "bad-token"
	scene._refresh()
	check(await _wait_scene("res://menu/menu.tscn", 2.0), "character fetch 401 returns to menu")
	await process_frame
	check(api.token == "", "character fetch 401 clears session")
	var menu_status: Label = current_scene.get_node("Status")
	check(menu_status.text.contains("Войдите"), "character fetch 401 reason: %s" % menu_status.text)
	api.token = ""

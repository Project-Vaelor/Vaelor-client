extends SceneTree

var _failures: Array[String] = []

func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		push_error(message)

func _init() -> void:
	await process_frame
	await _test_object_state_sync()
	await _test_character_avatar()
	if _failures.is_empty():
		print("world_visual_probe: OK")
		quit(0)
	else:
		print("world_visual_probe: FAILED (%d) %s" % [_failures.size(), str(_failures)])
		quit(1)

func _find_mesh(node: Node) -> MeshInstance3D:
	for child in node.find_children("*", "MeshInstance3D", true, false):
		return child as MeshInstance3D
	return null

func _test_object_state_sync() -> void:
	var gs = get_root().get_node("GameState")
	gs.reset()
	var cm = load("res://world/ChunkManager.gd").new()
	get_root().add_child(cm)
	await process_frame

	gs.objects["shrine_01"] = {"x": 0.0, "y": 1.0, "z": 0.0, "active": true}
	var chunk := {
		"terrain": {"type": "flat", "ground_y": 0.0},
		"props": [],
		"objects": [
			{
				"id": "shrine_01",
				"scene": "res://assets/crate.tscn",
				"pos": [0.0, 1.0, 0.0],
				"rot": [0.0, 0.0, 0.0],
				"active": true,
			}
		],
	}
	cm._build_cell(Vector2i(0, 0), chunk)
	await process_frame

	var node: Node3D = cm.object_node("shrine_01")
	_check(node != null, "объект с object_id зарегистрирован в ChunkManager")
	if node == null:
		cm.queue_free()
		await process_frame
		return
	_check(str(node.get_meta("object_id", "")) == "shrine_01", "проп связан с object_id")
	var body := node as CollisionObject3D
	_check(body != null, "корень пропа-объекта — CollisionObject3D")
	var mesh := _find_mesh(node)
	_check(mesh != null, "у пропа-объекта есть MeshInstance3D")
	if body != null:
		_check((body.collision_layer & 2) != 0, "активный объект имеет слой взаимодействия 2")
	if mesh != null:
		_check(is_zero_approx(mesh.transparency), "активный объект полностью видим")

	gs.objects["shrine_01"]["active"] = false
	gs.entities_changed.emit()
	_check(node.get_meta("object_active", true) == false, "active=false применяется к узлу")
	if body != null:
		_check(body.collision_layer == 0 and body.collision_mask == 0, "неактивный объект теряет коллизию")
	if mesh != null:
		_check(
			is_equal_approx(mesh.transparency, cm.INACTIVE_OBJECT_TRANSPARENCY),
			"неактивный объект визуально меняется (transparency)"
		)
	var error_hits: Array = []
	var event_bus = get_root().get_node("EventBus")
	event_bus.interact_error.connect(func(_p): error_hits.append(1))
	event_bus.interact_success.emit({
		"type": "interact_success",
		"object_id": "shrine_01",
		"player_id": gs.player_id,
		"message": "Древний алтарь активируется.",
	})
	await process_frame
	_check(error_hits.is_empty(), "interact_success обрабатывается без ошибок")

	gs.objects["shrine_01"]["active"] = true
	gs.entities_changed.emit()
	if body != null:
		_check((body.collision_layer & 2) != 0, "повторная активация возвращает коллизию")
	if mesh != null:
		_check(is_zero_approx(mesh.transparency), "повторная активация возвращает видимость")

	cm.unload_cell(Vector2i(0, 0))
	_check(cm.object_node("shrine_01") == null, "выгрузка клетки очищает реестр объектов")
	cm.queue_free()
	await process_frame

func _test_character_avatar() -> void:
	var Avatar = load("res://player/character_avatar.gd")
	var avatar: Node3D = Avatar.new()
	avatar.setup_model("")
	get_root().add_child(avatar)
	await process_frame

	_check(not avatar.is_placeholder, "локальный/удалённый игрок использует модель персонажа, а не капсулу")
	var anim_players := avatar.find_children("*", "AnimationPlayer", true, false)
	_check(anim_players.size() == 1, "у модели персонажа есть AnimationPlayer")
	_check(avatar._current_anim == "idle", "в покое проигрывается idle: %s" % avatar._current_anim)
	_check(
		avatar._visual.position.y < -0.8 and avatar._visual.position.y > -1.0,
		"модель выровнена по капсуле (ноги на уровне -0.9): %f" % avatar._visual.position.y
	)

	avatar.set_motion(0.5, 5.0)
	await process_frame
	_check(avatar._current_anim == "walk", "при движении проигрывается walk: %s" % avatar._current_anim)
	avatar.set_motion(0.5, 0.0)
	_check(avatar._current_anim == "idle", "при остановке возвращается idle")

	avatar.global_position = Vector3.ZERO
	avatar.set_interpolated(Vector3(1.0, 0.0, 0.0), 0.25, 0.1)
	_check(avatar.global_position.is_equal_approx(Vector3(1.0, 0.0, 0.0)), "set_interpolated двигает узел")
	_check(is_equal_approx(avatar.rotation.y, 0.25), "set_interpolated поворачивает узел")
	_check(avatar._current_anim == "walk", "удалённая сущность анимируется по скорости")
	avatar.set_interpolated(Vector3(1.0, 0.0, 0.0), 0.25, 0.1)
	_check(avatar._current_anim == "idle", "остановка удалённой сущности возвращает idle")

	var player_plate: Label3D = avatar.add_nameplate("[Игрок] Hero", Color.WHITE)
	_check(player_plate.text.contains("[Игрок]"), "nameplate игрока содержит роль")

	var npc_avatar: Node3D = Avatar.new()
	npc_avatar.setup_model("res://assets/missing_npc_scene.tscn")
	get_root().add_child(npc_avatar)
	await process_frame
	_check(not npc_avatar.is_placeholder, "NPC без валидной сцены получает fallback-модель")
	_check(
		npc_avatar.find_children("*", "AnimationPlayer", true, false).size() == 1,
		"fallback-модель NPC анимируется"
	)
	var npc_plate: Label3D = npc_avatar.add_nameplate("[NPC] npc_2", Color.GREEN)
	_check(npc_plate.text.begins_with("[NPC]"), "nameplate NPC явно отличается от игрока")
	_check(
		npc_plate.billboard == BaseMaterial3D.BILLBOARD_ENABLED,
		"nameplate NPC всегда развёрнут к камере"
	)

	npc_avatar.queue_free()
	avatar.queue_free()
	await process_frame

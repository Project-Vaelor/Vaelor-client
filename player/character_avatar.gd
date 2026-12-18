extends Node3D

## Визуальная модель игрока или NPC: гуманоид из Vaelor-assets с анимациями
## idle/walk и nameplate. Если сцена модели недоступна, используется
## капсула-заглушка, чтобы игра оставалась работоспособной.

const DEFAULT_MODEL_PATH := "res://assets/aux_scene.tscn"
const FALLBACK_SCENE := preload("res://assets/remote_player.tscn")
const CAPSULE_HALF_HEIGHT := 0.9
const ANIM_IDLE := "idle"
const ANIM_WALK := "walk"
const WALK_THRESHOLD := 0.3
const TELEPORT_DISTANCE := 2.0
const ROLE_COLORS := {
	1: Color(1.0, 1.0, 1.0),
	2: Color(0.45, 0.72, 1.0),
	3: Color(1.0, 0.82, 0.25),
}

var is_placeholder: bool = false

var _visual: Node3D
var _anim_player: AnimationPlayer
var _current_anim := ""

static func color_for_access_level(level: int) -> Color:
	return ROLE_COLORS.get(level, ROLE_COLORS[1])

func setup_model(scene_path: String = "") -> void:
	if _visual != null:
		_visual.queue_free()
		_visual = null
	is_placeholder = false
	_anim_player = null
	_current_anim = ""
	_visual = _instantiate_model(scene_path)
	add_child(_visual)
	_disable_collisions(_visual)
	if not is_placeholder:
		_align_model_feet(_visual)
	_anim_player = _find_anim_player(_visual)
	if is_inside_tree():
		_play_anim(ANIM_IDLE)

func _ready() -> void:
	if _anim_player == null:
		_anim_player = _find_anim_player(self)
	_play_anim(ANIM_IDLE)

func add_nameplate(text: String, color: Color, height: float = 1.25) -> Label3D:
	var label := Label3D.new()
	label.name = "Nameplate"
	label.text = text
	label.modulate = color
	label.outline_modulate = Color(0.0, 0.0, 0.0, 1.0)
	label.outline_size = 12
	label.font_size = 48
	label.pixel_size = 0.005
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position = Vector3(0.0, height, 0.0)
	add_child(label)
	return label

## Обновление удалённой сущности/NPC по интерполированной позиции сервера.
func set_interpolated(pos: Vector3, yaw: float, delta: float) -> void:
	var moved := pos.distance_to(global_position)
	global_position = pos
	rotation.y = yaw

	var speed := 0.0
	if delta > 0.0 and moved > 0.0 and moved <= TELEPORT_DISTANCE:
		speed = moved / delta
	_update_animation(speed)

## Обновление локального игрока: позицией управляет CharacterBody3D.
func set_motion(yaw: float, speed: float) -> void:
	rotation.y = yaw
	_update_animation(speed)

func _instantiate_model(scene_path: String) -> Node3D:
	var candidates: Array[String] = []
	if scene_path != "":
		candidates.append(scene_path)
	if scene_path != DEFAULT_MODEL_PATH:
		candidates.append(DEFAULT_MODEL_PATH)
	for path in candidates:
		var inst := _instantiate_scene(path)
		if inst != null:
			return inst
	is_placeholder = true
	var fallback := FALLBACK_SCENE.instantiate() as Node3D
	if fallback != null:
		return fallback
	# Крайний случай: процедурная капсула, если сцена-заглушка тоже недоступна.
	var stub := Node3D.new()
	var mesh_inst := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	mesh_inst.mesh = capsule
	stub.add_child(mesh_inst)
	return stub

func _instantiate_scene(path: String) -> Node3D:
	if path == "" or not ResourceLoader.exists(path):
		return null
	var packed := load(path) as PackedScene
	if packed == null:
		return null
	var inst = packed.instantiate()
	if inst is Node3D:
		return inst as Node3D
	if inst != null:
		inst.queue_free()
	return null

func _find_anim_player(node: Node) -> AnimationPlayer:
	for child in node.find_children("*", "AnimationPlayer", true, false):
		return child as AnimationPlayer
	return null

func _update_animation(speed: float) -> void:
	_play_anim(ANIM_WALK if speed > WALK_THRESHOLD else ANIM_IDLE)

func _play_anim(anim_name: String) -> void:
	if _anim_player == null:
		return
	if anim_name == _current_anim:
		return
	_current_anim = anim_name
	var found := _find_animation(anim_name)
	if found != "":
		var anim := _anim_player.get_animation(found)
		if anim != null:
			anim.loop_mode = Animation.LOOP_LINEAR
		_anim_player.play(found)

func _find_animation(anim_name: String) -> String:
	if _anim_player.has_animation(anim_name):
		return anim_name
	var names := _anim_player.get_animation_list()
	for existing in names:
		if str(existing).to_lower() == anim_name:
			return str(existing)
	for existing in names:
		var lower := str(existing).to_lower()
		if lower.ends_with("_" + anim_name) or lower.contains(anim_name):
			return str(existing)
	return ""

func _align_model_feet(model: Node3D) -> void:
	var bounds := []
	_collect_model_bounds(model, model.transform, bounds)
	if bounds.is_empty():
		return
	var box: AABB = bounds[0]
	model.position.y -= box.position.y + CAPSULE_HALF_HEIGHT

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

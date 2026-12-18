extends CharacterBody3D

@export var speed: float = 5.0
@export var jump_velocity: float = 4.5
@export var ground_acceleration: float = 14.0
@export var air_acceleration: float = 3.0
@export var turn_speed: float = 12.0

const MovementModel = preload("res://world/movement_model.gd")
const AVATAR_SCRIPT := preload("res://player/character_avatar.gd")
const MAX_PENDING := 4
const RECONCILE_THRESHOLD := 0.15
const TELEPORT_DISTANCE := 2.0

@onready var _pivot: Node3D = $CameraPivot

var _avatar: Node3D
var _world = null
var _state := {"pos": Vector3.ZERO, "vel": Vector3.ZERO, "yaw": 0.0, "on_ground": false}
var _prev_pos := Vector3.ZERO
var _prev_yaw: float = 0.0
var _pending: Array = []
var _seq: int = 0
var _accum: float = 0.0
var _jump_latch: bool = false
var _enabled: bool = false
var _controls_enabled: bool = true
var _visual_offset := Vector3.ZERO

func _ready() -> void:
	_avatar = AVATAR_SCRIPT.new()
	_avatar.setup_model("")
	add_child(_avatar)
	var own = GameState.players.get(GameState.player_id)
	var level := 1
	if own != null:
		level = int(own.get("access_level", 1))
	var label := GameFlow.character_name
	if label == "":
		label = GameState.username
	if label != "":
		_avatar.add_nameplate(label, AVATAR_SCRIPT.color_for_access_level(level), 1.25)

func set_controls_enabled(value: bool) -> void:
	_controls_enabled = value
	if not value:
		_jump_latch = false

func setup(world) -> void:
	_world = world
	var own = GameState.players.get(GameState.player_id)
	if own != null:
		_state = _state_from_server(own)
	else:
		_state.pos = global_position
	_prev_pos = _state.pos
	_prev_yaw = float(_state.yaw)
	_visual_offset = Vector3.ZERO
	global_position = _state.pos
	_enabled = true

func _step_dt() -> float:
	return 1.0 / float(maxi(GameState.tick_rate, 1))

func _params() -> Dictionary:
	if not GameState.movement.is_empty():
		return GameState.movement
	return {
		"speed": speed,
		"jump_velocity": jump_velocity,
		"ground_acceleration": ground_acceleration,
		"air_acceleration": air_acceleration,
		"turn_speed": turn_speed,
		"gravity": float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)),
	}

func _is_text_input_focused() -> bool:
	var focus_owner := get_viewport().gui_get_focus_owner()
	return focus_owner is LineEdit or focus_owner is TextEdit

func _physics_process(delta: float) -> void:
	if not _enabled or not _controls_enabled:
		return

	if not _is_text_input_focused() and Input.is_action_just_pressed("jump"):
		_jump_latch = true

	var step := _step_dt()
	_accum += delta
	if _accum > step * 5.0:
		_accum = step * 5.0
	while _accum >= step:
		_accum -= step
		_sim_step()

func _sim_step() -> void:
	var dir := _input_dir()
	var intent := {"seq": _seq + 1, "mx": dir.x, "mz": dir.y, "jump": _jump_latch}
	_seq = int(intent.seq)
	_jump_latch = false

	Network.send({"type": "intent", "seq": _seq, "mx": dir.x, "mz": dir.y, "jump": bool(intent.jump)})

	_pending.append(intent)
	if _pending.size() > MAX_PENDING:
		_pending.pop_front()

	_prev_pos = _state.pos
	_prev_yaw = float(_state.yaw)
	_state = MovementModel.step(_state, intent, _world, _params(), _step_dt())

func _input_dir() -> Vector2:
	if _is_text_input_focused():
		return Vector2.ZERO
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if input.length() < 0.01:
		return Vector2.ZERO

	var cam_basis := _pivot.global_basis
	var forward := Vector3(-cam_basis.z.x, 0.0, -cam_basis.z.z).normalized()
	var right := Vector3(cam_basis.x.x, 0.0, cam_basis.x.z).normalized()
	var direction: Vector3 = right * input.x + forward * -input.y
	if direction.length() > 1.0:
		direction = direction.normalized()
	return Vector2(direction.x, direction.z)

func _process(delta: float) -> void:
	if not _enabled:
		return
	var alpha := clampf(_accum / _step_dt(), 0.0, 1.0)
	var rendered: Vector3 = (_prev_pos as Vector3).lerp(_state.pos, alpha) + _visual_offset
	_visual_offset = _visual_offset.lerp(Vector3.ZERO, clampf(14.0 * delta, 0.0, 1.0))
	global_position = rendered
	if _avatar:
		var vel: Vector3 = _state.vel
		var speed := Vector2(vel.x, vel.z).length()
		_avatar.set_motion(lerp_angle(_prev_yaw, float(_state.yaw), alpha), speed)

func apply_server_state(ent: Dictionary) -> void:
	if not _enabled:
		return

	var ack := int(ent.get("ack", 0))
	while _pending.size() > 0 and int(_pending[0].seq) <= ack:
		_pending.pop_front()

	var predicted := _state_from_server(ent)
	for intent in _pending:
		predicted = MovementModel.step(predicted, intent, _world, _params(), _step_dt())

	var old_pos: Vector3 = _state.pos
	var new_pos: Vector3 = predicted.pos
	var correction := new_pos - old_pos
	if correction.length() > TELEPORT_DISTANCE:
		_state = predicted
		_prev_pos = new_pos
		_prev_yaw = float(_state.yaw)
		_visual_offset = Vector3.ZERO
		global_position = new_pos
	elif correction.length() > RECONCILE_THRESHOLD:
		# Keep the rendered position continuous, then smoothly absorb
		# the correction over the next few frames instead of snapping.
		var alpha := clampf(_accum / _step_dt(), 0.0, 1.0)
		_visual_offset -= correction * alpha
		_state = predicted
	elif correction.length() > 0.0001:
		_state = predicted

func _state_from_server(ent: Dictionary) -> Dictionary:
	return {
		"pos": Vector3(float(ent.get("x", 0.0)), float(ent.get("y", 0.0)), float(ent.get("z", 0.0))),
		"vel": Vector3(float(ent.get("vx", 0.0)), float(ent.get("vy", 0.0)), float(ent.get("vz", 0.0))),
		"yaw": float(ent.get("yaw", 0.0)),
		"on_ground": bool(ent.get("on_ground", false)),
	}

func _unhandled_input(event: InputEvent) -> void:
	if not _enabled or not _controls_enabled:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_try_interact(event.position)

func _try_interact(mouse_pos: Vector2) -> void:
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return

	var ray_origin := camera.project_ray_origin(mouse_pos)
	var ray_end := ray_origin + camera.project_ray_normal(mouse_pos) * 10.0

	var space_state := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(ray_origin, ray_end)
	query.collision_mask = 2
	var result := space_state.intersect_ray(query)
	if not result:
		return

	var target = result.collider
	var obj_id := ""
	while target:
		if target.has_meta("object_id"):
			obj_id = str(target.get_meta("object_id"))
			break
		target = target.get_parent()

	if obj_id == "":
		return

	var obj_center: Vector3 = target.global_position
	if _state.pos.distance_to(obj_center) <= 5.0:
		Network.send({"type": "interact_request", "object_id": obj_id})

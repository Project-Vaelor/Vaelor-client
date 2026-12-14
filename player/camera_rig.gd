extends Node3D
## Камера от третьего лица.
## Мышь крутит пивот по горизонтали (рыскание) и SpringArm3D по вертикали (тангаж).
## SpringArm3D не даёт камере проходить сквозь стены и пол.

@export var mouse_sensitivity: float = 0.0025
@export_range(-89.0, 0.0) var min_pitch_degrees: float = -70.0
@export_range(0.0, 89.0) var max_pitch_degrees: float = 20.0
@export var zoom_step: float = 0.75
@export var min_distance: float = 1.5
@export var max_distance: float = 6.5
@export var zoom_smooth: float = 10.0

@onready var _spring_arm: SpringArm3D = $SpringArm3D

var _pitch: float = 0.0
var _save_mouse_pos := Vector2.ZERO
var _target_distance: float = 4.0

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_target_distance = _spring_arm.spring_length

	var body := get_parent() as CollisionObject3D
	if body:
		_spring_arm.add_excluded_object(body.get_rid())

func _process(delta: float) -> void:
	var weight := clampf(zoom_smooth * delta, 0.0, 1.0)
	_spring_arm.spring_length = lerpf(_spring_arm.spring_length, _target_distance, weight)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return

	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(-zoom_step * event.factor)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(zoom_step * event.factor)

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			_save_mouse_pos = event.position
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		else:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			Input.warp_mouse(_save_mouse_pos)

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		_pitch = clampf(
			_pitch - event.relative.y * mouse_sensitivity,
			deg_to_rad(min_pitch_degrees),
			deg_to_rad(max_pitch_degrees)
		)
		_spring_arm.rotation.x = _pitch

func _zoom(amount: float) -> void:
	var focus_owner := get_viewport().gui_get_focus_owner()
	if focus_owner is LineEdit or focus_owner is TextEdit:
		return
	_target_distance = clampf(_target_distance + amount, min_distance, max_distance)

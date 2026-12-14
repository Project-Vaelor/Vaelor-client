extends Node3D

const ANIM_IDLE := "idle"
const ANIM_WALK := "walk"
const WALK_THRESHOLD := 0.3
const TELEPORT_DISTANCE := 2.0
const CAPSULE_HALF_HEIGHT := 0.9

var _anim_player: AnimationPlayer
var _current_anim := ""

func _ready() -> void:
	_anim_player = _find_anim_player(self)
	_play_anim(ANIM_IDLE)

func set_interpolated(pos: Vector3, yaw: float, delta: float) -> void:
	var moved := pos.distance_to(global_position)
	global_position = pos
	rotation.y = yaw

	var speed := 0.0
	if delta > 0.0 and moved > 0.0 and moved <= TELEPORT_DISTANCE:
		speed = moved / delta
	_update_animation(speed)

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

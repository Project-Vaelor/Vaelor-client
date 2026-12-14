@tool
extends Node3D

const TerrainMesh = preload("res://world/terrain_mesh.gd")
const GROUND_COLOR := Color(0.309804, 0.427451, 0.309804)

var _preview: MeshInstance3D
var _signature := ""
var _timer := 0.0

func _ready() -> void:
	if not Engine.is_editor_hint():
		set_process(false)
		return
	_rebuild()

func _process(delta: float) -> void:
	_timer += delta
	if _timer < 0.5:
		return
	_timer = 0.0
	_rebuild()

func _rebuild() -> void:
	if not has_meta("heightmap"):
		return
	var png_path := str(get_meta("heightmap"))
	var abs_path := ProjectSettings.globalize_path(png_path)
	if not FileAccess.file_exists(abs_path):
		return

	var height_scale := float(get_meta("height_scale", 4.0))
	var base_y := float(get_meta("base_y", 0.0))
	var step := float(get_meta("step", 1.0))
	var signature := "%s|%s|%s|%s|%s" % [abs_path, FileAccess.get_modified_time(abs_path), height_scale, base_y, step]
	if signature == _signature:
		return
	_signature = signature

	var img := Image.load_from_file(abs_path)
	if img == null:
		return

	var w := img.get_width()
	var hgt := img.get_height()
	var heights := PackedFloat32Array()
	heights.resize(w * hgt)
	for j in hgt:
		for i in w:
			heights[j * w + i] = base_y + img.get_pixel(i, j).r * height_scale

	if _preview == null:
		_preview = MeshInstance3D.new()
		_preview.name = "TerrainPreview"
		add_child(_preview)

	var mat := StandardMaterial3D.new()
	mat.albedo_color = GROUND_COLOR
	mat.roughness = 0.9
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_preview.material_override = mat
	_preview.mesh = TerrainMesh.build(heights, w, hgt, step)

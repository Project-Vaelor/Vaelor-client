const PLAYER_RADIUS := 0.4
const PLAYER_HALF_HEIGHT := 0.9
const STEP_EPS := 0.05
const SUPPORT_MARGIN := 0.3
const SNAP_TOL := 0.02

static func step(state: Dictionary, intent: Dictionary, geo, params: Dictionary, dt: float) -> Dictionary:
	var pos: Vector3 = state.pos
	var vel: Vector3 = state.vel
	var yaw: float = state.yaw
	var on_ground: bool = state.on_ground

	var speed := float(params.get("speed", 5.0))
	var jump_velocity := float(params.get("jump_velocity", 4.5))
	var ground_accel := float(params.get("ground_acceleration", 14.0))
	var air_accel := float(params.get("air_acceleration", 3.0))
	var turn_speed := float(params.get("turn_speed", 12.0))
	var gravity := float(params.get("gravity", 9.8))

	if not on_ground:
		vel.y -= gravity * dt

	var mx := float(intent.get("mx", 0.0))
	var mz := float(intent.get("mz", 0.0))
	var length := sqrt(mx * mx + mz * mz)
	if length > 1.0:
		mx /= length
		mz /= length
		length = 1.0

	var accel := ground_accel if on_ground else air_accel
	var weight := clampf(accel * dt, 0.0, 1.0)
	vel.x = lerpf(vel.x, mx * speed, weight)
	vel.z = lerpf(vel.z, mz * speed, weight)

	if on_ground and bool(intent.get("jump", false)):
		vel.y = jump_velocity
		on_ground = false

	var nx := pos.x + vel.x * dt
	var ny := pos.y + vel.y * dt
	var nz := pos.z + vel.z * dt

	if geo != null:
		var cur_cell: Vector2i = geo.cell_of(pos.x, pos.z)
		var target_cell: Vector2i = geo.cell_of(nx, nz)
		if target_cell != cur_cell and not geo.has_cell(target_cell) and geo.has_cell(cur_cell):
			var cell_size: float = geo.cell_size()
			var x0 := cur_cell.x * cell_size + PLAYER_RADIUS
			var z0 := cur_cell.y * cell_size + PLAYER_RADIUS
			var x1 := (cur_cell.x + 1) * cell_size - PLAYER_RADIUS
			var z1 := (cur_cell.y + 1) * cell_size - PLAYER_RADIUS
			nx = clampf(nx, x0, x1)
			nz = clampf(nz, z0, z1)

		var colliders: Array = geo.colliders_near(nx, nz)

		var height: float = geo.height_at(nx, nz)
		var support := NAN
		if not is_nan(height):
			support = height
		var prev_feet := pos.y - PLAYER_HALF_HEIGHT
		var prop_support := _support_height(ny, nx, nz, colliders, prev_feet)
		if not is_nan(prop_support):
			support = prop_support if is_nan(support) else maxf(support, prop_support)

		if is_nan(support):
			on_ground = false
		else:
			var ground := support + PLAYER_HALF_HEIGHT
			if ny <= ground:
				ny = ground
				vel.y = 0.0
				on_ground = true
			else:
				on_ground = false

		var resolved := _resolve_horizontal(nx, ny, nz, colliders, vel)
		nx = resolved[0]
		nz = resolved[1]
	else:
		on_ground = false

	if length > 0.01:
		var target_yaw := atan2(-mx, -mz)
		yaw = lerp_angle(yaw, target_yaw, clampf(turn_speed * dt, 0.0, 1.0))

	return {
		"pos": Vector3(nx, ny, nz),
		"vel": vel,
		"yaw": yaw,
		"on_ground": on_ground,
	}

static func _collider_bounds(collider: Dictionary) -> Array:
	var center: Vector3 = collider.center
	if str(collider.type) == "box":
		var size: Vector3 = collider.size
		return [center.x, center.y, center.z, size.x * 0.5, size.y * 0.5, size.z * 0.5]
	var radius := float(collider.get("radius", 0.5))
	var height := float(collider.get("height", radius * 2.0))
	return [center.x, center.y, center.z, radius, height * 0.5, radius]

static func _resolve_horizontal(nx: float, ny: float, nz: float, colliders: Array, vel: Vector3) -> Array:
	var feet := ny - PLAYER_HALF_HEIGHT
	var head := ny + PLAYER_HALF_HEIGHT
	for collider in colliders:
		var bounds := _collider_bounds(collider)
		var bx: float = bounds[0]
		var by: float = bounds[1]
		var bz: float = bounds[2]
		var half_x: float = bounds[3]
		var half_y: float = bounds[4]
		var half_z: float = bounds[5]
		var top := by + half_y
		var bottom := by - half_y
		if not (feet < top - STEP_EPS and head > bottom):
			continue

		if str(collider.type) == "box":
			var hx := half_x + PLAYER_RADIUS
			var hz := half_z + PLAYER_RADIUS
			var dx := nx - bx
			var dz := nz - bz
			if absf(dx) < hx and absf(dz) < hz:
				var px := hx - absf(dx)
				var pz := hz - absf(dz)
				if px < pz:
					if dx >= 0.0:
						nx = bx + hx
						if vel.x < 0.0:
							vel.x = 0.0
					else:
						nx = bx - hx
						if vel.x > 0.0:
							vel.x = 0.0
				else:
					if dz >= 0.0:
						nz = bz + hz
						if vel.z < 0.0:
							vel.z = 0.0
					else:
						nz = bz - hz
						if vel.z > 0.0:
							vel.z = 0.0
		else:
			var dx2 := nx - bx
			var dz2 := nz - bz
			var dist := sqrt(dx2 * dx2 + dz2 * dz2)
			var rr := half_x + PLAYER_RADIUS
			if dist < rr:
				var ux := 1.0
				var uz := 0.0
				if dist > 1e-6:
					ux = dx2 / dist
					uz = dz2 / dist
				nx = bx + ux * rr
				nz = bz + uz * rr
				var dot := vel.x * ux + vel.z * uz
				if dot < 0.0:
					vel.x -= dot * ux
					vel.z -= dot * uz

	return [nx, nz]

static func _support_height(ny: float, nx: float, nz: float, colliders: Array, prev_feet: float) -> float:
	var best := NAN
	for collider in colliders:
		var bounds := _collider_bounds(collider)
		var bx: float = bounds[0]
		var by: float = bounds[1]
		var bz: float = bounds[2]
		var half_x: float = bounds[3]
		var half_y: float = bounds[4]
		var half_z: float = bounds[5]
		var top := by + half_y
		if prev_feet < top - SNAP_TOL:
			continue
		var dx := nx - bx
		var dz := nz - bz
		if str(collider.type) == "box":
			if absf(dx) <= half_x + SUPPORT_MARGIN and absf(dz) <= half_z + SUPPORT_MARGIN:
				best = top if is_nan(best) else maxf(best, top)
		elif sqrt(dx * dx + dz * dz) <= half_x + SUPPORT_MARGIN:
			best = top if is_nan(best) else maxf(best, top)
	return best

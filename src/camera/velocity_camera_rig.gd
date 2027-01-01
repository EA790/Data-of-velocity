class_name VelocityCameraRig
extends Node3D
## Free Look camera rig: 3rd-person orbit with collision + auto-recenter, and a 1st-person
## cockpit view with clamped look, subtle head bob and lateral-G apex look.
##
## All distances/FOVs/eye offsets are read from the vehicle's `camera` block in
## `data/cars/<id>.json`, so the rig works for any car without edits.

signal mode_changed(mode: int)

enum Mode { THIRD_PERSON, COCKPIT }

const THIRD_PERSON_LOOK_SPEED := 0.0035
const PAD_LOOK_SPEED := 2.6
const COCKPIT_YAW_LIMIT := 85.0
const COCKPIT_PITCH_LIMIT := 30.0
const RECENTER_RATE := 3.2
const MIN_DISTANCE := 1.3
const COLLISION_MARGIN := 0.28

var vehicle: BaseVehicle
var camera: Camera3D
var mode: Mode = Mode.THIRD_PERSON

var orbit_yaw: float = 0.0
var orbit_pitch: float = 0.0
var look_yaw: float = 0.0
var look_pitch: float = 0.0
var _look_delta := Vector2.ZERO
var _apex_yaw: float = 0.0
var _bob_time: float = 0.0
var _roll: float = 0.0
var _shake: float = 0.0
var _rng := RandomNumberGenerator.new()
var _cam_pos := Vector3.ZERO
var _has_cam_pos := false


func _ready() -> void:
	top_level = true
	process_priority = 20
	camera = Camera3D.new()
	camera.name = "MainCamera"
	camera.near = 0.08
	camera.far = 700.0
	camera.current = true
	add_child(camera)
	camera.add_to_group("main_camera")


## Binds the rig to a vehicle and snaps the camera behind it.
func attach(target: BaseVehicle) -> void:
	vehicle = target
	_has_cam_pos = false
	orbit_yaw = 0.0
	orbit_pitch = _default_orbit_pitch()
	if vehicle != null:
		vehicle.set_interior_visible(mode == Mode.COCKPIT)


func toggle_mode() -> void:
	set_mode(Mode.COCKPIT if mode == Mode.THIRD_PERSON else Mode.THIRD_PERSON)


func set_mode(new_mode: Mode) -> void:
	if mode == new_mode:
		return
	mode = new_mode
	look_yaw = 0.0
	look_pitch = 0.0
	orbit_yaw = 0.0
	orbit_pitch = _default_orbit_pitch()
	if vehicle != null:
		vehicle.set_interior_visible(mode == Mode.COCKPIT)
	Settings.set_value(&"camera/mode", int(mode))
	mode_changed.emit(int(mode))


## FOV offset (degrees) from Settings -> Camera -> FOV, applied on top of each car's FOV.
func _fov_offset() -> float:
	return clampf(float(Settings.get_value(&"camera/fov_offset", 0.0)), -15.0, 20.0)


func get_mode_name() -> String:
	return "Cockpit" if mode == Mode.COCKPIT else "Chase"


func _unhandled_input(event: InputEvent) -> void:
	if not Input.is_action_pressed("free_look"):
		return
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		_look_delta += motion.relative


func _process(delta: float) -> void:
	# Live camera mode from Settings (Velocity OS -> Settings -> Camera).
	var want_mode := Mode.COCKPIT if int(Settings.get_value(&"camera/mode", 0)) == 1 else Mode.THIRD_PERSON
	if want_mode != mode:
		set_mode(want_mode)
	if vehicle == null or not is_instance_valid(vehicle):
		return
	if Input.is_action_just_pressed("camera_toggle"):
		toggle_mode()
	var spec: Dictionary = vehicle.get_camera_spec()
	var invert_y := bool(Settings.get_value(&"controls/invert_free_look_y", false))
	var look_input := _consume_look_input(delta, invert_y)
	var free_look := Input.is_action_pressed("free_look")
	if mode == Mode.COCKPIT:
		_update_cockpit(delta, spec, look_input, free_look)
	else:
		_update_third_person(delta, spec, look_input, free_look)


## Returns the look delta this frame: mouse motion while `free_look` is held plus the
## right analogue stick (if any).
func _consume_look_input(delta: float, invert_y: bool) -> Vector2:
	var out := _look_delta
	_look_delta = Vector2.ZERO
	var pad := Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if pad.length() > 0.18:
		out += Vector2(pad.x, pad.y * (1.0 if invert_y else -1.0)) * PAD_LOOK_SPEED * delta * 400.0
	# Mouse: dragging up (negative Y) looks down by default.
	out.y *= (1.0 if invert_y else -1.0)
	return out


func _default_orbit_pitch() -> float:
	if vehicle == null:
		return 0.12
	var spec: Dictionary = vehicle.get_camera_spec()
	var dist := maxf(1.0, float(spec.get("third_person_distance", 5.6)))
	var height := float(spec.get("third_person_height", 1.55))
	var pivot_h := height * 0.62
	return atan2(height - pivot_h, dist)


func _update_third_person(delta: float, spec: Dictionary, look: Vector2, free_look: bool) -> void:
	var distance := maxf(2.0, float(spec.get("third_person_distance", 5.6)))
	var height := float(spec.get("third_person_height", 1.55))
	var base_fov := float(spec.get("third_person_fov", 68.0))
	var pitch0 := _default_orbit_pitch()

	if free_look:
		orbit_yaw -= look.x * THIRD_PERSON_LOOK_SPEED
		orbit_pitch += look.y * THIRD_PERSON_LOOK_SPEED
		orbit_pitch = clampf(orbit_pitch, -0.35, 1.15)
	else:
		# Auto-recenter behind the car.
		var t := 1.0 - exp(-RECENTER_RATE * delta)
		orbit_yaw = lerp_angle(orbit_yaw, 0.0, t)
		orbit_pitch = lerpf(orbit_pitch, pitch0, t)
	orbit_yaw = wrapf(orbit_yaw, -PI, PI)

	var car_basis := vehicle.global_transform.basis.orthonormalized()
	var fwd := -car_basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var car_yaw := atan2(-fwd.x, -fwd.z)
	var total_yaw := car_yaw + orbit_yaw
	var pivot := vehicle.global_position + Vector3(0.0, height * 0.62, 0.0)
	var offset := Vector3(sin(total_yaw) * cos(orbit_pitch), sin(orbit_pitch), cos(total_yaw) * cos(orbit_pitch)) * distance
	var desired := pivot + offset

	# Collision: pull the camera in if anything blocks the boom.
	var space := get_world_3d().direct_space_state
	if space != null:
		var query := PhysicsRayQueryParameters3D.create(pivot, desired, 0xFFFFFFFF, [vehicle.get_rid()])
		query.collide_with_areas = false
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			var hit_pos: Vector3 = hit.get("position", desired)
			var dir := (desired - pivot).normalized()
			var len_to_hit := maxf(MIN_DISTANCE, pivot.distance_to(hit_pos) - COLLISION_MARGIN)
			desired = pivot + dir * minf(len_to_hit, distance)

	if not _has_cam_pos:
		_cam_pos = desired
		_has_cam_pos = true
	else:
		_cam_pos = _cam_pos.lerp(desired, clampf(delta * 14.0, 0.0, 1.0))

	var speed_factor := clampf(vehicle.get_speed_kph() / maxf(1.0, 305.0), 0.0, 1.0)
	var shake := _update_shake(delta, speed_factor)
	var look_target := pivot + fwd * 1.2 + Vector3(0.0, 0.2, 0.0) \
		+ Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0), 0.0) * shake
	var final_pos := _cam_pos + Vector3(0.0, _rng.randf_range(-1.0, 1.0) * shake, 0.0)
	if final_pos.distance_squared_to(look_target) > 0.04:
		camera.global_transform = camera.global_transform.looking_at(look_target, Vector3.UP)
		camera.global_position = final_pos
	camera.fov = clampf(base_fov + speed_factor * 7.0 + _fov_offset(), 35.0, 130.0)


func _update_cockpit(delta: float, spec: Dictionary, look: Vector2, free_look: bool) -> void:
	var eye_raw: Array = spec.get("eye_offset", [-0.34, 0.98, -0.10])
	var eye := Vector3(
		float(eye_raw[0]) if eye_raw.size() > 0 else -0.34,
		float(eye_raw[1]) if eye_raw.size() > 1 else 0.98,
		float(eye_raw[2]) if eye_raw.size() > 2 else -0.10)
	var base_fov := float(spec.get("cockpit_fov", 78.0))
	var yaw_limit := deg_to_rad(COCKPIT_YAW_LIMIT)
	var pitch_limit := deg_to_rad(COCKPIT_PITCH_LIMIT)

	if free_look:
		look_yaw -= look.x * THIRD_PERSON_LOOK_SPEED
		look_pitch += look.y * THIRD_PERSON_LOOK_SPEED
		look_yaw = clampf(look_yaw, -yaw_limit, yaw_limit)
		look_pitch = clampf(look_pitch, -pitch_limit, pitch_limit)
	else:
		var t := 1.0 - exp(-RECENTER_RATE * delta)
		look_yaw = lerpf(look_yaw, 0.0, t)
		look_pitch = lerpf(look_pitch, 0.0, t)

	var car_basis := vehicle.global_transform.basis.orthonormalized()
	var fwd := -car_basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP).normalized()
	var car_yaw := atan2(-fwd.x, -fwd.z)
	var forward_speed := vehicle.linear_velocity.dot(-car_basis.z)
	var speed_factor := clampf(absf(forward_speed) / 60.0, 0.0, 1.0)

	# Lateral G → subtle apex look into the corner + gentle body lean.
	var lat_accel := vehicle.angular_velocity.y * forward_speed + vehicle.linear_velocity.dot(right) * 0.35
	var apex_target := clampf(-lat_accel * 0.03, -0.16, 0.16)
	_apex_yaw = lerpf(_apex_yaw, apex_target, clampf(delta * 4.0, 0.0, 1.0))

	_bob_time += delta * (5.0 + absf(forward_speed) * 0.22)
	var bob := sin(_bob_time) * 0.0035 * clampf(absf(forward_speed) / 25.0, 0.0, 1.0)
	var roll_target := clampf(-lat_accel * 0.006, -0.06, 0.06)
	_roll = lerpf(_roll, roll_target, clampf(delta * 6.0, 0.0, 1.0))

	var pos := vehicle.global_transform * (eye + Vector3(0.0, bob, 0.0))
	var yaw := car_yaw + look_yaw + _apex_yaw
	var pitch := look_pitch - 0.035
	var basis := Basis.from_euler(Vector3(pitch, yaw, _roll), EULER_ORDER_YXZ)
	camera.global_transform = Transform3D(basis, pos)
	camera.fov = clampf(base_fov + speed_factor * 8.0 + _fov_offset(), 35.0, 130.0)
	_cam_pos = pos
	_has_cam_pos = true


func _update_shake(delta: float, speed_factor: float) -> float:
	var amount := float(Settings.get_value(&"controls/camera_shake", 0.6))
	var high = vehicle.get_speed_kph() / float(vehicle.car_data.get("performance", {}).get("top_speed_kph", 305.0))
	var boost := 2.2 if vehicle.is_boosting() else 1.0
	var target := clampf((speed_factor * speed_factor * 0.035 + maxf(0.0, high - 0.82) * 0.06) * amount * boost, 0.0, 0.05)
	_shake = lerpf(_shake, target, clampf(delta * 5.0, 0.0, 1.0))
	return _shake

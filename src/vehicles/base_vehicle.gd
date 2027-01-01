class_name BaseVehicle
extends VehicleBody3D
## Data-driven street car.
##
## Every tuning value (mass, suspension, tyres, gearbox, nitro, aero, camera) comes from
## the car's JSON definition in `data/cars/`; the visual model is the glTF exported by
## `tools/asset-pipeline/blender/build_bram_r3_gt.py`. Nothing about the Bram R3 GT is
## hardcoded here, so future cars only need a JSON file + a `.glb` with the same nodes.

signal gear_changed(gear: int)
signal nitro_changed(active: bool)
signal reset_performed()
signal broken_down_changed(active: bool)

## Distance (m) where LOD1 takes over from LOD0, and where LOD2 takes over from LOD1.
const LOD_DISTANCE_NEAR := 42.0
const LOD_DISTANCE_FAR := 95.0
## Brake force scale: VehicleBody3D.brake is a per-step impulse limit, not Newtons.
const BRAKE_SCALE := 85.0
const REVERSE_RATIO := 3.0
const AIR_DENSITY := 1.225
## Suspension geometry derived from the JSON (see _derive_suspension()).
const REST_LENGTH_MIN := 0.16
const REST_LENGTH_MAX := 0.26
## Static compression at rest as a fraction of wheel_rest_length (the 40-50 % target).
const REST_COMPRESSION := 0.42
## Extra bump travel on top of the static sag so the body never bottoms out on kerbs.
const BUMP_MARGIN := 0.06
## Chassis collider clearance above the ground at rest, per corner (m).
const COLLIDER_CLEARANCE := 0.14
const COLLIDER_HEIGHT := 0.62

@export var car_data_path: String = "res://data/cars/bram_r3_gt.json"

var car_id: String = ""
var car_data: Dictionary = {}
var cam_spec: Dictionary = {}

## Flooded state: the car left the road and ended up in the sea. Throttle, brake, steering
## and nitro are ignored, buoyancy + damping settle it on the water surface, and the HUD
## offers "RESET TO ROAD".
var broken_down: bool = false
var _water_y: float = -1.75

# --- visual model ---
var car_model: Node3D
var _lod_roots: Dictionary = {}
var _interior_hi: Node3D
var _interior_lo: Node3D
var _adaptive_cockpit: AdaptiveCockpit
var steering_wheel: Node3D
var _steering_wheel_base: Vector3
var _steer_wheel_ratio: float = 2.4
var _wheel_meshes: Dictionary = {}     # corner -> Array[MeshInstance3D] (LOD0, LOD1, LOD2)
var _wheel_vis: Dictionary = {}        # corner -> Node3D holding the visual wheel at the hub
var _wheel_lod_level: int = 0
var _interior_visible: bool = false

# --- vehicle physics state ---
var wheels: Dictionary = {}            # corner -> VehicleWheel3D
var gear: int = 1
var engine_rpm: float = 950.0
var nitro_charge: float = 1.0
var nitro_active: bool = false
var throttle: float = 0.0
var brake_input: float = 0.0
var steer_input: float = 0.0
var _shift_timer: float = 0.0
var _stat_timer: float = 0.0
var _nitro_seconds: float = 0.0
var _max_gear: int = 1

# --- cached spec values (read from JSON in _ready) ---
var _mass: float = 1200.0
var _wheel_radius: float = 0.34
var _rest_length: float = 0.25        # derived: clamped wheel_rest_length
var _max_travel: float = 0.16         # JSON max_travel (used as a floor for _travel)
var _stiffness: float = 40000.0       # JSON spring rate (N/m), informational
var _damper: float = 3000.0           # JSON damper rate (N·s/m), sets the damping ratio
var _sag: float = 0.10                # static sag at rest (m)
var _spring_rate: float = 24.0        # Godot suspension_stiffness (s^-2; N/mm per Mg)
var _travel: float = 0.16             # symmetric bump/droop travel (m)
var _damping_comp: float = 3.0        # suspension damping, compression
var _damping_relax: float = 4.2       # suspension damping, rebound
var _wheel_mount_y: float = 0.14      # VehicleWheel3D mount height in body space (m)
var _collider_clearance: float = COLLIDER_CLEARANCE
var _grip_front: float = 1.5
var _grip_rear: float = 1.5
var _max_angle_deg: float = 34.0
var _high_speed_angle_deg: float = 9.0
var _steer_rate: float = 4.0
var _steer_return_rate: float = 6.0
var _idle_rpm: float = 900.0
var _redline_rpm: float = 7500.0
var _torque_curve: Array = []
var _final_drive: float = 3.5
var _gear_ratios: Array = []
var _shift_time: float = 0.15
var _efficiency: float = 0.88
var _brake_torque: float = 2200.0
var _handbrake_torque: float = 1500.0
var _drag_coefficient: float = 0.34
var _frontal_area: float = 2.0
var _downforce_coefficient: float = 1.0
var _nitro_extra_torque: float = 200.0
var _nitro_drain: float = 0.2
var _nitro_recharge: float = 0.03
var _nitro_min_speed_kph: float = 40.0
var _spawn_offset_y: float = 0.0
var _top_speed_kph: float = 300.0


func _ready() -> void:
	if not _load_car_data():
		return
	_build_visual_model()
	_ensure_body_collider()
	_build_wheels()
	_spawn_offset_y = _compute_spawn_offset()
	engine_rpm = _idle_rpm
	nitro_charge = 1.0
	_apply_lod_ranges()
	add_to_group("vehicle")


## Loads the JSON definition and caches every driving value used below.
func _load_car_data() -> bool:
	var text := FileAccess.get_file_as_string(car_data_path)
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("BaseVehicle: cannot load car data %s" % car_data_path)
		return false
	car_data = parsed
	car_id = str(car_data.get("id", ""))
	var phys: Dictionary = car_data.get("physics", {})
	var sus: Dictionary = phys.get("suspension", {})
	var wheel_spec: Dictionary = phys.get("wheels", {})
	var tire: Dictionary = phys.get("tire", {})
	var steer: Dictionary = phys.get("steering", {})
	var engine: Dictionary = phys.get("engine", {})
	var brakes: Dictionary = phys.get("brakes", {})
	var aero: Dictionary = phys.get("aero", {})
	var nitro: Dictionary = phys.get("nitro", {})
	var perf: Dictionary = car_data.get("performance", {})
	cam_spec = car_data.get("camera", {})

	_mass = maxf(200.0, float(phys.get("mass_kg", 1200.0)))
	# RigidBody3D defaults to a tiny placeholder mass; every force below (suspension,
	# engine, brakes, aero) is computed in Newtons for the real kerb weight.
	mass = _mass
	_rest_length = float(sus.get("rest_length", 0.26))
	_stiffness = float(sus.get("stiffness", 40000.0))
	_damper = float(sus.get("damper", 3000.0))
	_max_travel = float(sus.get("max_travel", 0.16))
	_derive_suspension()
	_wheel_radius = float(wheel_spec.get("radius", 0.34))
	_grip_front = float(tire.get("grip_front", 1.5))
	_grip_rear = float(tire.get("grip_rear", 1.5))
	_max_angle_deg = float(steer.get("max_angle_deg", 34.0))
	_high_speed_angle_deg = float(steer.get("high_speed_angle_deg", 9.0))
	_steer_rate = float(steer.get("steer_rate", 4.0))
	_steer_return_rate = float(steer.get("return_rate", 6.0))
	_idle_rpm = float(engine.get("idle_rpm", 900.0))
	_redline_rpm = float(engine.get("redline_rpm", 7500.0))
	_torque_curve = engine.get("torque_curve", [])
	_final_drive = float(engine.get("final_drive", 3.5))
	_gear_ratios = engine.get("gear_ratios", [3.0, 2.0, 1.4, 1.0])
	_shift_time = float(engine.get("shift_time", 0.15))
	_efficiency = float(engine.get("efficiency", 0.88))
	_brake_torque = float(brakes.get("max_torque", 2200.0))
	_handbrake_torque = float(brakes.get("handbrake_torque", 1500.0))
	_drag_coefficient = float(aero.get("drag_coefficient", 0.34))
	_frontal_area = float(aero.get("frontal_area", 2.0))
	_downforce_coefficient = float(aero.get("downforce_coefficient", 1.0))
	_nitro_extra_torque = float(nitro.get("extra_torque_nm", 200.0))
	_nitro_drain = maxf(0.01, float(nitro.get("drain_per_sec", 0.2)))
	_nitro_recharge = float(nitro.get("recharge_per_sec", 0.03))
	_nitro_min_speed_kph = float(nitro.get("min_speed_kph", 40.0))
	_top_speed_kph = float(perf.get("top_speed_kph", 300.0))
	_max_gear = maxi(1, _gear_ratios.size())
	_wheel_radius = maxf(0.15, _wheel_radius)
	_gear_ratios.resize(_max_gear)
	return true


## Derives the VehicleWheel3D suspension from the car JSON.
##
## Godot's raycast vehicle applies suspension forces already multiplied by the chassis
## mass (`suspensionForce = (k·x - c·v) · mass`), so `suspension_stiffness` behaves as an
## acceleration per metre of compression: at rest `sag = g / (4·k)` independent of mass.
## We pick sag = 42 % of wheel_rest_length (the 40-50 % target) and solve for k, then set
## damping from the corner oscillator's critical damping `2·ζ·√k`, with ζ taken from the
## JSON damper rate (softer cars ride softer, stiff cars stay planted).
##
## Mount height: the engine normalises the wheel ray by `raylen + radius` instead of
## `raylen` (ray length = rest + radius, starting one radius above the hard point), so the
## suspension length it reports is
##     susp = a * (bodyY + mount + radius) - radius,   a = raylen / (raylen + radius).
## Solving `mount + susp = rest - sag` for a body resting at y = 0 gives the mount below.
## The glTF origin is authored on the ground, so this makes the chassis rest at y = 0 with
## the hubs at `radius` above the contact patch; the wheels are never pulled under the road.
func _derive_suspension() -> void:
	_rest_length = clampf(_rest_length, REST_LENGTH_MIN, REST_LENGTH_MAX)
	_sag = _rest_length * REST_COMPRESSION
	# Corner sprung load (N) over the desired sag gives the physical rate; dividing by the
	# chassis mass converts N/m into the per-mass unit Godot's stiffness actually uses.
	var corner_load := _mass * 9.81 * 0.25
	_spring_rate = corner_load / (_sag * _mass)
	_travel = maxf(_max_travel, _sag + BUMP_MARGIN)
	var zeta := clampf(_damper / 12000.0, 0.30, 0.55)
	var critical := 2.0 * sqrt(_spring_rate)
	_damping_comp = zeta * critical
	_damping_relax = _damping_comp * 1.45
	var rest_susp := _rest_length - _sag
	var raylen := _rest_length + _wheel_radius
	_wheel_mount_y = rest_susp + _wheel_radius * (rest_susp + _wheel_radius) / raylen
	var chassis: Dictionary = car_data.get("physics", {}).get("chassis_collider", {})
	_collider_clearance = maxf(0.10, float(chassis.get("clearance", COLLIDER_CLEARANCE)))


## Builds the chassis collision box from the JSON dimensions unless the scene already
## supplied one. Its bottom is raised to `clearance` above the ground at rest so the car
## always rides on its suspension (and never pins itself to the asphalt).
func _ensure_body_collider() -> void:
	if get_node_or_null("BodyCollider") != null:
		return
	var phys: Dictionary = car_data.get("physics", {})
	var wheel_spec: Dictionary = phys.get("wheels", {})
	var chassis: Dictionary = phys.get("chassis_collider", {})
	var width := maxf(float(wheel_spec.get("front_track", 1.6)), float(wheel_spec.get("rear_track", 1.6)))
	var half_tracks := width * 0.5
	var axle_front := float(wheel_spec.get("axle_z_front", -1.35))
	var axle_rear := float(wheel_spec.get("axle_z_rear", 1.35))
	var length := absf(axle_rear - axle_front) + 2.0 * _wheel_radius + 0.30
	var size := Vector3(
		float(chassis.get("width", 2.0 * half_tracks - 0.10)),
		float(chassis.get("height", COLLIDER_HEIGHT)),
		float(chassis.get("length", length)))
	var shape := CollisionShape3D.new()
	shape.name = "BodyCollider"
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position = Vector3(0.0, _collider_clearance + size.y * 0.5, 0.0)
	add_child(shape)


## Spawns the glTF model, wires LOD nodes, interior and the steering wheel.
func _build_visual_model() -> void:
	var model_spec: Dictionary = car_data.get("model", {})
	var glb_path := str(model_spec.get("glb_path", ""))
	var packed: PackedScene = load(glb_path) as PackedScene
	if packed == null:
		push_error("BaseVehicle: cannot load model %s" % glb_path)
		return
	car_model = packed.instantiate() as Node3D
	car_model.name = "CarModel"
	add_child(car_model)

	_lod_roots[0] = _find_child_prefix(car_model, "LOD0")
	_lod_roots[1] = _find_child_prefix(car_model, "LOD1")
	_lod_roots[2] = _find_child_prefix(car_model, "LOD2")
	_interior_hi = _find_child_prefix(car_model, "Interior_Hi") as Node3D
	_interior_lo = _find_child_prefix(car_model, "Interior_Lo") as Node3D
	# Older exports can carry an empty Interior_Hi node for interior-less cars; treat it
	# as "no interior" so the Adaptive Modular Cockpit is installed instead.
	if _interior_hi != null and _geometry_descendants(_interior_hi).is_empty():
		_interior_hi = null
	if _interior_hi != null:
		steering_wheel = _find_child_prefix(_interior_hi, "SteeringWheel") as Node3D
	if steering_wheel != null:
		_steering_wheel_base = steering_wheel.rotation
	if _interior_hi != null:
		_interior_hi.visible = false
	if _interior_lo != null:
		_interior_lo.visible = false
	if _interior_hi == null:
		_install_adaptive_cockpit()


## Cars without an Interior_Hi node (e.g. the Polyy.AI imports) get a procedural cockpit
## from data/cockpits/cockpits.json. Its steering wheel is driven exactly like a baked one.
func _install_adaptive_cockpit() -> void:
	var cockpit := AdaptiveCockpit.new()
	cockpit.name = "AdaptiveCockpit"
	add_child(cockpit)
	var car_class := str(car_data.get("car_class", ""))
	if not cockpit.setup(car_id, car_class):
		cockpit.queue_free()
		return
	_adaptive_cockpit = cockpit
	steering_wheel = cockpit.get_steering_wheel()
	if steering_wheel != null:
		_steering_wheel_base = steering_wheel.rotation
	_steer_wheel_ratio = cockpit.get_steer_ratio()


## Builds one VehicleWheel3D per corner from the JSON dimensions, moves the glTF wheel
## meshes under them (so they steer/spin with the physics) and parks the calipers on
## the body so they stay put while the wheel rotates.
func _build_wheels() -> void:
	var phys: Dictionary = car_data.get("physics", {})
	var wheel_spec: Dictionary = phys.get("wheels", {})
	var front_track := float(wheel_spec.get("front_track", 1.6))
	var rear_track := float(wheel_spec.get("rear_track", 1.6))
	var axle_front := float(wheel_spec.get("axle_z_front", -1.35))
	var axle_rear := float(wheel_spec.get("axle_z_rear", 1.35))
	var mount_y := _wheel_mount_y
	var drive: String = str(car_data.get("drivetrain", "RWD"))

	var layout := {
		"FL": Vector3(-front_track * 0.5, mount_y, axle_front),
		"FR": Vector3(front_track * 0.5, mount_y, axle_front),
		"RL": Vector3(-rear_track * 0.5, mount_y, axle_rear),
		"RR": Vector3(rear_track * 0.5, mount_y, axle_rear),
	}
	# Per-wheel force ceiling: ~3.5x the static corner load, plenty for kerbs and landings.
	var max_force := clampf(_mass * 9.81 * 0.9, 4000.0, 40000.0)
	for corner: String in layout.keys():
		var pos: Vector3 = layout[corner]
		var wheel := VehicleWheel3D.new()
		wheel.name = "Wheel_" + corner
		wheel.position = pos
		wheel.wheel_radius = _wheel_radius
		wheel.wheel_rest_length = _rest_length
		wheel.wheel_friction_slip = _grip_front if corner.begins_with("F") else _grip_rear
		wheel.wheel_roll_influence = 0.12
		wheel.suspension_travel = _travel
		wheel.suspension_stiffness = _spring_rate
		wheel.suspension_max_force = max_force
		wheel.damping_compression = _damping_comp
		wheel.damping_relaxation = _damping_relax
		wheel.use_as_steering = corner.begins_with("F")
		wheel.use_as_traction = (drive == "AWD") or (drive == "RWD" and corner.begins_with("R")) \
			or (drive == "FWD" and corner.begins_with("F"))
		add_child(wheel)
		wheels[corner] = wheel

		# Calipers: stay with the body at the hub position, never spin with the wheel.
		var caliper_holder := Node3D.new()
		caliper_holder.name = "Caliper_" + corner
		caliper_holder.position = Vector3(pos.x, _wheel_radius, pos.z)
		add_child(caliper_holder)

		# Godot parks the wheel node on the ground contact patch, while the glTF wheel
		# meshes are modelled around the hub. They therefore live under a holder that
		# follows the wheel's steering/spin basis but is offset +radius along the contact
		# normal, updated every rendered frame in _update_wheel_visuals().
		var vis := Node3D.new()
		vis.name = "WheelVis_" + corner
		vis.position = Vector3(pos.x, _wheel_radius, pos.z)
		add_child(vis)
		_wheel_vis[corner] = vis

		var mesh_list: Array = []
		for lod: int in [0, 1, 2]:
			var lod_root: Node3D = _lod_roots.get(lod) as Node3D
			if lod_root == null:
				continue
			var wheel_mesh := _take_child_matching(lod_root, "Wheel", "_" + corner)
			if wheel_mesh != null:
				vis.add_child(wheel_mesh)
				wheel_mesh.transform = Transform3D.IDENTITY
				mesh_list.append(wheel_mesh)
			var caliper_mesh := _take_child_matching(lod_root, "Caliper", "_" + corner)
			if caliper_mesh != null:
				caliper_holder.add_child(caliper_mesh)
				caliper_mesh.transform = Transform3D.IDENTITY
		_wheel_meshes[corner] = mesh_list

	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	var com_y := float(phys.get("center_of_mass_y", -0.16))
	# JSON stores the COM offset below the body centreline (negative = lower).
	center_of_mass = Vector3(0.0, clampf(-com_y, 0.05, 0.6), 0.0)


## Expected static suspension sag → how far the body origin must sit above the ground
## so the tyres rest on it when the scene starts.
func _compute_spawn_offset() -> float:
	# The mount is derived so the body origin settles exactly on the ground plane (where the
	# glTF origin is authored); never spawn below it.
	return maxf(0.0, (_rest_length - _sag) - _wheel_mount_y)


## Distance thresholds for the three exterior LODs (engine-driven VisibilityRange).
func _apply_lod_ranges() -> void:
	var settings := [
		[0, 0.0, LOD_DISTANCE_NEAR],
		[1, LOD_DISTANCE_NEAR, LOD_DISTANCE_FAR],
		[2, LOD_DISTANCE_FAR, 0.0],
	]
	for entry: Array in settings:
		var root: Node3D = _lod_roots.get(entry[0]) as Node3D
		if root == null:
			continue
		for node: Node in _geometry_descendants(root):
			var gi := node as GeometryInstance3D
			if gi == null:
				continue
			gi.visibility_range_begin = float(entry[1])
			gi.visibility_range_begin_margin = 0.0
			gi.visibility_range_end = float(entry[2])
			gi.visibility_range_end_margin = 0.0
			gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED


## Shows the high-detail cockpit (Interior_Hi + SteeringWheel, or the Adaptive Modular
## Cockpit for cars without one) in first-person view, and swaps the glass:
## Mat_Glass_Exterior in third person, Mat_Glass_Interior while inside the cabin.
func set_interior_visible(show_interior: bool) -> void:
	_interior_visible = show_interior
	if _interior_hi != null:
		_interior_hi.visible = show_interior
	if _interior_lo != null:
		_interior_lo.visible = false
	if _adaptive_cockpit != null:
		_adaptive_cockpit.visible = show_interior
	AdaptiveCockpit.set_glass_interior(car_model, show_interior)


func is_interior_visible() -> bool:
	return _interior_visible


## Number of wheels currently touching the ground (0-4). Useful for telemetry and HUD.
func wheels_in_contact() -> int:
	var count := 0
	for w: VehicleWheel3D in wheels.values():
		if w.is_in_contact():
			count += 1
	return count


## Mean skid info across the wheels: 1.0 = full grip, lower values mean tyre slip.
func get_skid_fraction() -> float:
	if wheels.is_empty():
		return 1.0
	var total := 0.0
	for w: VehicleWheel3D in wheels.values():
		total += w.get_skidinfo()
	return total / float(wheels.size())


func is_cockpit_visible() -> bool:
	if _adaptive_cockpit != null:
		return _adaptive_cockpit.visible
	if _interior_hi != null:
		return _interior_hi.visible
	return false


## Cockpit source for reports/debug: adaptive module id, "Interior_Hi" or "" when none.
func get_cockpit_id() -> String:
	if _adaptive_cockpit != null:
		return _adaptive_cockpit.module_id
	if _interior_hi != null:
		return "Interior_Hi"
	return ""


## Places the car at a spawn transform (already including the static-sag height).
func spawn_at(xf: Transform3D) -> void:
	reset_to(xf)


## Teleports the car and clears all motion and gearbox state.
func reset_to(xf: Transform3D) -> void:
	broken_down = false
	linear_damp = 0.0
	angular_damp = 0.0
	global_transform = Transform3D(xf.basis.orthonormalized(), xf.origin + Vector3(0.0, _spawn_offset_y, 0.0))
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	engine_force = 0.0
	brake = 0.0
	steering = 0.0
	gear = 1
	engine_rpm = _idle_rpm
	_shift_timer = 0.0
	nitro_active = false
	throttle = 0.0
	brake_input = 0.0
	_water_y = -1.75
	steer_input = 0.0
	if steering_wheel != null:
		steering_wheel.rotation = _steering_wheel_base
	broken_down_changed.emit(false)
	reset_performed.emit()


## Enters the flooded / broken-down state. `water_y` is the world height of the water plane.
func enter_broken_down(water_y: float) -> void:
	if broken_down:
		return
	_water_y = water_y
	broken_down = true
	nitro_active = false
	throttle = 0.0
	brake_input = 0.0
	steer_input = 0.0
	engine_force = 0.0
	brake = 0.0
	steering = 0.0
	linear_damp = 2.5
	angular_damp = 4.0
	broken_down_changed.emit(true)


func clear_broken_down() -> void:
	if not broken_down:
		return
	broken_down = false
	linear_damp = 0.0
	angular_damp = 0.0
	broken_down_changed.emit(false)


## Flooded physics: no drivetrain input, gentle buoyancy so the body settles on the surface.
func _process_flooded(delta: float) -> void:
	throttle = 0.0
	brake_input = 0.0
	steer_input = 0.0
	engine_force = 0.0
	brake = 0.0
	steering = move_toward(steering, 0.0, 2.5 * delta)
	nitro_active = false
	linear_damp = 2.5
	angular_damp = 4.0
	var depth := (_water_y + 0.15) - global_position.y
	if depth > 0.0:
		apply_central_force(Vector3.UP * _mass * 9.81 * clampf(depth * 2.0, 0.0, 1.15))
	if steering_wheel != null:
		var steer_deg := rad_to_deg(steering)
		steering_wheel.rotation = _steering_wheel_base + Vector3(0.0, 0.0, deg_to_rad(steer_deg) * _steer_wheel_ratio)


func _physics_process(delta: float) -> void:
	if car_data.is_empty():
		return
	if broken_down:
		_process_flooded(delta)
		return
	_shift_timer = maxf(0.0, _shift_timer - delta)
	throttle = Input.get_action_strength("accelerate")
	brake_input = Input.get_action_strength("brake_reverse")
	var handbrake := Input.get_action_strength("handbrake")
	var sensitivity := clampf(float(Settings.get_value(&"controls/steer_sensitivity", 1.0)), 0.3, 2.0)
	steer_input = clampf((Input.get_action_strength("steer_left") - Input.get_action_strength("steer_right")) * sensitivity, -1.5, 1.5)

	var forward_speed := linear_velocity.dot(-global_transform.basis.z)
	var speed_abs := absf(forward_speed)
	var speed_kph := speed_abs * 3.6

	# --- steering: speed-sensitive lock + self-centring ---
	var ratio_limit := clampf(speed_kph / maxf(1.0, _top_speed_kph), 0.0, 1.0)
	var max_angle := deg_to_rad(lerpf(_max_angle_deg, _high_speed_angle_deg, ratio_limit))
	var steer_target := steer_input * max_angle
	var rate := _steer_rate if absf(steer_input) > 0.01 else _steer_return_rate
	steering = move_toward(steering, steer_target, rate * delta * max_angle / maxf(deg_to_rad(_max_angle_deg), 0.01))
	if steering_wheel != null:
		var steer_deg := rad_to_deg(steering)
		steering_wheel.rotation = _steering_wheel_base + Vector3(0.0, 0.0, deg_to_rad(steer_deg) * _steer_wheel_ratio)

	# --- gearbox ---
	var wheel_rpm := speed_abs / (TAU * _wheel_radius) * 60.0
	if gear < 0:
		# Reverse: use the first ratio scaled by REVERSE_RATIO as an effective ratio.
		pass
	var current_ratio := float(_gear_ratios[0]) if gear < 0 else float(_gear_ratios[clampi(gear - 1, 0, _max_gear - 1)])
	var geared_rpm := wheel_rpm * current_ratio * _final_drive
	var idle_target := _idle_rpm * 0.9 + throttle * 1400.0
	var target_rpm := clampf(maxf(geared_rpm, idle_target), _idle_rpm, _redline_rpm)
	engine_rpm = lerpf(engine_rpm, target_rpm, clampf(delta * 9.0, 0.0, 1.0))

	if _shift_timer <= 0.0 and gear > 0:
		if throttle > 0.05 and geared_rpm >= _redline_rpm * 0.95 and gear < _max_gear:
			_start_shift(gear + 1)
		elif gear > 1:
			var lower_rpm := wheel_rpm * float(_gear_ratios[gear - 2]) * _final_drive
			if geared_rpm < _redline_rpm * 0.36 or (throttle > 0.5 and lower_rpm < _redline_rpm * 0.72):
				if geared_rpm < _redline_rpm * 0.36:
					_start_shift(gear - 1)

	# --- engine force, nitro, brakes, reverse ---
	var drive_force := 0.0
	var brake_value := 0.0
	var was_boosting := nitro_active
	nitro_active = false
	if brake_input > 0.01 and forward_speed > 0.8:
		brake_value = brake_input
		if gear != 1 and _shift_timer <= 0.0:
			_start_shift(1)
		if gear < 0:
			gear = 1
			gear_changed.emit(gear)
	else:
		if brake_input > 0.01 and forward_speed <= 0.8 and throttle <= 0.05:
			# Hold brake at a standstill to engage reverse.
			if gear != -1:
				gear = -1
				_shift_timer = minf(_shift_time, 0.12)
				gear_changed.emit(gear)
			if _shift_timer <= 0.0:
				var rev_torque := _torque_at(_idle_rpm + brake_input * 1200.0)
				drive_force = -rev_torque * REVERSE_RATIO * _final_drive * _efficiency / _wheel_radius * brake_input
		elif throttle > 0.01:
			if gear < 0:
				gear = 1
				_shift_timer = minf(_shift_time, 0.12)
				gear_changed.emit(gear)
			if _shift_timer <= 0.0:
				var torque := _torque_at(engine_rpm) * throttle
				if _can_boost(speed_kph):
					nitro_active = true
					torque += _nitro_extra_torque * throttle
				drive_force = torque * current_ratio * _final_drive * _efficiency / _wheel_radius
		# brake while already reversing and holding brake is handled above; brake on forward roll at low speed:
		if brake_input > 0.01 and forward_speed > 0.1 and forward_speed <= 0.8:
			brake_value = brake_input

	if nitro_active:
		nitro_charge = maxf(0.0, nitro_charge - _nitro_drain * delta)
		_nitro_seconds += delta
	else:
		nitro_charge = minf(1.0, nitro_charge + _nitro_recharge * delta)
	if nitro_active != was_boosting:
		nitro_changed.emit(nitro_active)

	engine_force = clampf(drive_force, -12000.0, 24000.0)
	var brake_scale := clampf(_mass / 1200.0, 0.5, 2.5)
	brake = maxf(brake_value, handbrake * 1.0) * BRAKE_SCALE * brake_scale

	# --- aero: drag + downforce ---
	var vel := linear_velocity
	var speed := vel.length()
	if speed > 0.5:
		var drag_force := 0.5 * AIR_DENSITY * _drag_coefficient * _frontal_area * speed
		apply_central_force(-vel.normalized() * drag_force * speed)
	var downforce := 0.5 * AIR_DENSITY * _downforce_coefficient * speed * speed
	apply_central_force(-global_transform.basis.y * downforce)

	# --- light-weight telemetry for SaveSystem (throttled) ---
	_stat_timer += delta
	if _stat_timer >= 1.0:
		var dist_km := speed_abs * _stat_timer / 1000.0
		_stat_timer = 0.0
		SaveSystem.record_stat("distance_km", dist_km)
		if speed_kph > float(SaveSystem.profile.get("stats", {}).get("top_speed_kph", 0.0)):
			SaveSystem.record_stat("top_speed_kph", speed_kph, "max")
		if _nitro_seconds > 0.0:
			SaveSystem.record_stat("nitro_seconds", _nitro_seconds)
			_nitro_seconds = 0.0


func _can_boost(speed_kph: float) -> bool:
	return nitro_charge > 0.02 and Input.is_action_pressed("nitro") \
		and throttle > 0.1 and speed_kph >= _nitro_min_speed_kph and gear > 0


func _start_shift(new_gear: int) -> void:
	var clamped := clampi(new_gear, 1, _max_gear)
	if clamped == gear:
		return
	gear = clamped
	_shift_timer = _shift_time
	gear_changed.emit(gear)


## Piecewise-linear interpolation of the JSON torque curve [[rpm, Nm], ...].
func _torque_at(rpm: float) -> float:
	if _torque_curve.is_empty():
		return 300.0
	var first: Array = _torque_curve[0]
	if rpm <= float(first[0]):
		return float(first[1])
	var last: Array = _torque_curve[_torque_curve.size() - 1]
	if rpm >= float(last[0]):
		return float(last[1])
	for i: int in range(_torque_curve.size() - 1):
		var a: Array = _torque_curve[i]
		var b: Array = _torque_curve[i + 1]
		if rpm >= float(a[0]) and rpm <= float(b[0]):
			var span := maxf(0.001, float(b[0]) - float(a[0]))
			var t := (rpm - float(a[0])) / span
			return lerpf(float(a[1]), float(b[1]), t)
	return float(last[1])


## Keeps the glTF wheel meshes on the same LOD level as the body (they live under the
## physics wheel nodes, so they are switched by distance instead of VisibilityRange).
func _process(_delta: float) -> void:
	_update_wheel_visuals()
	if _wheel_meshes.is_empty():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var dist := cam.global_position.distance_to(global_position)
	var level := 0
	if dist >= LOD_DISTANCE_FAR:
		level = 2
	elif dist >= LOD_DISTANCE_NEAR:
		level = 1
	if level == _wheel_lod_level:
		return
	_wheel_lod_level = level
	for corner: String in _wheel_meshes.keys():
		var list: Array = _wheel_meshes[corner]
		for i: int in range(list.size()):
			var mesh := list[i] as Node3D
			if mesh != null:
				mesh.visible = (i == level)


## Moves each visual wheel from the contact patch (where the engine puts the wheel node)
## up to the hub, keeping the wheel's steer/spin basis. The holder is a child of the body,
## so it inherits the chassis' interpolated transform instead of lagging a frame.
func _update_wheel_visuals() -> void:
	var inv_basis := global_transform.basis.inverse()
	for corner: String in _wheel_vis.keys():
		var wheel: VehicleWheel3D = wheels.get(corner) as VehicleWheel3D
		var vis: Node3D = _wheel_vis[corner] as Node3D
		if wheel == null or vis == null:
			continue
		var hub_local: Vector3
		if wheel.is_in_contact():
			var n := wheel.get_contact_normal()
			if n.length_squared() < 0.25:
				n = Vector3.UP
			n = n.normalized()
			hub_local = to_local(wheel.get_contact_point() + n * _wheel_radius)
		else:
			# Airborne: the engine parks the wheel node at hardPoint - rest_length.
			hub_local = wheel.transform.origin + inv_basis * global_transform.basis.y * _wheel_radius
		vis.transform = Transform3D(wheel.transform.basis, hub_local)


## Lowest point of each visual wheel in world Y (4 values in FL, FR, RL, RR order).
func get_wheel_bottom_ys() -> Array[float]:
	var out: Array[float] = []
	for corner: String in ["FL", "FR", "RL", "RR"]:
		var vis: Node3D = _wheel_vis.get(corner) as Node3D
		if vis == null:
			out.append(0.0)
			continue
		# The tyre is circular about the axle, so whatever the spin angle its lowest point
		# is one radius below the hub.
		out.append(vis.global_position.y - _wheel_radius)
	return out


## Height the body origin settles at when resting on its suspension (metres).
## Inverts the engine's suspension length: susp = a*(y + mount + r) - r = rest - sag.
func get_expected_rest_height() -> float:
	var a := (_rest_length + _wheel_radius) / (2.0 * _wheel_radius + _rest_length)
	return (_rest_length - _sag + _wheel_radius) / a - _wheel_mount_y - _wheel_radius


## Derived suspension summary for telemetry and smoke tests.
func get_suspension_summary() -> Dictionary:
	return {
		"rest_length": _rest_length, "sag": _sag, "travel": _travel, "mount_y": _wheel_mount_y,
		"stiffness": _spring_rate, "damping_compression": _damping_comp, "damping_relaxation": _damping_relax,
		"clearance": _collider_clearance, "expected_rest_y": get_expected_rest_height(),
	}


# --- read-only accessors used by HUD, camera, phone apps and tests ---

func get_speed_kph() -> float:
	return linear_velocity.length() * 3.6


func get_forward_speed_kph() -> float:
	return linear_velocity.dot(-global_transform.basis.z) * 3.6


func get_engine_rpm() -> float:
	return engine_rpm


func get_redline_rpm() -> float:
	return _redline_rpm


func get_idle_rpm() -> float:
	return _idle_rpm


func get_gear() -> int:
	return gear


func get_gear_count() -> int:
	return _max_gear


func get_nitro_fraction() -> float:
	return nitro_charge


func is_boosting() -> bool:
	return nitro_active


func get_spawn_offset_y() -> float:
	return _spawn_offset_y


func get_steering_wheel_node() -> Node3D:
	return steering_wheel


func get_camera_spec() -> Dictionary:
	return cam_spec


func get_car_name() -> String:
	return str(car_data.get("name", car_id))


# --- scene-tree helpers ---

func _find_child_prefix(root: Node, prefix: String) -> Node:
	if root == null:
		return null
	if root.name.begins_with(prefix):
		return root
	for child: Node in root.get_children():
		var found := _find_child_prefix(child, prefix)
		if found != null:
			return found
	return null


## Removes and returns the first node whose name starts with `prefix` and ends with
## `suffix` (glTF duplicate names may carry a `.001` style suffix before the corner).
func _take_child_matching(root: Node, prefix: String, suffix: String) -> Node3D:
	var node := _find_matching(root, prefix, suffix)
	if node != null and node.get_parent() != null:
		node.get_parent().remove_child(node)
	return node as Node3D


func _find_matching(node: Node, prefix: String, suffix: String) -> Node:
	for child: Node in node.get_children():
		var n := str(child.name)
		var base := n.split(".")[0]
		if base.begins_with(prefix) and base.ends_with(suffix):
			return child
		var found := _find_matching(child, prefix, suffix)
		if found != null:
			return found
	return null


func _geometry_descendants(root: Node) -> Array[Node]:
	var out: Array[Node] = []
	for child: Node in root.get_children():
		if child is GeometryInstance3D:
			out.append(child)
		out.append_array(_geometry_descendants(child))
	return out

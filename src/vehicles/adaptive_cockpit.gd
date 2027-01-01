class_name AdaptiveCockpit
extends Node3D
## Adaptive Modular Cockpit: a procedural first-person interior for cars whose glb has no
## Interior_Hi (for example the Polyy.AI imports). Everything is assembled from the module
## definitions in `data/cockpits/cockpits.json` — dashboard, instrument cluster, steering
## wheel, seats, pillars, roof liner and optional roll cage — so a new module or a new car
## assignment only needs a config edit.
##
## It also owns the glass swap used by BaseVehicle: in third person the exterior glass uses
## `Mat_Glass_Exterior`; in first person every surface using a Mat_Glass_Exterior* material
## is overridden with the darker `Mat_Glass_Interior` look so the exterior shell reads as
## tinted glass from inside the cabin.

const CONFIG_PATH := "res://data/cockpits/cockpits.json"
const GLASS_EXTERIOR_PREFIX := "Mat_Glass_Exterior"
const GLASS_INTERIOR_NAME := "Mat_Glass_Interior"

static var _config: Dictionary = {}
static var _config_loaded: bool = false
static var _glass_interior_mat: StandardMaterial3D

var module_id: String = ""
var _steering_wheel: Node3D
var _steer_ratio: float = 2.4


## Module id for a car: explicit assignment first, then car_class default, then default.
static func module_id_for(car_id: String, car_class: String) -> String:
	var cfg := get_config()
	var assignments: Dictionary = cfg.get("assignments", {})
	if assignments.has(car_id):
		return str(assignments[car_id])
	var by_class: Dictionary = cfg.get("class_defaults", {})
	if by_class.has(car_class):
		return str(by_class[car_class])
	return str(cfg.get("default_module", "cockpit_street_coupe"))


static func get_config() -> Dictionary:
	if _config_loaded:
		return _config
	_config_loaded = true
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CONFIG_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("AdaptiveCockpit: cannot parse %s" % CONFIG_PATH)
		return _config
	_config = parsed
	return _config


## Builds the cockpit for `car_id` / `car_class`. Returns false when no module is defined.
func setup(car_id: String, car_class: String) -> bool:
	module_id = module_id_for(car_id, car_class)
	var modules: Dictionary = get_config().get("modules", {})
	if not modules.has(module_id):
		push_warning("AdaptiveCockpit: module '%s' not found in %s" % [module_id, CONFIG_PATH])
		return false
	var mod: Dictionary = modules[module_id]
	_steer_ratio = float(mod.get("steer_ratio", 2.4))
	_build_cabin(mod)
	_build_dashboard(mod)
	_build_gauges(mod)
	_build_seats(mod)
	if bool(mod.get("roll_cage", false)):
		_build_roll_cage(mod)
	_build_wheel(mod)
	visible = false
	return true


func get_steering_wheel() -> Node3D:
	return _steering_wheel


func get_steer_ratio() -> float:
	return _steer_ratio


# ------------------------------------------------------------------ glass swap

## Overrides every Mat_Glass_Exterior* surface under `car_root` with the interior glass look
## when `interior` is true, and removes the override (exterior glass) when false.
static func set_glass_interior(car_root: Node, interior: bool) -> void:
	if car_root == null:
		return
	for node: Node in _descendants(car_root):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for surf: int in mi.mesh.get_surface_count():
			# Classify by the mesh's own surface material, never by the active material:
			# once the interior override is applied, the active material is Mat_Glass_Interior
			# and would no longer look like exterior glass when switching back.
			var base := mi.mesh.surface_get_material(surf)
			if base == null:
				base = mi.get_active_material(surf)
			if not _is_exterior_glass(base):
				continue
			mi.set_surface_override_material(surf, _interior_glass() if interior else null)


## Number of surfaces currently carrying the interior glass override (0 in third person).
static func glass_override_count(car_root: Node) -> int:
	var total := 0
	if car_root == null:
		return 0
	for node: Node in _descendants(car_root):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for surf: int in mi.mesh.get_surface_count():
			if mi.get_surface_override_material(surf) != null:
				total += 1
	return total


static func _is_exterior_glass(mat: Material) -> bool:
	if mat == null:
		return false
	if mat.resource_name.begins_with(GLASS_EXTERIOR_PREFIX):
		return true
	return mat.resource_path.get_file().begins_with(GLASS_EXTERIOR_PREFIX)


static func _interior_glass() -> StandardMaterial3D:
	if _glass_interior_mat != null:
		return _glass_interior_mat
	var m := StandardMaterial3D.new()
	m.resource_name = GLASS_INTERIOR_NAME
	# Dark tint with a soft sky sheen: from inside the cabin the exterior glass looks
	# like tinted glass instead of a clear window.
	m.albedo_color = Color(0.05, 0.07, 0.085, 0.82)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 0.08
	m.metallic = 0.25
	m.metallic_specular = 0.7
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glass_interior_mat = m
	return m


static func _descendants(root: Node) -> Array[Node]:
	var out: Array[Node] = []
	for child: Node in root.get_children():
		out.append(child)
		out.append_array(_descendants(child))
	return out


# ------------------------------------------------------------------ geometry

func _build_dashboard(mod: Dictionary) -> void:
	var dash: Dictionary = mod.get("dash", {})
	var width := float(dash.get("width", 1.46))
	var height := float(dash.get("height", 0.2))
	var top_y := float(dash.get("top_y", 0.9))
	var front_z := float(dash.get("front_z", -1.0))
	var back_z := float(dash.get("back_z", -0.5))
	var depth := absf(back_z - front_z)
	var mid_z := (front_z + back_z) * 0.5
	var dash_mat := _mat(_color(dash, "color", Color(0.06, 0.06, 0.065)), 0.86, 0.0)
	var trim_mat := _trim_material(mod)
	var accent_mat := _emissive(_color(mod, "accent_color", Color(0.9, 0.65, 0.2)), 1.1)

	_box(self, "DashBody", Vector3(width, height, depth), Vector3(0.0, top_y - height * 0.5, mid_z), dash_mat)
	_box(self, "DashTopPad", Vector3(width + 0.06, 0.03, depth + 0.04), Vector3(0.0, top_y + 0.005, mid_z), trim_mat)
	# Knee panel below the dash closes the gap toward the footwell.
	_box(self, "DashLower", Vector3(width * 0.94, 0.18, 0.10), Vector3(0.0, top_y - height - 0.07, back_z + 0.01), dash_mat)
	# Slim vents along the dashboard face; the ones behind the steering wheel are skipped.
	for i: int in 3:
		var vx := lerpf(-0.42, 0.42, float(i) / 2.0)
		if absf(vx - _driver_x(mod)) < 0.24:
			continue
		_box(self, "Vent_%d" % i, Vector3(0.16, 0.035, 0.02), Vector3(vx, top_y - height * 0.55, back_z + 0.012), trim_mat)
	# Thin accent strip across the passenger side.
	var strip_x := clampf(_driver_x(mod) + 0.72, 0.25, width * 0.5 - 0.2)
	_box(self, "AccentStrip", Vector3(width * 0.5 - strip_x - 0.05, 0.012, 0.012), Vector3((strip_x + width * 0.5) * 0.5 - 0.03, top_y - height * 0.34, back_z + 0.012), accent_mat)

	# Centre console running back between the seats.
	var console_mat := trim_mat if str(mod.get("trim_style", "")) == "carbon" else dash_mat
	var console_end_z := 0.95
	_box(self, "Console", Vector3(0.24, 0.34, console_end_z - back_z), Vector3(0.0, 0.36, (back_z + console_end_z) * 0.5), console_mat)
	_box(self, "ConsoleArmrest", Vector3(0.26, 0.05, 0.36), Vector3(0.0, 0.545, 0.36), trim_mat)
	_box(self, "GearLever", Vector3(0.035, 0.10, 0.035), Vector3(0.0, 0.60, 0.02), trim_mat)
	_box(self, "GearKnob", Vector3(0.05, 0.04, 0.05), Vector3(0.0, 0.665, 0.02), accent_mat)


func _build_gauges(mod: Dictionary) -> void:
	var g: Dictionary = mod.get("gauges", {})
	var dash: Dictionary = mod.get("dash", {})
	var cluster := Node3D.new()
	cluster.name = "CockpitGauges"
	cluster.position = Vector3(_driver_x(mod), float(g.get("y", 0.88)), float(g.get("z", -0.84)))
	cluster.rotation.x = -deg_to_rad(float(g.get("tilt_deg", 14.0)))
	add_child(cluster)

	var trim_mat := _trim_material(mod)
	var accent := _color(mod, "accent_color", Color(0.9, 0.65, 0.2))
	var face_mat := _emissive(Color(0.025, 0.03, 0.035), 0.0)
	face_mat.emission_enabled = true
	face_mat.emission = Color(0.02, 0.02, 0.025)
	var needle_mat := _emissive(accent, 1.4)
	var count := maxi(1, int(g.get("count", 2)))
	var dial_r := float(g.get("dial_radius", 0.055))
	var style := str(g.get("style", "analog"))
	var width := float(g.get("width", 0.38))
	var height := float(g.get("height", 0.10))

	if style == "digital":
		_box(cluster, "DigitalScreen", Vector3(width, height, 0.014), Vector3.ZERO, face_mat)
		# Readout bars: speed sweep (accent) plus two dim status lines.
		_box(cluster, "ReadoutMain", Vector3(width * 0.55, height * 0.20, 0.004), Vector3(-width * 0.15, height * 0.16, 0.012), needle_mat)
		var dim_mat := _emissive(accent.darkened(0.45), 0.7)
		_box(cluster, "ReadoutSubA", Vector3(width * 0.34, 0.008, 0.004), Vector3(-width * 0.25, -height * 0.08, 0.012), dim_mat)
		_box(cluster, "ReadoutSubB", Vector3(width * 0.24, 0.008, 0.004), Vector3(-width * 0.30, -height * 0.26, 0.012), dim_mat)
		_box(cluster, "ReadoutTacho", Vector3(width * 0.22, height * 0.42, 0.004), Vector3(width * 0.32, 0.0, 0.012), needle_mat)
	else:
		var spacing := dial_r * 2.0 + 0.02
		for i: int in count:
			var cx := (float(i) - float(count - 1) * 0.5) * spacing
			_cylinder(cluster, "Dial_%d" % i, dial_r, 0.012, Vector3(cx, 0.0, 0.0), Vector3(PI * 0.5, 0.0, 0.0), face_mat, 24)
			_ring(cluster, "DialRing_%d" % i, dial_r, 0.007, Vector3(cx, 0.0, 0.008), trim_mat)
			_cylinder(cluster, "DialCap_%d" % i, 0.012, 0.02, Vector3(cx, 0.0, 0.012), Vector3(PI * 0.5, 0.0, 0.0), trim_mat, 12)
			# Needle: thin blade pointing up-right from the dial centre.
			var needle := _box(cluster, "Needle_%d" % i, Vector3(0.006, dial_r * 0.82, 0.004), Vector3.ZERO, needle_mat)
			needle.position = Vector3(cx, dial_r * 0.30, 0.017)
			needle.rotation.z = deg_to_rad(-42.0 + float(i) * 38.0)
		# Small centre screen between the dials when the module asks for one.
		if bool(g.get("screen", false)):
			_box(cluster, "DialScreen", Vector3(dial_r * 0.9, dial_r * 0.55, 0.012), Vector3(0.0, -dial_r * 0.4, -0.002), face_mat)

	# Binnacle hood shading the cluster.
	var hood_w := (width if style == "digital" else float(count) * (dial_r * 2.0 + 0.02) - 0.02) + 0.12
	var hood := _box(self, "BinnacleHood", Vector3(hood_w, 0.035, 0.22), Vector3(_driver_x(mod), cluster.position.y + height * 0.5 + 0.05, cluster.position.z + 0.035), _mat(_color(dash, "color", Color(0.06, 0.06, 0.065)), 0.86, 0.0))
	hood.rotation.x = deg_to_rad(-6.0)

	if bool(g.get("screen", false)):
		var screen := Node3D.new()
		screen.name = "CentreScreen"
		screen.position = Vector3(0.02, float(dash.get("top_y", 0.9)) - 0.02, float(dash.get("back_z", -0.5)) + 0.03)
		screen.rotation.x = -deg_to_rad(22.0)
		add_child(screen)
		_box(screen, "ScreenBezel", Vector3(0.27, 0.13, 0.018), Vector3.ZERO, trim_mat)
		var screen_mat := _emissive(Color(0.03, 0.10, 0.12), 0.55)
		_box(screen, "ScreenGlass", Vector3(0.24, 0.10, 0.006), Vector3(0.0, 0.0, 0.010), screen_mat)


func _build_seats(mod: Dictionary) -> void:
	var s: Dictionary = mod.get("seat", {})
	var seat_mat := _mat(_color(s, "color", Color(0.09, 0.09, 0.1)), 0.95, 0.0)
	var trim_mat := _trim_material(mod)
	var back_z := float(s.get("back_z", 0.48))
	var cushion_y := float(s.get("cushion_y", 0.43))
	var back_y := float(s.get("back_y", 0.76))
	var xs: Array = s.get("x", [-0.34, 0.34])
	var bucket := bool(s.get("bucket", false))
	var headrest := bool(s.get("headrest", true))
	var seat_root := Node3D.new()
	seat_root.name = "CockpitSeats"
	add_child(seat_root)
	var lean := deg_to_rad(10.0)
	for idx: int in xs.size():
		var sx := float(xs[idx])
		_box(seat_root, "SeatCushion_%d" % idx, Vector3(0.48, 0.10, 0.50), Vector3(sx, cushion_y, back_z - 0.28), seat_mat)
		var back := _box(seat_root, "SeatBack_%d" % idx, Vector3(0.46, 0.62, 0.12), Vector3(sx, back_y, back_z), seat_mat)
		back.rotation.x = lean
		if bucket:
			for side: float in [-1.0, 1.0]:
				var bolster := _box(seat_root, "SeatBolster_%s_%d" % ["L" if side < 0.0 else "R", idx], Vector3(0.07, 0.50, 0.17), Vector3(sx + side * 0.235, back_y, back_z - 0.025), seat_mat)
				bolster.rotation.x = lean
		if headrest:
			_box(seat_root, "SeatHeadrest_%d" % idx, Vector3(0.24, 0.16, 0.10), Vector3(sx, back_y + 0.40, back_z + 0.075), trim_mat)


func _build_roll_cage(mod: Dictionary) -> void:
	var seat: Dictionary = mod.get("seat", {})
	var cage := Node3D.new()
	cage.name = "CockpitRollCage"
	add_child(cage)
	var mat := _mat(Color(0.16, 0.165, 0.17), 0.45, 0.65)
	var hoop_z := float(seat.get("back_z", 0.48)) + 0.46
	var base_y := float(seat.get("cushion_y", 0.42)) + 0.06
	var roof_y := float(mod.get("cabin", {}).get("roof_y", 1.24)) - 0.06
	var half := 0.50
	var t := 0.044
	_beam(cage, Vector3(-half, base_y, hoop_z), Vector3(-half + 0.03, roof_y, hoop_z), t, mat)
	_beam(cage, Vector3(half, base_y, hoop_z), Vector3(half - 0.03, roof_y, hoop_z), t, mat)
	_beam(cage, Vector3(-half + 0.03, roof_y, hoop_z), Vector3(half - 0.03, roof_y, hoop_z), t, mat)
	_beam(cage, Vector3(-half, base_y + 0.02, hoop_z), Vector3(half, base_y + 0.02, hoop_z), t, mat)
	_beam(cage, Vector3(-half + 0.03, roof_y, hoop_z), Vector3(half - 0.05, base_y + 0.05, hoop_z), t, mat)
	# Rear braces down into the trunk area.
	_beam(cage, Vector3(-half + 0.03, roof_y, hoop_z), Vector3(-half + 0.10, base_y + 0.10, hoop_z + 0.55), t, mat)
	_beam(cage, Vector3(half - 0.03, roof_y, hoop_z), Vector3(half - 0.10, base_y + 0.10, hoop_z + 0.55), t, mat)


func _build_wheel(mod: Dictionary) -> void:
	var w: Dictionary = mod.get("wheel", {})
	var hub := Vector3(_driver_x(mod), float(w.get("hub_y", 0.82)), float(w.get("hub_z", -0.42)))
	var tilt := float(w.get("tilt_deg", 22.0))
	var radius := float(w.get("radius", 0.17))
	var rim := float(w.get("rim", 0.027))
	var wheel_mat := _mat(_color(w, "color", Color(0.055, 0.055, 0.06)), 0.72, 0.05)
	var trim_mat := _trim_material(mod)
	var accent_mat := _emissive(_color(mod, "accent_color", Color(0.9, 0.65, 0.2)), 1.2)

	# SteeringWheel node: geometry lies in the XY plane with the spin axis on local Z, so
	# BaseVehicle's `_steering_wheel_base + Vector3(0, 0, steer)` spins it around its hub.
	# Negative X rotation tilts the plane back toward the driver.
	_steering_wheel = Node3D.new()
	_steering_wheel.name = "SteeringWheel"
	_steering_wheel.position = hub
	_steering_wheel.rotation = Vector3(-deg_to_rad(tilt), 0.0, 0.0)
	add_child(_steering_wheel)

	_ring(_steering_wheel, "WheelRim", radius, rim, Vector3.ZERO, wheel_mat, 32, 12)
	_cylinder(_steering_wheel, "WheelHub", 0.052, 0.06, Vector3(0.0, 0.0, 0.006), Vector3(PI * 0.5, 0.0, 0.0), trim_mat, 18)
	_ring(_steering_wheel, "WheelBadge", 0.030, 0.006, Vector3(0.0, 0.0, 0.040), accent_mat, 20, 8)

	var spoke_count := clampi(int(w.get("spokes", 3)), 2, 4)
	var flat_bottom := bool(w.get("flat_bottom", false))
	var angles: Array[float] = []
	if spoke_count == 2:
		angles = [0.0, 180.0]
	elif spoke_count == 3:
		angles = [0.0, 180.0, 270.0]
	else:
		angles = [0.0, 90.0, 180.0, 270.0]
	for i: int in angles.size():
		var ang := deg_to_rad(angles[i])
		var is_bottom := absf(angles[i] - 270.0) < 0.1
		var inner := 0.045
		var outer := radius - rim * 0.4
		if is_bottom and flat_bottom:
			outer = radius * 0.62
		var spoke_len := maxf(0.04, outer - inner)
		var spoke := _box(_steering_wheel, "WheelSpoke_%d" % i, Vector3(spoke_len, 0.034, 0.020), Vector3.ZERO, wheel_mat)
		var r_mid := inner + spoke_len * 0.5
		spoke.position = Vector3(cos(ang) * r_mid, sin(ang) * r_mid, 0.004)
		spoke.rotation.z = ang

	# Steering column from the hub back into the dashboard.
	var axis := Vector3(0.0, sin(deg_to_rad(tilt)), cos(deg_to_rad(tilt)))
	var col := _cylinder(self, "SteeringColumn", 0.036, 0.24, hub + axis * 0.14, Vector3.ZERO, trim_mat, 14)
	col.rotation = Vector3(PI * 0.5 - deg_to_rad(tilt), 0.0, 0.0)


func _build_cabin(mod: Dictionary) -> void:
	var c: Dictionary = mod.get("cabin", {})
	var dash: Dictionary = mod.get("dash", {})
	var roof_y := float(c.get("roof_y", 1.25))
	var roof_z := float(c.get("roof_z", -0.36))
	var end_z := float(c.get("end_z", 0.98))
	var x_bottom := float(c.get("pillar_x_bottom", 0.64))
	var x_top := float(c.get("pillar_x_top", 0.56))
	var from_z := float(c.get("pillar_from_z", -0.94))
	var thick := float(c.get("thickness", 0.06))
	var dash_top := float(dash.get("top_y", 0.9))
	var headliner := _mat(Color(0.105, 0.105, 0.115), 0.96, 0.0)
	var pillar_mat := _mat(Color(0.075, 0.075, 0.082), 0.9, 0.0)
	var trim_mat := _trim_material(mod)

	var cabin := Node3D.new()
	cabin.name = "Cabin"
	add_child(cabin)

	# Roof liner, windshield header and rear header.
	_box(cabin, "RoofLiner", Vector3(x_top * 2.0 + 0.10, 0.035, absf(end_z - roof_z)), Vector3(0.0, roof_y, (roof_z + end_z) * 0.5), headliner)
	_beam(cabin, Vector3(-x_top, roof_y, roof_z), Vector3(x_top, roof_y, roof_z), thick, pillar_mat)
	_beam(cabin, Vector3(-x_top, roof_y, end_z), Vector3(x_top, roof_y, end_z), thick, pillar_mat)
	# A-pillars from the dash corners up to the roof header.
	for side: float in [-1.0, 1.0]:
		_beam(cabin, Vector3(side * x_bottom, dash_top + 0.03, from_z), Vector3(side * x_top, roof_y, roof_z), thick, pillar_mat)
		# Beltline / door top rail behind the A-pillar keeps the side glass framed.
		_beam(cabin, Vector3(side * x_bottom, dash_top + 0.04, from_z), Vector3(side * (x_bottom - 0.03), dash_top + 0.05, end_z), thick * 0.8, pillar_mat)
		# B-pillar.
		_beam(cabin, Vector3(side * (x_bottom - 0.02), dash_top + 0.05, 0.62), Vector3(side * (x_top + 0.01), roof_y, 0.62), thick * 0.8, pillar_mat)

	if bool(c.get("mirror", true)):
		var mirror := Node3D.new()
		mirror.name = "RearViewMirror"
		mirror.position = Vector3(0.0, roof_y - 0.095, roof_z + 0.16)
		add_child(mirror)
		_box(mirror, "MirrorHousing", Vector3(0.21, 0.060, 0.030), Vector3.ZERO, trim_mat)
		var glass := _mat(Color(0.10, 0.13, 0.16), 0.08, 0.85)
		_box(mirror, "MirrorGlass", Vector3(0.19, 0.048, 0.006), Vector3(0.0, 0.0, 0.017), glass)
		_box(mirror, "MirrorStem", Vector3(0.03, 0.05, 0.03), Vector3(0.0, 0.045, -0.02), trim_mat)


# ------------------------------------------------------------------ small mesh helpers

func _driver_x(mod: Dictionary) -> float:
	var s: Dictionary = mod.get("seat", {})
	var xs: Array = s.get("x", [-0.34, 0.34])
	var first := float(xs[0]) if xs.size() > 0 else -0.34
	return float(mod.get("wheel", {}).get("hub_x", first))


func _color(d: Dictionary, key: String, fallback: Color) -> Color:
	var raw: Variant = d.get(key, null)
	if raw is Array and (raw as Array).size() >= 3:
		var arr: Array = raw
		return Color(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3]) if arr.size() > 3 else 1.0)
	return fallback


func _mat(albedo: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.roughness = roughness
	m.metallic = metallic
	return m


func _emissive(color: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color.darkened(0.35)
	m.roughness = 0.4
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m


func _trim_material(mod: Dictionary) -> StandardMaterial3D:
	var style := str(mod.get("trim_style", "alu"))
	var base := _color(mod, "trim_color", Color(0.4, 0.42, 0.44))
	match style:
		"chrome":
			return _mat(base, 0.14, 0.92)
		"carbon":
			var carbon := _mat(base.darkened(0.35), 0.42, 0.35)
			carbon.albedo_color = base.darkened(0.45)
			carbon.roughness = 0.38
			carbon.metallic = 0.3
			return carbon
		"alu":
			return _mat(base, 0.3, 0.78)
		_:
			return _mat(base, 0.5, 0.4)


func _finish(mi: MeshInstance3D, name_text: String, mat: Material) -> MeshInstance3D:
	mi.name = name_text
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _box(parent: Node3D, name_text: String, size: Vector3, pos: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_finish(mi, name_text, mat)
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _cylinder(parent: Node3D, name_text: String, radius: float, height: float, pos: Vector3, rot: Vector3, mat: Material, segments: int = 16) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_finish(mi, name_text, mat)
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


## Torus ring lying in the XY plane (spin axis on Z). `center_radius` is the ring centre
## line, `tube_radius` the tube thickness.
func _ring(parent: Node3D, name_text: String, center_radius: float, tube_radius: float, pos: Vector3, mat: Material, ring_segments: int = 28, tube_segments: int = 10) -> MeshInstance3D:
	var mesh := TorusMesh.new()
	mesh.inner_radius = maxf(0.001, center_radius - tube_radius)
	mesh.outer_radius = center_radius + tube_radius
	mesh.rings = ring_segments
	mesh.ring_segments = tube_segments
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_finish(mi, name_text, mat)
	# TorusMesh's hole axis is +Y; rotate it onto +Z so the ring lies in the XY plane.
	mi.position = pos
	mi.rotation = Vector3(PI * 0.5, 0.0, 0.0)
	parent.add_child(mi)
	return mi


## Square-section beam between two points (used for pillars, headers and roll cage tubes).
func _beam(parent: Node3D, p0: Vector3, p1: Vector3, thickness: float, mat: Material) -> MeshInstance3D:
	var d := p1 - p0
	var length := d.length()
	if length < 0.001:
		return null
	var mesh := BoxMesh.new()
	mesh.size = Vector3(thickness, thickness, length)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_finish(mi, "Beam", mat)
	var dir := d / length
	var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.97 else Vector3.RIGHT
	mi.transform = Transform3D(Basis.looking_at(dir, up), (p0 + p1) * 0.5)
	parent.add_child(mi)
	return mi

class_name WorldStreamer
extends Node3D
## Radius-based chunk streamer for the Seahill Cities open world.
##
## Every district in data/world/world_map.json is cut into a grid of square chunks
## (chunk_size_m, grid_cols x grid_rows). Each chunk is one lightweight node holding the
## placeholder ground mesh + collider and the road-slab pieces of the connector splines
## that fall inside it. Chunks load when their footprint, or any road piece assigned to
## them, comes within load_radius_m of the focus point, and unload beyond
## unload_radius_m (hysteresis). Only max_loads_per_update chunks are built per update so
## a frame never stalls on a Mali-G57 / mid-range Android phone, and the chunk budget
## stays small (one district is 16 chunks, a full connector crossing touches ~2 districts).
##
## When a district's real Seahill .glb exists (seahill.glb_path) it is instanced once at
## the district centre; until then the placeholder ground and road slabs are used, so the
## world is drivable immediately and no fake assets are needed.

signal chunk_loaded(chunk_id: String)
signal chunk_unloaded(chunk_id: String)
signal district_changed(district_id: String)

const GROUND_THICKNESS := 1.0
const ROAD_THICKNESS := 0.5
const ROAD_VISUAL_Y := 0.006
const GROUND_VISUAL_Y := -0.012
const ROAD_PIECE_MAX_M := 90.0
const PIECE_SLACK_M := 60.0

var world_map: WorldMap
## World height of the ocean plane (m). Road/ground tops are at y = 0.0, so the water sits
## below every road slab and connector and only becomes visible / reachable past the edges.
const WATER_Y := -1.75
const WATER_SIZE := 9000.0

var tracked: Node3D = null
var focus_position := Vector3.ZERO
var current_district_id: String = ""
## Optional mood handler (SkyController.apply_mood). When valid it receives
## (mood: Dictionary, district_id: String) instead of the built-in fallback below.
var mood_handler: Callable = Callable()
var water_mesh: MeshInstance3D = null

var _chunks: Dictionary = {}          # chunk id -> chunk record
var _chunk_order: Array[String] = []
var _loaded: Dictionary = {}          # chunk id -> Node3D
var _materials: Dictionary = {}       # colour/kind key -> StandardMaterial3D
var _environment: Environment
var _sky_material: ProceduralSkyMaterial
var _sun: DirectionalLight3D
var _stats := {"loads": 0, "unloads": 0, "peak_loaded": 0, "mood_changes": 0}
var _needs_initial_sync := true


func _ready() -> void:
	_build_water()


func setup(map: WorldMap) -> void:
	world_map = map
	_chunks.clear()
	_chunk_order.clear()
	_loaded.clear()
	_stats = {"loads": 0, "unloads": 0, "peak_loaded": 0, "mood_changes": 0}
	_build_chunk_table()
	if water_mesh == null:
		_build_water()


## Lightweight ocean plane surrounding every district and below all connectors. No collider
## and no invisible walls: the car simply falls past a road edge and hits the water test
## in open_world.gd. One unshaded-ish translucent plane keeps it cheap on mobile GPUs.
func _build_water() -> void:
	if water_mesh != null:
		return
	var plane := PlaneMesh.new()
	plane.size = Vector2(WATER_SIZE, WATER_SIZE)
	plane.subdivide_width = 1
	plane.subdivide_depth = 1
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.045, 0.14, 0.19, 0.9)
	mat.roughness = 0.12
	mat.metallic = 0.15
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	mat.disable_receive_shadows = true
	plane.material = mat
	water_mesh = MeshInstance3D.new()
	water_mesh.name = "Ocean"
	water_mesh.mesh = plane
	water_mesh.position = Vector3(100.0, WATER_Y, -50.0)
	water_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water_mesh.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(water_mesh)


func get_water_y() -> float:
	return WATER_Y


func set_mood_targets(env: Environment, sky_material: ProceduralSkyMaterial, sun: DirectionalLight3D) -> void:
	_environment = env
	_sky_material = sky_material
	_sun = sun


## Follows a node's global position every physics frame (set to the player car).
func follow(node: Node3D) -> void:
	tracked = node
	_needs_initial_sync = true


func _physics_process(_delta: float) -> void:
	if world_map == null:
		return
	if tracked != null and is_instance_valid(tracked):
		update_focus(tracked.global_position)


# --- chunk table ---------------------------------------------------------------------

func _build_chunk_table() -> void:
	for district_id: String in world_map.get_district_ids():
		var d: Dictionary = world_map.get_district(district_id)
		var st: Dictionary = world_map.get_streaming(district_id)
		var size := maxf(40.0, float(st.get("chunk_size_m", 160.0)))
		var cols := maxi(1, int(st.get("grid_cols", 4)))
		var rows := maxi(1, int(st.get("grid_rows", 4)))
		var off: Vector3 = world_map.get_world_offset(district_id)
		var ground := Color(str(d.get("ground", "#4f5a55")))
		for i: int in cols:
			for j: int in rows:
				var cx := off.x + (float(i) - float(cols - 1) * 0.5) * size
				var cz := off.z + (float(j) - float(rows - 1) * 0.5) * size
				var cid := "%s_%d_%d" % [district_id, i, j]
				_chunks[cid] = {
					"id": cid, "district": district_id,
					"center": Vector2(cx, cz), "size": size, "ground": ground,
					"load_radius": float(st.get("load_radius_m", 420.0)),
					"unload_radius": maxf(float(st.get("unload_radius_m", 560.0)), float(st.get("load_radius_m", 420.0)) + 1.0),
					"max_loads": maxi(1, int(st.get("max_loads_per_update", 2))),
					"pieces": [] as Array, "piece_centers": PackedVector2Array(),
				}
				_chunk_order.append(cid)
	_assign_road_pieces()


func _assign_road_pieces() -> void:
	for connector: Variant in world_map.get_connectors():
		if typeof(connector) != TYPE_DICTIONARY:
			continue
		var c: Dictionary = connector as Dictionary
		var pts: Array = c.get("points", [])
		var kind := str(c.get("kind", "urban"))
		var width := float(c.get("width_m", 8.0))
		for i: int in range(pts.size() - 1):
			var a := Vector2(float((pts[i] as Array)[0]), float((pts[i] as Array)[1]))
			var b := Vector2(float((pts[i + 1] as Array)[0]), float((pts[i + 1] as Array)[1]))
			var seg := b - a
			if seg.length() < 0.5:
				continue
			var count := maxi(1, int(ceil(seg.length() / ROAD_PIECE_MAX_M)))
			for k: int in count:
				var p0 := a + seg * (float(k) / float(count))
				var p1 := a + seg * (float(k + 1) / float(count))
				var mid := (p0 + p1) * 0.5
				var dir := p1 - p0
				var cid := _nearest_chunk_id(mid)
				var chunk: Dictionary = _chunks[cid]
				(chunk["pieces"] as Array).append({
					"center": Vector3(mid.x, 0.0, mid.y),
					"basis": Basis(Vector3.UP, atan2(dir.x, dir.y)),
					"size": Vector2(width + 0.8, dir.length() + 0.6),
					"kind": kind,
				})
				var pc: PackedVector2Array = chunk["piece_centers"]
				pc.append(mid)
				chunk["piece_centers"] = pc


func _nearest_chunk_id(pos: Vector2) -> String:
	var best := ""
	var best_d := INF
	for cid: String in _chunk_order:
		var c := Vector2(_chunks[cid]["center"])
		var d := c.distance_squared_to(pos)
		if d < best_d:
			best_d = d
			best = cid
	return best


## Shortest distance from the focus to this chunk: its footprint centre or any road piece
## assigned to it (so connector slabs stay alive while driving between districts).
func _chunk_distance(chunk: Dictionary, x: float, z: float) -> float:
	var c: Vector2 = chunk["center"]
	var best := Vector2(x - c.x, z - c.y).length()
	var pcs: PackedVector2Array = chunk["piece_centers"]
	for p: Vector2 in pcs:
		var d := Vector2(x - p.x, z - p.y).length()
		if d < best:
			best = d
	return best


# --- focus update --------------------------------------------------------------------

## One streaming step: unload far chunks, then load at most max_loads_per_update chunks.
## Returns the number of chunks loaded in this call.
func update_focus(pos: Vector3) -> int:
	if world_map == null:
		return 0
	focus_position = pos
	_unload_far(pos)
	var loaded_now := _load_step(pos)
	_update_district(pos)
	return loaded_now


## Repeats update_focus until nothing more can be loaded around pos (used by tests/tools
## and after a teleport). Returns the loaded chunk count.
func settle(pos: Vector3) -> int:
	if world_map == null:
		return 0
	focus_position = pos
	_unload_far(pos)
	var guard := 0
	while guard < 512:
		guard += 1
		if _load_step(pos) == 0:
			break
	_update_district(pos)
	return _loaded.size()


func force_unload_all() -> void:
	for cid: String in _loaded.keys():
		_free_chunk(cid)


func _unload_far(pos: Vector3) -> void:
	var x := pos.x
	var z := pos.z
	for cid: String in _loaded.keys():
		var chunk: Dictionary = _chunks[cid]
		if _chunk_distance(chunk, x, z) > float(chunk["unload_radius"]):
			_free_chunk(cid)


func _load_step(pos: Vector3) -> int:
	var x := pos.x
	var z := pos.z
	var candidates: Array = []   # [distance, chunk id]
	for cid: String in _chunk_order:
		if _loaded.has(cid):
			continue
		var chunk: Dictionary = _chunks[cid]
		var d := _chunk_distance(chunk, x, z)
		if d <= float(chunk["load_radius"]) + PIECE_SLACK_M:
			candidates.append([d, cid])
	if candidates.is_empty():
		return 0
	candidates.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var budget := int((_chunks[str(candidates[0][1])] as Dictionary)["max_loads"])
	var loaded_now := 0
	for entry: Array in candidates:
		if loaded_now >= budget:
			break
		var cid := str(entry[1])
		if _loaded.has(cid):
			continue
		_load_chunk(cid)
		loaded_now += 1
	return loaded_now


func _update_district(pos: Vector3) -> void:
	var id: String = world_map.nearest_district(pos)
	if not _needs_initial_sync and id == current_district_id:
		return
	_needs_initial_sync = false
	current_district_id = id
	if id != "":
		_apply_mood(world_map.get_mood(id), id)
		_stats["mood_changes"] = int(_stats["mood_changes"]) + 1
		district_changed.emit(id)


# --- chunk build / free --------------------------------------------------------------

func _load_chunk(cid: String) -> void:
	var chunk: Dictionary = _chunks[cid]
	var node := _build_chunk(chunk)
	_loaded[cid] = node
	add_child(node)
	_stats["loads"] = int(_stats["loads"]) + 1
	_stats["peak_loaded"] = maxi(int(_stats["peak_loaded"]), _loaded.size())
	chunk_loaded.emit(cid)


func _free_chunk(cid: String) -> void:
	var node: Node3D = _loaded.get(cid) as Node3D
	_loaded.erase(cid)
	if node != null and is_instance_valid(node):
		remove_child(node)
		node.queue_free()
	_stats["unloads"] = int(_stats["unloads"]) + 1
	chunk_unloaded.emit(cid)


func _build_chunk(chunk: Dictionary) -> Node3D:
	var c: Vector2 = chunk["center"]
	var size := float(chunk["size"])
	var node := Node3D.new()
	node.name = "Chunk_" + str(chunk["id"])

	# Ground: visual plane just under the driving plane + a box collider whose top is y = 0.
	var ground_mesh := MeshInstance3D.new()
	ground_mesh.name = "GroundMesh"
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	ground_mesh.mesh = plane
	ground_mesh.material_override = _ground_material(chunk["ground"], str(chunk["district"]))
	ground_mesh.position = Vector3(c.x, GROUND_VISUAL_Y, c.y)
	node.add_child(ground_mesh)

	var ground_body := StaticBody3D.new()
	ground_body.name = "GroundBody"
	ground_body.position = Vector3(c.x, 0.0, c.y)
	var ground_shape := CollisionShape3D.new()
	var ground_box := BoxShape3D.new()
	ground_box.size = Vector3(size, GROUND_THICKNESS, size)
	ground_shape.shape = ground_box
	ground_shape.position = Vector3(0.0, -GROUND_THICKNESS * 0.5, 0.0)
	ground_body.add_child(ground_shape)
	node.add_child(ground_body)

	# Road slabs from the connector splines. Collider top is also y = 0, the visual slab
	# sits a few millimetres above it.
	for piece_v: Variant in chunk["pieces"]:
		var piece: Dictionary = piece_v as Dictionary
		var road_body := StaticBody3D.new()
		road_body.name = "RoadSlab"
		var psize: Vector2 = piece["size"]
		road_body.transform = Transform3D(piece["basis"] as Basis, piece["center"] as Vector3)
		var road_shape := CollisionShape3D.new()
		var road_box := BoxShape3D.new()
		road_box.size = Vector3(psize.x, ROAD_THICKNESS, psize.y)
		road_shape.shape = road_box
		road_shape.position = Vector3(0.0, -ROAD_THICKNESS * 0.5, 0.0)
		road_body.add_child(road_shape)
		var road_mesh := MeshInstance3D.new()
		var road_plane := PlaneMesh.new()
		road_plane.size = psize
		road_mesh.mesh = road_plane
		road_mesh.material_override = _road_material(str(piece["kind"]))
		road_mesh.position = Vector3(0.0, ROAD_VISUAL_Y, 0.0)
		road_body.add_child(road_mesh)
		node.add_child(road_body)
	return node


func _ground_material(color: Color, district: String) -> StandardMaterial3D:
	var key := "ground_%s" % district
	if _materials.has(key):
		return _materials[key] as StandardMaterial3D
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 1.0
	_materials[key] = mat
	return mat


func _road_material(kind: String) -> StandardMaterial3D:
	var key := "road_%s" % kind
	if _materials.has(key):
		return _materials[key] as StandardMaterial3D
	# Muted asphalt, slightly lighter for highways, warmer for old-town lanes.
	var colors := {
		"highway": Color(0.14, 0.145, 0.155),
		"corniche": Color(0.17, 0.17, 0.165),
		"urban": Color(0.13, 0.125, 0.12),
		"touge": Color(0.125, 0.13, 0.14),
	}
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colors.get(kind, Color(0.13, 0.13, 0.13))
	mat.roughness = 0.93
	_materials[key] = mat
	return mat


# --- mood (sky + sun + fog per district) ---------------------------------------------

func _apply_mood(mood: Dictionary, district_id := "") -> void:
	if mood.is_empty():
		return
	if mood_handler.is_valid():
		# SkyController owns sky preset selection (Godot Skies or procedural fallback),
		# fog/shadows toggles and the sun; the fallback below is only used without it.
		mood_handler.call(mood, district_id)
		return
	var top := Color(str(mood.get("sky_top", "#3f6ea8")))
	var horizon := Color(str(mood.get("sky_horizon", "#c8dceb")))
	var ground_horizon := Color(str(mood.get("ground_horizon", "#6f7f86")))
	if _sky_material != null:
		_sky_material.sky_top_color = top
		_sky_material.sky_horizon_color = horizon
		_sky_material.ground_horizon_color = ground_horizon
		_sky_material.ground_bottom_color = ground_horizon.darkened(0.45)
	if _environment != null:
		_environment.ambient_light_energy = float(mood.get("ambient_energy", 0.6))
		_environment.fog_enabled = true
		_environment.fog_light_color = Color(str(mood.get("fog_color", "#cfe2ee")))
		_environment.fog_density = float(mood.get("fog_density", 0.0008))
		_environment.fog_sky_affect = 0.35
	if _sun != null:
		var elev := float(mood.get("sun_elevation_deg", 45.0))
		var azim := float(mood.get("sun_azimuth_deg", -35.0))
		_sun.rotation_degrees = Vector3(-elev, azim, 0.0)
		_sun.light_energy = float(mood.get("sun_energy", 1.2))
		_sun.visible = elev > -6.0


# --- queries -------------------------------------------------------------------------

func get_current_mood() -> Dictionary:
	return world_map.get_mood(current_district_id) if world_map != null else {}


func get_loaded_chunk_ids() -> Array[String]:
	var out: Array[String] = []
	for cid: String in _loaded.keys():
		out.append(cid)
	out.sort()
	return out


func get_loaded_count() -> int:
	return _loaded.size()


func get_loaded_by_district() -> Dictionary:
	var out: Dictionary = {}
	for cid: String in _loaded.keys():
		var d := str((_chunks[cid] as Dictionary)["district"])
		out[d] = int(out.get(d, 0)) + 1
	return out


func get_total_chunks() -> int:
	return _chunk_order.size()


func get_peak_loaded() -> int:
	return int(_stats["peak_loaded"])


func get_stats() -> Dictionary:
	return {
		"loaded_now": _loaded.size(),
		"peak_loaded": int(_stats["peak_loaded"]),
		"loads": int(_stats["loads"]),
		"unloads": int(_stats["unloads"]),
		"total_chunks": _chunk_order.size(),
		"mood_changes": int(_stats["mood_changes"]),
		"district": current_district_id,
		"loaded_by_district": get_loaded_by_district(),
	}

class_name WorldMap
extends RefCounted
## Data-driven access to data/world/world_map.json: districts, moods, streaming radii,
## connector splines and an A* road-node graph for GPS routing between districts.
## Nothing about a specific district is hardcoded here; add a block to the JSON (see
## future_expansion.slots for the 4 planned towns/camps) and it is routed and streamed.

const DEFAULT_PATH := "res://data/world/world_map.json"

var map_path: String = ""
var data: Dictionary = {}
var district_ids: Array[String] = []
var _districts: Dictionary = {}      # id -> district dictionary
var _order_index: Dictionary = {}    # id -> index in district_ids
var _connectors: Array = []
var _future_slots: Array = []
var _astar := AStar2D.new()
var _point_ids: Dictionary = {}      # quantised Vector2 key -> AStar2D id
var _edge_kinds: Dictionary = {}     # "a:b" (sorted ids) -> connector kind
var _kind_speed: Dictionary = {}     # kind -> km/h
var _default_speed := 70.0
var _snap_radius := 60.0
var _problems: Array[String] = []


## Loads and validates the map. Returns true when at least one usable district was found;
## validation problems stay available via get_problems().
func load_map(path: String = DEFAULT_PATH) -> bool:
	map_path = path
	data = {}
	district_ids.clear()
	_districts.clear()
	_order_index.clear()
	_connectors.clear()
	_future_slots.clear()
	_problems.clear()
	_astar.clear()
	_point_ids.clear()
	_edge_kinds.clear()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		_problems.append("cannot parse %s" % path)
		return false
	data = parsed
	var gps: Dictionary = data.get("gps", {})
	_default_speed = maxf(10.0, float(gps.get("default_speed_kmh", 70.0)))
	_snap_radius = maxf(1.0, float(gps.get("snap_radius_m", 60.0)))
	_kind_speed = gps.get("kind_speed_kmh", {})
	var default_streaming: Dictionary = data.get("default_streaming", {})
	for entry: Variant in data.get("districts", []):
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = _with_streaming_defaults(entry as Dictionary, default_streaming)
		var id := str(d.get("id", ""))
		if id == "" or _districts.has(id):
			_problems.append("district with missing or duplicate id: '%s'" % id)
			continue
		for field: String in ["name", "world_offset", "mood", "streaming"]:
			if not d.has(field):
				_problems.append("district %s is missing '%s'" % [id, field])
		_districts[id] = d
		_order_index[id] = district_ids.size()
		district_ids.append(id)
	var expansion: Dictionary = data.get("future_expansion", {})
	for slot: Variant in expansion.get("slots", []):
		if typeof(slot) == TYPE_DICTIONARY:
			_future_slots.append(_with_streaming_defaults(slot as Dictionary, default_streaming))
	for c: Variant in data.get("connectors", []):
		if typeof(c) != TYPE_DICTIONARY:
			continue
		var connector: Dictionary = c as Dictionary
		var a := str(connector.get("from", ""))
		var b := str(connector.get("to", ""))
		var pts: Array = connector.get("points", [])
		if not _districts.has(a) or not _districts.has(b):
			_problems.append("connector %s references unknown district" % str(connector.get("id", "?")))
			continue
		if pts.size() < 2:
			_problems.append("connector %s needs at least 2 points" % str(connector.get("id", "?")))
			continue
		_connectors.append(connector)
	_build_graph()
	return not district_ids.is_empty()


func _with_streaming_defaults(entry: Dictionary, defaults: Dictionary) -> Dictionary:
	var out: Dictionary = entry.duplicate(true)
	var streaming: Dictionary = (defaults as Dictionary).duplicate(true)
	streaming.merge(entry.get("streaming", {}), true)
	out["streaming"] = streaming
	if out.has("id") and not out.has("name"):
		out["name"] = str(out["id"]).capitalize()
	return out


func get_problems() -> Array[String]:
	return _problems


func get_district_ids() -> Array[String]:
	return district_ids.duplicate()


func get_district(id: String) -> Dictionary:
	return _districts.get(id, {})


func get_districts() -> Array:
	var out: Array = []
	for id: String in district_ids:
		out.append(_districts[id])
	return out


func get_connectors() -> Array:
	return _connectors


func get_future_slots() -> Array:
	return _future_slots


func get_attribution() -> Dictionary:
	return data.get("attribution", {})


func get_world_offset(id: String) -> Vector3:
	var d: Dictionary = get_district(id)
	if d.is_empty():
		return Vector3.ZERO
	var off: Array = d.get("world_offset", [0.0, 0.0])
	return Vector3(float(off[0]), 0.0, float(off[1]))


func get_spawn_position(id: String) -> Vector3:
	var d: Dictionary = get_district(id)
	if d.is_empty():
		return Vector3.ZERO
	var sp: Array = d.get("spawn_offset", d.get("world_offset", [0.0, 0.0]))
	return Vector3(float(sp[0]), 0.0, float(sp[1]))


func get_mood(id: String) -> Dictionary:
	return get_district(id).get("mood", {})


func get_streaming(id: String) -> Dictionary:
	return get_district(id).get("streaming", {})


func get_seahill(id: String) -> Dictionary:
	return get_district(id).get("seahill", {})


func get_default_speed_for(kind: String) -> float:
	return float(_kind_speed.get(kind, _default_speed))


## Id of the district whose centre is closest to a world position (X/Z only).
func nearest_district(pos: Vector3) -> String:
	var best := ""
	var best_d := INF
	for id: String in district_ids:
		var off := get_world_offset(id)
		var d := Vector2(pos.x - off.x, pos.z - off.z).length()
		if d < best_d:
			best_d = d
			best = id
	return best


## True when the position is inside the streamed footprint of any district.
func is_inside_world(pos: Vector3) -> bool:
	return not nearest_district(pos).is_empty()


func district_snapped_to(pos: Vector3) -> String:
	# Prefer a district whose centre is within the GPS snap radius; otherwise nearest.
	for id: String in district_ids:
		if pos.distance_to(get_world_offset(id)) <= _snap_radius:
			return id
	return nearest_district(pos)


# --- A* road-node graph -------------------------------------------------------------

func _quant(p: Vector2) -> Vector2i:
	return Vector2i(roundi(p.x * 2.0), roundi(p.y * 2.0))


func _point_id(p: Vector2) -> int:
	var key := _quant(p)
	if _point_ids.has(key):
		return int(_point_ids[key])
	var id := _astar.get_point_count()
	_astar.add_point(id, p)
	_point_ids[key] = id
	return id


func _build_graph() -> void:
	# One node per district centre, plus every connector waypoint. Consecutive waypoints
	# become bidirectional edges tagged with the connector kind for GPS ETA estimates.
	for id: String in district_ids:
		_point_id(Vector2(get_world_offset(id).x, get_world_offset(id).z))
	for connector: Dictionary in _connectors:
		var pts: Array = connector.get("points", [])
		var kind := str(connector.get("kind", "urban"))
		for i: int in range(pts.size() - 1):
			var a: Array = pts[i]
			var b: Array = pts[i + 1]
			var pa := Vector2(float(a[0]), float(a[1]))
			var pb := Vector2(float(b[0]), float(b[1]))
			var ia := _point_id(pa)
			var ib := _point_id(pb)
			if ia == ib:
				continue
			var weight := pa.distance_to(pb)
			if not _astar.are_points_connected(ia, ib):
				_astar.connect_points(ia, ib, true)
			_astar.set_point_weight_scale(ia, 1.0)
			var key := "%d:%d" % [mini(ia, ib), maxi(ia, ib)]
			if not _edge_kinds.has(key):
				_edge_kinds[key] = kind


## Shortest road route between two districts. Returns:
## { ok, points: PackedVector3Array (world, y=0), distance_m, eta_s, via: Array[String] }
func find_route(from_id: String, to_id: String) -> Dictionary:
	var result := {"ok": false, "points": PackedVector3Array(), "distance_m": 0.0, "eta_s": 0.0, "via": [] as Array[String]}
	if not _districts.has(from_id) or not _districts.has(to_id):
		return result
	var a_off := get_world_offset(from_id)
	var b_off := get_world_offset(to_id)
	var ia := _point_id(Vector2(a_off.x, a_off.z))
	var ib := _point_id(Vector2(b_off.x, b_off.z))
	if not _astar.has_point(ia) or not _astar.has_point(ib):
		return result
	var ids := _astar.get_id_path(ia, ib)
	if ids.is_empty():
		return result
	var points := PackedVector3Array()
	var total_m := 0.0
	var eta := 0.0
	for i: int in range(ids.size()):
		var p := _astar.get_point_position(ids[i])
		points.append(Vector3(p.x, 0.0, p.y))
		if i > 0:
			var prev := _astar.get_point_position(ids[i - 1])
			var seg := prev.distance_to(p)
			total_m += seg
			var key := "%d:%d" % [mini(ids[i - 1], ids[i]), maxi(ids[i - 1], ids[i])]
			var kind := str(_edge_kinds.get(key, "urban"))
			eta += seg / maxf(1.0, get_default_speed_for(kind) / 3.6)
	var via: Array[String] = [from_id]
	for id: String in district_ids:
		if id == from_id or id == to_id:
			continue
		for i: int in range(1, points.size() - 1):
			if points[i].distance_to(get_world_offset(id)) <= _snap_radius:
				via.append(id)
				break
	if to_id != from_id:
		via.append(to_id)
	result["ok"] = true
	result["points"] = points
	result["distance_m"] = total_m
	result["eta_s"] = eta
	result["via"] = via
	return result


## Closest point on any road connector polyline to `pos` (X/Z only). Used by the
## "RESET TO ROAD" recovery: the car is placed at `position` (y = 0 road surface) facing
## `direction` (aligned with the connector, flipped to agree with `prefer_dir` when given).
## Returns { ok, position: Vector3, direction: Vector3, kind: String, connector: String, distance_m }.
func nearest_road_point(pos: Vector3, prefer_dir: Vector3 = Vector3.ZERO) -> Dictionary:
	var out := {"ok": false, "position": Vector3.ZERO, "direction": Vector3.FORWARD, "kind": "", "connector": "", "distance_m": 0.0}
	var p2 := Vector2(pos.x, pos.z)
	var best_d := INF
	for connector: Dictionary in _connectors:
		var pts: Array = connector.get("points", [])
		var kind := str(connector.get("kind", "urban"))
		var cid := str(connector.get("id", ""))
		for i: int in range(pts.size() - 1):
			var a: Array = pts[i]
			var b: Array = pts[i + 1]
			var pa := Vector2(float(a[0]), float(a[1]))
			var pb := Vector2(float(b[0]), float(b[1]))
			var seg := pb - pa
			var len_sq := seg.length_squared()
			if len_sq < 0.0001:
				continue
			var t := clampf((p2 - pa).dot(seg) / len_sq, 0.0, 1.0)
			var q := pa + seg * t
			var d := p2.distance_to(q)
			if d < best_d:
				best_d = d
				var dir2 := seg.normalized()
				var dir3 := Vector3(dir2.x, 0.0, dir2.y)
				if prefer_dir.length_squared() > 0.0001:
					var flat := Vector3(prefer_dir.x, 0.0, prefer_dir.z)
					if flat.length_squared() > 0.0001 and dir3.dot(flat) < 0.0:
						dir3 = -dir3
				out["ok"] = true
				out["position"] = Vector3(q.x, 0.0, q.y)
				out["direction"] = dir3.normalized()
				out["kind"] = kind
				out["connector"] = cid
				out["distance_m"] = d
	if not bool(out["ok"]):
		# No connectors at all: fall back to the nearest district centre and its road yaw.
		var did := nearest_district(pos)
		if did != "":
			var off := get_world_offset(did)
			out["ok"] = true
			out["position"] = Vector3(off.x, 0.0, off.z)
			out["direction"] = Vector3.FORWARD
			out["kind"] = "district"
			out["connector"] = did
			out["distance_m"] = Vector2(pos.x - off.x, pos.z - off.z).length()
	return out


## Distance from a world position to the closest point of a route (for GPS arrival checks).
func distance_to_route(pos: Vector3, points: PackedVector3Array) -> float:
	var best := INF
	var p2 := Vector2(pos.x, pos.z)
	for i: int in range(points.size() - 1):
		var a := Vector2(points[i].x, points[i].z)
		var b := Vector2(points[i + 1].x, points[i + 1].z)
		var seg := b - a
		var t := clampf((p2 - a).dot(seg) / maxf(0.001, seg.length_squared()), 0.0, 1.0)
		best = minf(best, p2.distance_to(a + seg * t))
	return best if best < INF else 0.0

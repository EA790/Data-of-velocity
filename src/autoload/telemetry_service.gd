extends Node
## TelemetryService — live performance footer data for Desktop and Android.
##
## Samples every `sample_interval` seconds and emits `sample_updated`.
##   fps / frame_ms / cpu_ms  — from the engine (Performance monitors)
##   cpu_percent              — /proc/stat delta (Linux + Android), 0 if unreadable
##   ram_mb / ram_total_mb    — process static memory and device physical memory
##   vram_mb                  — RENDER_VIDEO_MEM_USED (textures + buffers)
##   gpu_percent              — ESTIMATED from frame time minus CPU time; desktop
##                              Linux/Android expose no per-app GPU counter to Godot
##   draw_calls / primitives  — renderer counters for the last frame

signal sample_updated(sample: Dictionary)

const SAMPLE_INTERVAL := 0.25

var _sample: Dictionary = {}
var _accum := 0.0
var _fps_window: PackedFloat32Array = PackedFloat32Array()
var _last_proc: PackedInt64Array = PackedInt64Array()
var _proc_stat_readable := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_proc_stat_readable = FileAccess.file_exists("/proc/stat")
	_read_proc_stat()
	_refresh()


func _process(delta: float) -> void:
	_fps_window.append(1.0 / maxf(delta, 0.0001))
	if _fps_window.size() > 32:
		_fps_window.remove_at(0)
	_accum += delta
	if _accum >= SAMPLE_INTERVAL:
		_accum = 0.0
		_refresh()
		sample_updated.emit(_sample)


func get_sample() -> Dictionary:
	return _sample


func _refresh() -> void:
	var fps := Engine.get_frames_per_second()
	var frame_ms := 1000.0 / maxf(fps, 1.0) if fps > 0.0 else 0.0
	var cpu_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0 \
		+ Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0

	var mem: Dictionary = OS.get_memory_info()
	var ram_mb := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var ram_total_mb := float(mem.get("physical", 0)) / 1048576.0

	var vram_mb := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0

	# GPU estimate: the slice of frame time not spent on the CPU thread.
	var gpu_est := 0.0
	if frame_ms > 0.01:
		gpu_est = clampf((frame_ms - cpu_ms) / frame_ms * 100.0, 0.0, 100.0)

	var cpu_percent := _cpu_percent()

	var fps_min := fps
	var fps_avg := fps
	if _fps_window.size() > 0:
		fps_avg = 0.0
		for v: float in _fps_window:
			fps_avg += v
			fps_min = minf(fps_min, v)
		fps_avg /= float(_fps_window.size())

	_sample = {
		"fps": fps,
		"fps_avg": fps_avg,
		"fps_min": fps_min,
		"frame_ms": frame_ms,
		"cpu_ms": cpu_ms,
		"cpu_percent": cpu_percent,
		"ram_mb": ram_mb,
		"ram_total_mb": ram_total_mb,
		"vram_mb": vram_mb,
		"gpu_percent": gpu_est,
		"gpu_estimated": true,
		"draw_calls": int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		"primitives": int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"platform": PlatformCapabilities.get_platform_name(),
	}


func _cpu_percent() -> float:
	if not _proc_stat_readable:
		return 0.0
	var now: PackedInt64Array = _read_proc_stat()
	if now.size() < 5 or _last_proc.size() < 5:
		return 0.0
	var total_delta := 0
	var idle_delta := 0
	for i: int in range(now.size()):
		total_delta += int(now[i] - _last_proc[i])
		if i == 3 or i == 4:  # idle + iowait
			idle_delta += int(now[i] - _last_proc[i])
	_last_proc = now
	if total_delta <= 0:
		return 0.0
	return clampf(float(total_delta - idle_delta) / float(total_delta) * 100.0, 0.0, 100.0)


## Reads the aggregate "cpu" line of /proc/stat as [user, nice, system, idle, iowait, ...].
func _read_proc_stat() -> PackedInt64Array:
	var out := PackedInt64Array()
	if not _proc_stat_readable:
		return out
	var f := FileAccess.open("/proc/stat", FileAccess.READ)
	if f == null:
		return out
	var line := f.get_line()
	f.close()
	var parts := line.split(" ", false)
	# parts[0] == "cpu"; keep user..iowait (at least 5 values)
	for i: int in range(1, mini(parts.size(), 7)):
		out.append(int(parts[i]))
	return out


## Formatted one-line footer, e.g. "FPS 60 · CPU 18% · RAM 412/7800 MB · GPU≈41% · VRAM 240 MB".
func footer_text() -> String:
	if _sample.is_empty():
		return ""
	return "FPS %d · CPU %d%% · RAM %.0f/%.0f MB · GPU≈%d%% · VRAM %.0f MB" % [
		int(_sample["fps"]), int(round(float(_sample["cpu_percent"]))),
		float(_sample["ram_mb"]), float(_sample["ram_total_mb"]),
		int(round(float(_sample["gpu_percent"]))), float(_sample["vram_mb"]),
	]

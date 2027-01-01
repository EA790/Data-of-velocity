class_name FpsMonitorOverlay
extends Control
## Draws the FPS monitor panel (Off / Simple / Advanced / Detailed).
## Owned by the FpsMonitor autoload; drawn in the top-right corner.

const PADDING := 10.0
const MARGIN := 14.0
const LINE_H := 17.0
const PANEL_W := 232.0
const GRAPH_H := 34.0

const COL_BG := Color(0.055, 0.062, 0.075, 0.82)
const COL_BORDER := Color(0.30, 0.33, 0.37, 0.9)
const COL_TEXT := Color(0.90, 0.90, 0.88, 1.0)
const COL_DIM := Color(0.62, 0.66, 0.70, 1.0)
const COL_GOOD := Color(0.62, 0.80, 0.58, 1.0)
const COL_WARN := Color(0.85, 0.72, 0.42, 1.0)
const COL_BAD := Color(0.82, 0.45, 0.40, 1.0)
const COL_ACCENT := Color(0.839, 0.698, 0.431, 1.0)  # #D6B26E

var mode: int = 0
var sample: Dictionary = {}
var _history: PackedFloat32Array = PackedFloat32Array()
var _font: Font
var _panel_style: StyleBoxFlat


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_font = ThemeDB.fallback_font
	_panel_style = StyleBoxFlat.new()
	_panel_style.bg_color = COL_BG
	_panel_style.border_color = COL_BORDER
	_panel_style.set_border_width_all(1)
	_panel_style.set_corner_radius_all(4)


func set_mode(new_mode: int) -> void:
	mode = clampi(new_mode, 0, 3)
	visible = mode > 0
	queue_redraw()


func push_frame(frame_ms: float, new_sample: Dictionary) -> void:
	sample = new_sample
	if mode >= 2:
		_history.append(frame_ms)
		if _history.size() > 90:
			_history.remove_at(0)
	queue_redraw()


func _draw() -> void:
	if mode <= 0 or sample.is_empty():
		return
	var lines := _build_lines()
	var panel_h := PADDING * 2.0 + float(lines.size()) * LINE_H
	if mode >= 2:
		panel_h += GRAPH_H + 6.0
	var view := get_viewport_rect().size
	var origin := Vector2(view.x - PANEL_W - MARGIN, MARGIN)
	draw_style_box(_panel_style, Rect2(origin, Vector2(PANEL_W, panel_h)))

	var y := origin.y + PADDING + 12.0
	var x := origin.x + PADDING
	for entry: Array in lines:
		var text: String = entry[0]
		var color: Color = entry[1]
		draw_string(_font, Vector2(x, y), text, HORIZONTAL_ALIGNMENT_LEFT, PANEL_W - PADDING * 2.0, 12, color)
		y += LINE_H

	if mode >= 2 and _history.size() > 1:
		var graph_rect := Rect2(origin.x + PADDING, y - 6.0, PANEL_W - PADDING * 2.0, GRAPH_H)
		draw_rect(graph_rect, Color(0, 0, 0, 0.35))
		# 16.7 ms (60 fps) reference line, and 33.3 ms (30 fps) line.
		_draw_ref_line(graph_rect, 16.7)
		_draw_ref_line(graph_rect, 33.3)
		var max_ms := 50.0
		var step := graph_rect.size.x / float(_history.size() - 1)
		for i: int in range(1, _history.size()):
			var a := _history[i - 1]
			var b := _history[i]
			var p0 := Vector2(graph_rect.position.x + step * float(i - 1), graph_rect.end.y - clampf(a / max_ms, 0.0, 1.0) * graph_rect.size.y)
			var p1 := Vector2(graph_rect.position.x + step * float(i), graph_rect.end.y - clampf(b / max_ms, 0.0, 1.0) * graph_rect.size.y)
			draw_line(p0, p1, _fps_color(1000.0 / maxf(b, 0.1)), 1.4)
		draw_string(_font, Vector2(graph_rect.end.x - 62.0, graph_rect.position.y + 10.0), "50 ms top", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, COL_DIM)


func _draw_ref_line(rect: Rect2, ms: float) -> void:
	var y := rect.end.y - clampf(ms / 50.0, 0.0, 1.0) * rect.size.y
	draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y), Color(0.55, 0.58, 0.62, 0.35), 1.0)


func _fps_color(fps: float) -> Color:
	if fps >= 50.0:
		return COL_GOOD
	if fps >= 30.0:
		return COL_WARN
	return COL_BAD


func _build_lines() -> Array:
	var fps := float(sample.get("fps", 0.0))
	var frame_ms := float(sample.get("frame_ms", 0.0))
	var lines: Array = []
	lines.append(["FPS %d   %.1f ms" % [int(fps), frame_ms], _fps_color(fps)])
	if mode == 1:
		return lines
	lines.append([
		"avg %.0f  low %.0f  frame %d" % [float(sample.get("fps_avg", fps)), float(sample.get("fps_min", fps)), int(Engine.get_process_frames())],
		COL_DIM,
	])
	if mode == 2:
		return lines
	var gpu_tag := "est" if bool(sample.get("gpu_estimated", true)) else ""
	lines.append(["CPU %d%%  %sGPU%s %d%%" % [
		int(round(float(sample.get("cpu_percent", 0.0)))), gpu_tag, gpu_tag,
		int(round(float(sample.get("gpu_percent", 0.0))))], COL_TEXT])
	lines.append(["RAM %.0f / %.0f MB" % [float(sample.get("ram_mb", 0.0)), float(sample.get("ram_total_mb", 0.0))], COL_TEXT])
	lines.append(["VRAM %.0f MB  draws %d" % [float(sample.get("vram_mb", 0.0)), int(sample.get("draw_calls", 0))], COL_TEXT])
	lines.append(["%s · %s" % [GraphicsConfig.get_tier_label(), str(sample.get("platform", "?"))], COL_ACCENT])
	return lines

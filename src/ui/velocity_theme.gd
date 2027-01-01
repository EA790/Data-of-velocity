class_name VelocityTheme
extends RefCounted
## Muted UI styling for the HUD and Velocity OS.
##
## Palette: dark charcoal / gunmetal panels, muted amber-gold accent, off-white text. When
## the Modern Glass UI Pack (panels, buttons) or HoloUI (sliders and panels only) is
## imported, their textures are used as 9-slice StyleBoxTextures but modulated down to the
## same charcoal / gold values so nothing turns bright or neon. Without the packs the
## built-in flat StyleBoxFlat panels are used, so both paths share one API.

const CHARCOAL := Color(0.075, 0.082, 0.10, 0.86)
const GUNMETAL := Color(0.11, 0.115, 0.13, 0.95)
const GOLD := Color(0.839, 0.698, 0.431)
const GOLD_DIM := Color(0.839, 0.698, 0.431, 0.45)
const EDGE := Color(0.24, 0.25, 0.29, 0.9)
const TEXT := Color(0.92, 0.92, 0.90)
const DIM := Color(0.58, 0.60, 0.64)


static func _find_in_pack(pack_id: String, keys: Array) -> String:
	var p := AssetCatalog.pack(pack_id)
	if p.is_empty():
		return ""
	var files: Dictionary = p.get("files", {})
	for key: Variant in keys:
		var k := str(key).to_lower()
		for fk: String in files:
			if fk.to_lower() == k:
				var hit := AssetCatalog.file(pack_id, fk)
				if hit != "":
					return hit
	var all: Array[String] = []
	for dir_path: Variant in p.get("dirs", []):
		all.append_array(AssetCatalog.list_dir(str(dir_path)))
	for key: Variant in keys:
		var k := str(key).to_lower()
		for f: String in all:
			var ext := f.get_extension().to_lower()
			if ext in ["png", "webp", "jpg"] and f.get_file().get_basename().to_lower().contains(k):
				return f
	return ""


static func _texture_panel(path: String, tint: Color, pad: int, fallback_bg: Color, radius: int, border: Color) -> StyleBox:
	var tex: Texture2D = load(path) as Texture2D if path != "" else null
	if tex != null:
		var st := StyleBoxTexture.new()
		st.texture = tex
		st.modulate_color = tint
		var m := mini(28, int(minf(float(tex.get_width()), float(tex.get_height())) * 0.3))
		st.texture_margin_left = m
		st.texture_margin_right = m
		st.texture_margin_top = m
		st.texture_margin_bottom = m
		st.content_margin_left = pad + 4
		st.content_margin_right = pad + 4
		st.content_margin_top = pad
		st.content_margin_bottom = pad
		return st
	return flat(fallback_bg, border, radius, pad)


## Flat charcoal panel with a subtle edge (the always-available fallback).
static func flat(bg: Color, border: Color, radius: int = 8, pad: int = 12, border_width: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	if border_width > 0:
		sb.set_border_width_all(border_width)
		sb.border_color = border
	sb.content_margin_left = pad + 4
	sb.content_margin_right = pad + 4
	sb.content_margin_top = pad
	sb.content_margin_bottom = pad
	return sb


## Panel style: Modern Glass texture (muted to gunmetal) when imported, else flat.
static func panel(pad: int = 12, radius: int = 8, bg: Color = CHARCOAL) -> StyleBox:
	var path := _find_in_pack("modern_glass_ui", ["panel", "glass_panel", "window", "modal"])
	# Tint multiplies the texture: bright/neon source art lands on the charcoal palette.
	var tint := Color(0.42, 0.44, 0.48, bg.a)
	return _texture_panel(path, tint, pad, bg, radius, EDGE)


## Card style for list entries inside Velocity OS.
static func card(radius: int = 10, pad: int = 8) -> StyleBox:
	var path := _find_in_pack("holoui", ["panel", "card", "window"])
	if path == "":
		path = _find_in_pack("modern_glass_ui", ["card", "panel_small"])
	return _texture_panel(path, Color(0.36, 0.38, 0.42, 0.92), pad, GUNMETAL, radius, Color(0, 0, 0, 0))


## Button style for a given state ("normal", "hover", "pressed", "focus").
static func button(state: String = "normal") -> StyleBox:
	var path := _find_in_pack("modern_glass_ui", ["button", "btn"]) if state in ["normal", "pressed"] else ""
	var tint := Color(0.40, 0.42, 0.46, 0.95)
	var bg := GUNMETAL
	var border := Color(GOLD.r, GOLD.g, GOLD.b, 0.25)
	match state:
		"hover":
			bg = GUNMETAL.lightened(0.08)
			border = Color(GOLD.r, GOLD.g, GOLD.b, 0.7)
			tint = Color(0.50, 0.52, 0.56, 0.95)
		"pressed":
			bg = GUNMETAL.darkened(0.1)
			border = Color(GOLD.r, GOLD.g, GOLD.b, 0.9)
			tint = Color(0.80, 0.68, 0.44, 0.95)
		"focus":
			path = ""
			bg = GUNMETAL
			border = Color(GOLD.r, GOLD.g, GOLD.b, 0.9)
	if path != "":
		return _texture_panel(path, tint, 8, bg, 10, border)
	return flat(bg, border, 10, 8)


## Slider styles: HoloUI textures (muted) when imported, else thin flat bars.
static func slider_styles() -> Dictionary:
	var base: StyleBoxFlat = flat(Color(0.14, 0.15, 0.18, 1.0), Color(0, 0, 0, 0), 4, 0, 0)
	base.content_margin_top = 3.0
	base.content_margin_bottom = 3.0
	var out: Dictionary = {"slider": base, "grabber": null, "grabber_highlight": null}
	var bar_path := _find_in_pack("holoui", ["slider", "slider_bar", "bar", "slider_fill"])
	if bar_path != "":
		var tex: Texture2D = load(bar_path) as Texture2D
		if tex != null:
			var st := StyleBoxTexture.new()
			st.texture = tex
			st.modulate_color = Color(0.42, 0.44, 0.48, 0.95)
			st.content_margin_top = 3.0
			st.content_margin_bottom = 3.0
			out["slider"] = st
	var grab_path := _find_in_pack("holoui", ["slider_grabber", "grabber", "knob", "slider_handle", "handle"])
	if grab_path != "":
		var g: Texture2D = load(grab_path) as Texture2D
		if g != null:
			out["grabber"] = g
			out["grabber_highlight"] = g
	return out


## Applies the shared button styling to a Button (muted palette, pack textures if present).
static func apply_button(button: Button, font_size: int = 14) -> void:
	button.add_theme_stylebox_override("normal", button("normal"))
	button.add_theme_stylebox_override("hover", button("hover"))
	button.add_theme_stylebox_override("pressed", button("pressed"))
	button.add_theme_stylebox_override("focus", button("focus"))
	button.add_theme_color_override("font_color", TEXT)
	button.add_theme_color_override("font_hover_color", GOLD)
	button.add_theme_font_size_override("font_size", font_size)


## Applies the shared slider styling to an HSlider.
static func apply_slider(slider: HSlider) -> void:
	var styles := slider_styles()
	slider.add_theme_stylebox_override("slider", styles["slider"] as StyleBox)
	if styles["grabber"] != null:
		slider.add_theme_icon_override("grabber", styles["grabber"] as Texture2D)
		slider.add_theme_icon_override("grabber_highlight", styles["grabber_highlight"] as Texture2D)
	slider.custom_minimum_size = Vector2(0, 28)


## Which sources are currently styling the UI ("pack id" or "flat_fallback").
static func get_sources() -> Dictionary:
	return {
		"panel": "modern_glass_ui" if _find_in_pack("modern_glass_ui", ["panel", "glass_panel", "window", "modal"]) != "" else "flat_fallback",
		"button": "modern_glass_ui" if _find_in_pack("modern_glass_ui", ["button", "btn"]) != "" else "flat_fallback",
		"slider": "holoui" if (_find_in_pack("holoui", ["slider", "slider_bar", "bar", "slider_fill"]) != "" or _find_in_pack("holoui", ["slider_grabber", "grabber", "knob", "slider_handle", "handle"]) != "") else "flat_fallback",
	}

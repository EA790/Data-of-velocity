class_name UIAssets
extends RefCounted
## Icon and controller/keyboard glyph lookup for the icon packs (Minimal Game Icons Pack,
## Free Icons, Controller & Keyboard Icons, PS4 Buttons, Xbox Buttons).
##
## Every lookup returns null when the matching pack is not imported; callers then keep
## their painted/text fallback (key names on desktop, "A"/"X" letters on pad, short app
## monograms in Velocity OS). No placeholder images are generated.

const CONTROLLER_KEYS: Dictionary = {
	"accelerate": ["rt", "trigger_right", "r2", "gas", "accelerate"],
	"brake_reverse": ["lt", "trigger_left", "l2", "brake", "brake_reverse"],
	"steer_left": ["ls_left", "stick_left", "dpad_left", "left"],
	"steer_right": ["ls_right", "stick_right", "dpad_right", "right"],
	"handbrake": ["a", "cross", "handbrake"],
	"nitro": ["x", "square", "nitro"],
	"camera_toggle": ["y", "triangle", "camera_toggle", "camera"],
	"free_look": ["lb", "l1", "bumper_left", "free_look"],
	"reset_vehicle": ["select", "share", "back", "reset", "reset_vehicle"],
	"phone_toggle": ["start", "options", "menu", "phone_toggle", "phone"],
}
const KEYBOARD_KEYS: Dictionary = {
	"accelerate": ["w", "keyboard_w", "up"],
	"brake_reverse": ["s", "keyboard_s", "down"],
	"steer_left": ["a", "keyboard_a", "left"],
	"steer_right": ["d", "keyboard_d", "right"],
	"handbrake": ["space", "keyboard_space"],
	"nitro": ["shift", "keyboard_shift"],
	"camera_toggle": ["c", "keyboard_c"],
	"reset_vehicle": ["r", "keyboard_r"],
	"phone_toggle": ["tab", "keyboard_tab", "p", "keyboard_p"],
}
const APP_ICON_KEYS: Dictionary = {
	"races": ["race", "flag", "trophy", "checkered"],
	"messages": ["message", "mail", "chat", "envelope"],
	"invites": ["invite", "users", "group", "friends"],
	"blacklist": ["blacklist", "skull", "rival", "list"],
	"map": ["map", "gps", "pin", "location", "navigation"],
	"garage": ["garage", "car", "wrench", "settings_car"],
	"shop": ["shop", "cart", "store", "bag"],
	"dealer": ["dealer", "tag", "price", "car_sale", "store"],
	"camera": ["camera", "photo", "view"],
	"settings": ["settings", "gear", "cog", "options"],
	"credits": ["credits", "info", "star", "heart"],
	"save": ["save", "disk", "floppy", "download"],
	"radio": ["radio", "music", "audio", "sound"],
	"menu": ["menu", "pause", "bars", "hamburger"],
}


## Controller glyph for `action` on `controller` ("xbox", "ps", "gamepad").
static func glyph(controller: String, action: String) -> Texture2D:
	var keys: Array = []
	if controller == "ps":
		for k: Variant in CONTROLLER_KEYS.get(action, [action]):
			keys.append("ps4_" + str(k))
		keys.append_array(CONTROLLER_KEYS.get(action, [action]))
	elif controller == "keyboard":
		return keyboard_glyph(action)
	else:
		for k: Variant in CONTROLLER_KEYS.get(action, [action]):
			keys.append("xbox_" + str(k))
		for k: Variant in CONTROLLER_KEYS.get(action, [action]):
			keys.append(str(k))
	return AssetCatalog.find_texture("input_glyphs", keys)


static func keyboard_glyph(action: String) -> Texture2D:
	var keys: Array = []
	for k: Variant in KEYBOARD_KEYS.get(action, [action]):
		keys.append("keyboard_" + str(k))
	for k: Variant in KEYBOARD_KEYS.get(action, [action]):
		keys.append("key_" + str(k))
	return AssetCatalog.find_texture("input_glyphs", keys)


## Generic icon (list of name keywords, tried in order).
static func icon(keys: Array) -> Texture2D:
	return AssetCatalog.find_texture("icons", keys)


## Icon for a Velocity OS app id, or null to keep the text-only tile.
static func app_icon(app_id: String) -> Texture2D:
	var keys: Array = [app_id]
	for k: Variant in APP_ICON_KEYS.get(app_id, []):
		keys.append(str(k))
	return icon(keys)


## Distinguishes the controller family for glyphs from the connected device / input mode.
static func controller_family() -> String:
	if Input.get_connected_joypads().is_empty():
		return "keyboard"
	var pad_name := Input.get_joy_name(Input.get_connected_joypads()[0]).to_lower()
	if pad_name.contains("ps") or pad_name.contains("dualsense") or pad_name.contains("dualshock") or pad_name.contains("sony"):
		return "ps"
	return "xbox"

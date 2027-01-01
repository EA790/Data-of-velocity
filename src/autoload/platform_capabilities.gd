extends Node
## PlatformCapabilities — the single place that knows what the current device can do.
##
## Scene scripts must ask this singleton (never test the OS themselves):
##   PlatformCapabilities.can(PlatformCapabilities.SPLIT_SCREEN)
##   PlatformCapabilities.max_split_players()
##
## Split-Screen is Desktop-only by design (spec §4.7): Mobile gets LAN + Online.

signal capabilities_changed()

enum Platform { DESKTOP, MOBILE, WEB, UNKNOWN }

const Feature := {
	LAN = &"lan",
	ONLINE = &"online",
	SPLIT_SCREEN = &"split_screen",
	TOUCH_CONTROLS = &"touch_controls",
	KEYBOARD_MOUSE = &"keyboard_mouse",
	GAMEPAD = &"gamepad",
	FREE_LOOK = &"free_look",
}
const SPLIT_SCREEN_MAX_PLAYERS_DESKTOP := 4
const SPLIT_SCREEN_MAX_PLAYERS_MOBILE := 0

var _platform: Platform = Platform.UNKNOWN
var _capabilities: Dictionary = {}
var _device_name: String = ""
var _renderer_name: String = ""


func _init() -> void:
	_detect()


func _detect() -> void:
	_device_name = OS.get_name()
	_renderer_name = str(RenderingServer.get_current_rendering_driver_name())
	var is_mobile := OS.has_feature("mobile") or OS.has_feature("android") or OS.has_feature("ios")
	var is_web := OS.has_feature("web")
	if is_web:
		_platform = Platform.WEB
	elif is_mobile:
		_platform = Platform.MOBILE
	elif OS.has_feature("pc") or OS.has_feature("linuxbsd") or OS.has_feature("windows") or OS.has_feature("macos"):
		_platform = Platform.DESKTOP
	else:
		_platform = Platform.UNKNOWN

	# Android has touch (and may also accept a controller); desktop has KB/M + gamepad.
	var has_touch := DisplayServer.is_touchscreen_available() or _platform == Platform.MOBILE
	var split_players := (
		SPLIT_SCREEN_MAX_PLAYERS_MOBILE if _platform == Platform.MOBILE else SPLIT_SCREEN_MAX_PLAYERS_DESKTOP
	)
	_capabilities = {
		Feature.LAN: _platform == Platform.DESKTOP or _platform == Platform.MOBILE,
		Feature.ONLINE: _platform == Platform.DESKTOP or _platform == Platform.MOBILE,
		Feature.SPLIT_SCREEN: split_players > 0,
		Feature.TOUCH_CONTROLS: has_touch,
		Feature.KEYBOARD_MOUSE: _platform == Platform.DESKTOP,
		Feature.GAMEPAD: true,
		Feature.FREE_LOOK: _platform != Platform.MOBILE or Input.get_connected_joypads().size() > 0,
	}


func refresh() -> void:
	_detect()
	capabilities_changed.emit()


func get_platform() -> Platform:
	return _platform


func get_platform_name() -> String:
	match _platform:
		Platform.MOBILE: return "mobile"
		Platform.DESKTOP: return "desktop"
		Platform.WEB: return "web"
		_: return "unknown"


func is_mobile() -> bool:
	return _platform == Platform.MOBILE


func is_desktop() -> bool:
	return _platform == Platform.DESKTOP


func device_name() -> String:
	return OS.get_model_name() if is_mobile() and OS.get_model_name() != "" else _device_name


func renderer_name() -> String:
	return _renderer_name


## `feature` is one of the Feature constants (a StringName).
func can(feature: StringName) -> bool:
	return bool(_capabilities.get(feature, false))


func max_split_players() -> int:
	return SPLIT_SCREEN_MAX_PLAYERS_MOBILE if not can(Feature.SPLIT_SCREEN) else SPLIT_SCREEN_MAX_PLAYERS_DESKTOP


## Ready-to-show multiplayer modes for menus, e.g. ["Lan", "Online"] on mobile.
func multiplayer_modes() -> PackedStringArray:
	var modes := PackedStringArray()
	if can(Feature.LAN):
		modes.append("Lan")
	if can(Feature.SPLIT_SCREEN):
		modes.append("SplitScreen")
	if can(Feature.ONLINE):
		modes.append("Online")
	return modes


func get_capabilities() -> Dictionary:
	return _capabilities.duplicate()

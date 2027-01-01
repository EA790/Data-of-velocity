class_name UISounds
extends RefCounted
## UI sound hook for the two UI SFX packs (Ultimate UI SFX Pack, Universal UI Soundpack).
##
## Sounds are looked up through AssetCatalog (category "ui_sfx"); when the packs are not
## imported the call is a silent no-op (no files are invented and no placeholder audio is
## synthesised). Playback goes through a small pool of AudioStreamPlayers on the "UI" bus,
## which AudioManager creates on first run; the players run in PROCESS_MODE_ALWAYS so
## taps, GPS and pause/unpause sounds still fire while the phone pauses the game tree.

const BUS_NAME: StringName = &"UI"
const POOL_SIZE := 4
const KEYWORDS: Dictionary = {
	"tap": ["tap", "click", "press", "select", "button"],
	"navigate": ["navigate", "move", "hover", "tick"],
	"tab": ["tab", "switch", "page"],
	"back": ["back", "close", "cancel"],
	"confirm": ["confirm", "accept", "ok", "success"],
	"error": ["error", "denied", "fail", "wrong", "insufficient"],
	"purchase": ["purchase", "buy", "cash", "coins", "payout"],
	"pause": ["pause"],
	"unpause": ["unpause", "resume", "unpause"],
	"gps_set": ["gps_set", "confirm", "waypoint", "accept"],
	"gps_clear": ["gps_clear", "back", "cancel", "close"],
	"phone_open": ["phone_open", "open", "swipe"],
	"phone_close": ["phone_close", "back", "close"],
}

static var _players: Array[AudioStreamPlayer] = []
static var _next := 0
static var _streams: Dictionary = {}       # event -> AudioStream or null
static var _played: Dictionary = {}        # event -> count of successful plays
static var _attempts: Dictionary = {}      # event -> count of calls
static var _warned := false


static func _ensure_pool() -> void:
	if not _players.is_empty():
		return
	var root: Window = null
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		root = (loop as SceneTree).root
	if root == null:
		return
	for i: int in POOL_SIZE:
		var p := AudioStreamPlayer.new()
		p.name = "UISoundPlayer%d" % i
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		p.bus = String(BUS_NAME)
		root.add_child(p)
		_players.append(p)


static func _bus() -> String:
	var idx := AudioServer.get_bus_index(BUS_NAME)
	return String(BUS_NAME) if idx >= 0 else "Master"


static func _stream_for(event: String) -> AudioStream:
	if _streams.has(event):
		return _streams[event] as AudioStream
	var keys: Array = [event]
	for k: Variant in KEYWORDS.get(event, []):
		if not keys.has(str(k)):
			keys.append(str(k))
	var path := AssetCatalog.find_file("ui_sfx", keys, [".ogg", ".wav", ".mp3"])
	var stream: AudioStream = null
	if path != "":
		stream = load(path) as AudioStream
	_streams[event] = stream
	return stream


## True when a real sound file from one of the UI SFX packs exists for `event`.
static func has_sound(event: String) -> bool:
	return _stream_for(event) != null


## Plays the UI sound for `event` ("tap", "navigate", "tab", "back", "confirm", "error",
## "purchase", "pause", "unpause", "gps_set", "gps_clear", "phone_open", "phone_close").
## Returns true when a sound was actually played (false = pack missing / silent fallback).
static func play(event: String) -> bool:
	_attempts[event] = int(_attempts.get(event, 0)) + 1
	var stream := _stream_for(event)
	if stream == null:
		if not _warned:
			_warned = true
			print("UISounds: UI SFX packs not imported yet - running silent (see docs/asset-integration.md)")
		return false
	_ensure_pool()
	if _players.is_empty():
		return false
	var player := _players[_next % _players.size()]
	_next += 1
	player.stop()
	player.stream = stream
	player.bus = _bus()
	player.volume_db = -6.0
	player.play()
	_played[event] = int(_played.get(event, 0)) + 1
	return true


static func get_stats() -> Dictionary:
	return {"played": _played.duplicate(), "attempts": _attempts.duplicate(), "sounds_available": not _streams.is_empty() and has_any_sound()}


static func has_any_sound() -> bool:
	for p: Dictionary in AssetCatalog.packs_in("ui_sfx"):
		if AssetCatalog.is_present(str(p.get("id", ""))):
			return true
	return false

extends Node
## SaveSystem — owns the player profile (cash, garage, Blacklist progress, tuning).
##
## Profile JSON: user://velocity_save.json. Presentation preferences (audio, controls,
## graphics) are NOT stored here — they live in user://settings.cfg via Settings.

signal profile_changed()
signal saved()
signal loaded()

const SAVE_PATH := "user://velocity_save.json"
const SAVE_VERSION := 1
const STARTING_CASH := 5000

var profile: Dictionary = {}


func _ready() -> void:
	load_profile()


func default_profile() -> Dictionary:
	# Starting car comes from data/cars: the one whose unlock.type == "starter".
	var starter := ""
	var cars_dir := DirAccess.open("res://data/cars")
	if cars_dir != null:
		for file_name: String in cars_dir.get_files():
			if not file_name.ends_with(".json"):
				continue
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/cars/" + file_name))
			if typeof(parsed) == TYPE_DICTIONARY:
				var car: Dictionary = parsed
				var unlock: Dictionary = car.get("unlock", {})
				if str(unlock.get("type", "")) == "starter":
					starter = str(car.get("id", ""))
					break
	return {
		"version": SAVE_VERSION,
		"cash": STARTING_CASH,
		"owned_cars": [starter] if starter != "" else [],
		"active_car": starter,
		"installed_tuning": {},
		"liveries": {},
		"blacklist_defeated": [],
		"store_purchases": [],
		"stats": {
			"distance_km": 0.0,
			"races_won": 0,
			"top_speed_kph": 0.0,
			"nitro_seconds": 0.0,
			"crashes": 0,
		},
	}


func load_profile() -> void:
	var text := ""
	if FileAccess.file_exists(SAVE_PATH):
		text = FileAccess.get_file_as_string(SAVE_PATH)
	var parsed: Variant = JSON.parse_string(text) if text != "" else null
	if typeof(parsed) == TYPE_DICTIONARY:
		# Merge over defaults so new fields appear for old saves.
		profile = default_profile()
		_deep_merge(profile, parsed as Dictionary)
		profile["version"] = SAVE_VERSION
	else:
		profile = default_profile()
	loaded.emit()
	profile_changed.emit()


func save_profile() -> bool:
	var file: FileAccess = null
	if FileAccess.file_exists(SAVE_PATH):
		# Keep the previous save as a one-slot backup.
		DirAccess.copy_absolute(SAVE_PATH, SAVE_PATH + ".bak")
	file = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_error("SaveSystem: cannot write %s (%s)" % [SAVE_PATH, error_string(FileAccess.get_open_error())])
		return false
	file.store_string(JSON.stringify(profile, "\t"))
	file.close()
	saved.emit()
	return true


func reset_profile() -> void:
	profile = default_profile()
	save_profile()
	profile_changed.emit()


func _deep_merge(target: Dictionary, incoming: Dictionary) -> void:
	for key: Variant in incoming:
		if target.has(key) and typeof(target[key]) == TYPE_DICTIONARY and typeof(incoming[key]) == TYPE_DICTIONARY:
			_deep_merge(target[key], incoming[key])
		else:
			target[key] = incoming[key]


# ---------------------------------------------------------------- cash

func get_cash() -> int:
	return int(profile.get("cash", 0))


func add_cash(amount: int) -> void:
	profile["cash"] = maxi(0, get_cash() + amount)
	profile_changed.emit()


func can_afford(amount: int) -> bool:
	return get_cash() >= amount


func spend(amount: int) -> bool:
	if amount < 0 or not can_afford(amount):
		return false
	profile["cash"] = get_cash() - amount
	profile_changed.emit()
	return true


# ---------------------------------------------------------------- garage

func owns_car(car_id: String) -> bool:
	return (profile.get("owned_cars", []) as Array).has(car_id)


func own_car(car_id: String) -> void:
	var owned: Array = profile.get("owned_cars", [])
	if not owned.has(car_id):
		owned.append(car_id)
		profile["owned_cars"] = owned
		profile_changed.emit()


func get_active_car() -> String:
	return str(profile.get("active_car", ""))


func set_active_car(car_id: String) -> bool:
	if not owns_car(car_id):
		return false
	profile["active_car"] = car_id
	profile_changed.emit()
	return true


func set_livery(car_id: String, livery: String) -> void:
	var liveries: Dictionary = profile.get("liveries", {})
	liveries[car_id] = livery
	profile["liveries"] = liveries
	profile_changed.emit()


# ---------------------------------------------------------------- tuning

func get_tuning(car_id: String) -> Dictionary:
	var all: Dictionary = profile.get("installed_tuning", {})
	var entry: Variant = all.get(car_id, {})
	return (entry as Dictionary).duplicate() if typeof(entry) == TYPE_DICTIONARY else {}


func set_tuning_tier(car_id: String, category_id: String, tier: int) -> void:
	var all: Dictionary = profile.get("installed_tuning", {})
	var entry: Variant = all.get(car_id, {})
	var car_tuning: Dictionary = entry if typeof(entry) == TYPE_DICTIONARY else {}
	car_tuning[category_id] = tier
	all[car_id] = car_tuning
	profile["installed_tuning"] = all
	profile_changed.emit()


# ---------------------------------------------------------------- Blacklist / stats

func is_blacklist_defeated(rank: int) -> bool:
	return (profile.get("blacklist_defeated", []) as Array).has(rank)


func mark_blacklist_defeated(rank: int) -> void:
	var defeated: Array = profile.get("blacklist_defeated", [])
	if not defeated.has(rank):
		defeated.append(rank)
		defeated.sort()
		profile["blacklist_defeated"] = defeated
		profile_changed.emit()


func record_stat(key: String, value: float, mode: String = "add") -> void:
	var stats: Dictionary = profile.get("stats", {})
	var current := float(stats.get(key, 0.0))
	stats[key] = maxf(current, value) if mode == "max" else current + value
	profile["stats"] = stats

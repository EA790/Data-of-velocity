class_name AssetCatalog
extends RefCounted
## Looks up the optional third-party asset packs listed in data/assets/asset_packs.json.
##
## Nothing is ever invented here: a pack is "present" only when one of the files or
## directories it declares actually exists under res://assets/. Every runtime hook that
## uses a pack (sky, UI sounds, glyphs, icons, theme, phone model, smoke VFX) asks this
## catalog first and falls back to its built-in implementation when the answer is "".
## The pack list with the original URLs is exposed through report() so the smoke test,
## docs/asset-integration.md and the user can see exactly what is still missing.

const CATALOG_PATH := "res://data/assets/asset_packs.json"
const SCAN_EXTENSIONS: Array[String] = [".png", ".webp", ".svg", ".jpg", ".ogg", ".wav", ".mp3", ".tres", ".res", ".tscn", ".scn", ".glb", ".gltf"]

static var _packs: Array = []
static var _by_id: Dictionary = {}
static var _loaded := false
static var _dir_cache: Dictionary = {}      # dir -> Array[String] of file paths
static var _file_cache: Dictionary = {}     # key -> String ("" for missing)


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_packs.clear()
	_by_id.clear()
	var parsed: Variant = null
	if FileAccess.file_exists(CATALOG_PATH):
		parsed = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
	if typeof(parsed) == TYPE_DICTIONARY:
		for entry: Variant in (parsed as Dictionary).get("packs", []):
			if typeof(entry) == TYPE_DICTIONARY:
				_packs.append(entry)
				_by_id[str((entry as Dictionary).get("id", ""))] = entry


## Clears caches (used by tests after files are added/removed).
static func reset() -> void:
	_loaded = false
	_dir_cache.clear()
	_file_cache.clear()
	_ensure_loaded()


static func packs() -> Array:
	_ensure_loaded()
	return _packs


static func pack(pack_id: String) -> Dictionary:
	_ensure_loaded()
	return _by_id.get(pack_id, {})


static func packs_in(category: String) -> Array:
	_ensure_loaded()
	var out: Array = []
	for p: Dictionary in _packs:
		if str(p.get("category", "")) == category:
			out.append(p)
	return out


static func _exists(path: String) -> bool:
	if FileAccess.file_exists(path):
		return true
	return ResourceLoader.exists(path)


## Existing res:// path for `pack_id`'s `key` in the catalog "files" map, or "".
static func file(pack_id: String, key: String) -> String:
	var cache_key := "%s::%s" % [pack_id, key]
	if _file_cache.has(cache_key):
		return str(_file_cache[cache_key])
	var p := pack(pack_id)
	var found := ""
	var files: Dictionary = p.get("files", {})
	if files.has(key):
		var path := str(files[key])
		if _exists(path):
			found = path
	_file_cache[cache_key] = found
	return found


## Lists files under a res:// directory (non-recursive, sorted, with extensions).
static func list_dir(dir_path: String) -> Array[String]:
	var out: Array[String] = []
	if _dir_cache.has(dir_path):
		return _dir_cache[dir_path]
	var d := DirAccess.open(dir_path)
	if d != null:
		for f: String in d.get_files():
			out.append(dir_path.path_join(f))
		out.sort()
		# One level down covers packs that unzip into a single named sub-folder.
		for sub: String in d.get_directories():
			var sub_dir := dir_path.path_join(sub)
			var d2 := DirAccess.open(sub_dir)
			if d2 == null:
				continue
			for f2: String in d2.get_files():
				var full := sub_dir.path_join(f2)
				if not out.has(full):
					out.append(full)
		out.sort()
	_dir_cache[dir_path] = out
	return out


static func _ext_ok(path: String, exts: Array) -> bool:
	var ext := path.get_extension().to_lower()
	if exts.is_empty():
		return SCAN_EXTENSIONS.has("." + ext)
	for e: Variant in exts:
		if str(e).to_lower().trim_prefix(".") == ext:
			return true
	return false


## True when the pack has at least one file/dir on disk.
static func is_present(pack_id: String) -> bool:
	var p := pack(pack_id)
	if p.is_empty():
		return false
	var files: Dictionary = p.get("files", {})
	for key: String in files:
		if _exists(str(files[key])):
			return true
	var exts: Array = p.get("extensions", [])
	for dir_path: Variant in p.get("dirs", []):
		for f: String in list_dir(str(dir_path)):
			if _ext_ok(f, exts):
				return true
	return false


## Finds a real file from any pack in `category`.
## `keys` are tried in order: first as catalog "files" keys, then as filename stems
## (exact match, then substring match) inside the pack's dirs.
static func find_file(category: String, keys: Array, exts: Array = []) -> String:
	for p: Dictionary in packs_in(category):
		var pid := str(p.get("id", ""))
		var files: Dictionary = p.get("files", {})
		for key: Variant in keys:
			var k := str(key).to_lower()
			for fk: String in files:
				if fk.to_lower() == k or fk.to_lower().ends_with("_" + k):
					var hit := file(pid, fk)
					if hit != "":
						return hit
		var pack_exts: Array = exts if not exts.is_empty() else (p.get("extensions", []) as Array)
		var all: Array[String] = []
		for dir_path: Variant in p.get("dirs", []):
			all.append_array(list_dir(str(dir_path)))
		for key: Variant in keys:
			var k := str(key).to_lower()
			for f: String in all:
				if not _ext_ok(f, pack_exts):
					continue
				if f.get_file().get_basename().to_lower() == k:
					return f
			for f: String in all:
				if not _ext_ok(f, pack_exts):
					continue
				if f.get_file().get_basename().to_lower().contains(k):
					return f
	return ""


## Loads a Texture2D for the first matching key, or null when the pack is absent.
static func find_texture(category: String, keys: Array) -> Texture2D:
	var path := find_file(category, keys, [".png", ".webp", ".svg", ".jpg"])
	if path == "":
		return null
	var res: Resource = load(path)
	return res as Texture2D


## One status line per pack: PRESENT or MISSING (with the URL to supply it).
static func report() -> Array[String]:
	_ensure_loaded()
	var out: Array[String] = []
	for p: Dictionary in _packs:
		var pid := str(p.get("id", ""))
		var present := is_present(pid)
		out.append("ASSET %s category=%s status=%s url=%s" % [pid, str(p.get("category", "")), "PRESENT" if present else "MISSING", str(p.get("url", ""))])
	return out


static func missing_urls() -> Array[String]:
	_ensure_loaded()
	var out: Array[String] = []
	for p: Dictionary in _packs:
		if not is_present(str(p.get("id", ""))):
			out.append(str(p.get("url", "")))
	return out

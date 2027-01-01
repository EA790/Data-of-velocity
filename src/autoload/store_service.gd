extends Node
## StoreService — the cash-only shop backend behind Velocity OS > Shop and Velocity OS > Dealer.
##
## Velocity is free and non-commercial. There is no real-money currency, no Play Billing /
## external checkout hook and no ads anywhere in the game; every catalog item in
## `data/store/catalog.json` is bought with in-game credits earned by racing. Core cars,
## upgrades and races are always earnable in-game, so this catalog only carries late-game
## money sinks: car packs, event packs, rare skins/liveries, body kits and time-savers.

signal purchase_completed(item_id: String)
signal purchase_failed(item_id: String, reason: String)

const CATALOG_PATH := "res://data/store/catalog.json"
const CURRENCY := "credits"
## Kinds sold by the Dealer app; everything else is sold by the Shop app.
const DEALER_KINDS: Array[String] = ["car_pack"]

var _items: Dictionary = {}
var _order: Array[String] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_catalog()


func _load_catalog() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("StoreService: cannot parse %s" % CATALOG_PATH)
		return
	var data: Dictionary = parsed
	for raw: Variant in data.get("items", []):
		if typeof(raw) == TYPE_DICTIONARY:
			var item: Dictionary = raw
			var id := str(item.get("id", ""))
			if id == "" or int(item.get("price_cash", 0)) <= 0:
				push_warning("StoreService: item '%s' has no cash price and was skipped" % id)
				continue
			if item.has("price_premium") or item.has("price_real_money"):
				push_warning("StoreService: item '%s' carries a real-money price; ignored (cash only)" % id)
			_items[id] = item
			_order.append(id)


## Every item, in catalog order.
func get_catalog() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in _order:
		out.append((_items[id] as Dictionary).duplicate(true))
	return out


## Items for one app: `dealer` (car packs) or `shop` (everything else).
func get_catalog_for(app: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in _order:
		var item: Dictionary = _items[id]
		var is_dealer := DEALER_KINDS.has(str(item.get("kind", "")))
		if (app == "dealer") == is_dealer:
			out.append(item.duplicate(true))
	return out


func get_item(item_id: String) -> Dictionary:
	return (_items.get(item_id, {}) as Dictionary).duplicate(true)


func owns(item_id: String) -> bool:
	return (SaveSystem.profile.get("store_purchases", []) as Array).has(item_id)


func price_of(item_id: String) -> int:
	return int((_items.get(item_id, {}) as Dictionary).get("price_cash", 0))


## Buys an item with earned in-game credits. Refuses with an explicit reason instead of
## pretending a payment succeeded: unknown_item / already_owned / insufficient_cash.
func purchase(item_id: String) -> bool:
	if not _items.has(item_id):
		_fail(item_id, "unknown_item")
		return false
	if owns(item_id):
		_fail(item_id, "already_owned")
		return false
	var price := price_of(item_id)
	if not SaveSystem.spend(price):
		_fail(item_id, "insufficient_cash")
		return false
	var purchases: Array = SaveSystem.profile.get("store_purchases", [])
	purchases.append(item_id)
	SaveSystem.profile["store_purchases"] = purchases
	_apply_item(_items[item_id])
	purchase_completed.emit(item_id)
	return true


func _apply_item(item: Dictionary) -> void:
	match str(item.get("kind", "")):
		"cosmetic":
			# Recorded in the purchase list; the garage applies it to the active car's
			# livery via SaveSystem.set_livery when the player selects it.
			pass
		"body_kit":
			# Recorded in the purchase list; available in the garage build menu.
			pass
		"time_saver":
			match str(item.get("id", "")):
				"ts_bounty_boost":
					SaveSystem.profile["bounty_boost"] = 2.0
				"ts_garage_transport":
					SaveSystem.profile["garage_transport"] = true
				"ts_map_reveal":
					SaveSystem.profile["map_revealed"] = true
				_:
					pass
		"car_pack", "event_pack":
			var packs: Array = SaveSystem.profile.get("owned_packs", [])
			if not packs.has(str(item.get("id", ""))):
				packs.append(str(item.get("id", "")))
			SaveSystem.profile["owned_packs"] = packs
		_:
			pass
	SaveSystem.profile_changed.emit()


func _fail(item_id: String, reason: String) -> void:
	purchase_failed.emit(item_id, reason)

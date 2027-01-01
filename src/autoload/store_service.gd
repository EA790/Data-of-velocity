extends Node
## StoreService — OPTIONAL, never forced storefront.
##
## All core cars, upgrades and races are earnable in-game (cash). This service only
## lists optional cosmetic / time-saver offers from data/store/catalog.json and never
## shows a pop-up by itself. Premium (real-money) purchases are not connected in
## Milestone 1: `purchase()` refuses premium items with an explicit reason instead
## of pretending a payment succeeded.

signal purchase_completed(item_id: String)
signal purchase_failed(item_id: String, reason: String)

const CATALOG_PATH := "res://data/store/catalog.json"
const PREMIUM_CONNECTED := false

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
			if id != "":
				_items[id] = item
				_order.append(id)


func get_catalog() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in _order:
		out.append((_items[id] as Dictionary).duplicate(true))
	return out


func get_item(item_id: String) -> Dictionary:
	return (_items.get(item_id, {}) as Dictionary).duplicate(true)


func owns(item_id: String) -> bool:
	return (SaveSystem.profile.get("store_purchases", []) as Array).has(item_id)


func is_premium_connected() -> bool:
	return PREMIUM_CONNECTED


## Buy an item. Cash items are deducted from the profile; premium items are refused
## while PREMIUM_CONNECTED is false.
func purchase(item_id: String) -> bool:
	if not _items.has(item_id):
		_fail(item_id, "unknown_item")
		return false
	if owns(item_id):
		_fail(item_id, "already_owned")
		return false
	var item: Dictionary = _items[item_id]
	var premium_price := int(item.get("price_premium", 0))
	var cash_price := int(item.get("price_cash", 0))
	if cash_price > 0:
		if not SaveSystem.spend(cash_price):
			_fail(item_id, "insufficient_cash")
			return false
	elif premium_price > 0:
		if not PREMIUM_CONNECTED:
			_fail(item_id, "premium_store_not_connected")
			return false
	var purchases: Array = SaveSystem.profile.get("store_purchases", [])
	purchases.append(item_id)
	SaveSystem.profile["store_purchases"] = purchases
	_apply_item(item)
	purchase_completed.emit(item_id)
	return true


func _apply_item(item: Dictionary) -> void:
	match str(item.get("kind", "")):
		"time_saver":
			# 50000 credits per pack, as stated in the catalog description.
			SaveSystem.add_cash(50000)
		"cosmetic":
			# Cosmetics are recorded on the profile; the garage applies them to the
			# active car's livery via SaveSystem.set_livery when the player selects them.
			pass
		_:
			pass
	SaveSystem.profile_changed.emit()


func _fail(item_id: String, reason: String) -> void:
	purchase_failed.emit(item_id, reason)

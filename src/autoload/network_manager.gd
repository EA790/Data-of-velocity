extends Node
## NetworkManager — LAN multiplayer session host/client (ENet).
##
## Milestone 1 implements the LAN transport only:
##   NetworkManager.host_lan(7777)          # desktop or mobile, up to 8 peers
##   NetworkManager.join_lan("192.168.1.20", 7777)
##   NetworkManager.leave()
## UDP broadcast discovery, custom rooms and the online public server are later
## milestones (spec §4.7). `join_online()` reports `ERR_UNAVAILABLE` honestly until
## an endpoint is configured — it never fakes a connection.

signal hosted(port: int)
signal joined()
signal left()
signal peer_joined(peer_id: int)
signal peer_left(peer_id: int)
signal connection_failed(reason: String)

const DEFAULT_PORT := 7777
const MAX_CLIENTS := 7  # host + 7 = 8 players
const ONLINE_ENDPOINT_CONFIGURED := false

enum Mode { OFFLINE, LAN_HOST, LAN_CLIENT, ONLINE }

var _mode: Mode = Mode.OFFLINE
var _port: int = DEFAULT_PORT
var _address: String = ""
var _peer: ENetMultiplayerPeer = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func get_mode() -> Mode:
	return _mode


func get_mode_name() -> String:
	match _mode:
		Mode.LAN_HOST: return "lan_host"
		Mode.LAN_CLIENT: return "lan_client"
		Mode.ONLINE: return "online"
		_: return "offline"


func is_online_session() -> bool:
	return _mode != Mode.OFFLINE


func is_host() -> bool:
	return _mode == Mode.LAN_HOST or (_mode == Mode.ONLINE and _peer != null and multiplayer.is_server())


func get_port() -> int:
	return _port


func get_address() -> String:
	return _address


## Direct LAN address is what the phone's Invites screen shows to friends.
func get_lan_address() -> String:
	if _mode != Mode.LAN_HOST:
		return ""
	for addr: String in IP.get_local_addresses():
		if addr.begins_with("192.168.") or addr.begins_with("10.") or (addr.begins_with("172.") and addr.count(".") == 3):
			return addr
	return "127.0.0.1"


func host_lan(port: int = DEFAULT_PORT) -> Error:
	if _peer != null:
		leave()
	_peer = ENetMultiplayerPeer.new()
	var err := _peer.create_server(port, MAX_CLIENTS)
	if err != OK:
		_peer = null
		_mode = Mode.OFFLINE
		connection_failed.emit("cannot_host_%s" % error_string(err).to_lower())
		return err
	multiplayer.multiplayer_peer = _peer
	_mode = Mode.LAN_HOST
	_port = port
	_address = ""
	hosted.emit(port)
	return OK


func join_lan(address: String, port: int = DEFAULT_PORT) -> Error:
	if _peer != null:
		leave()
	if address.strip_edges() == "":
		connection_failed.emit("empty_address")
		return ERR_INVALID_PARAMETER
	_peer = ENetMultiplayerPeer.new()
	var err := _peer.create_client(address.strip_edges(), port)
	if err != OK:
		_peer = null
		_mode = Mode.OFFLINE
		connection_failed.emit("cannot_connect_%s" % error_string(err).to_lower())
		return err
	multiplayer.multiplayer_peer = _peer
	_mode = Mode.LAN_CLIENT
	_port = port
	_address = address.strip_edges()
	return OK


## Online public server / custom rooms: not available until a backend endpoint exists.
func join_online() -> Error:
	if not ONLINE_ENDPOINT_CONFIGURED:
		connection_failed.emit("online_endpoint_not_configured")
		return ERR_UNAVAILABLE
	return ERR_UNAVAILABLE


func leave() -> void:
	if _peer == null and _mode == Mode.OFFLINE:
		return
	if _peer != null:
		_peer.close()
	_peer = null
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_mode = Mode.OFFLINE
	left.emit()


func get_peer_ids() -> PackedInt32Array:
	var ids := PackedInt32Array()
	for id: int in multiplayer.get_peers():
		ids.append(id)
	return ids


func _on_peer_connected(peer_id: int) -> void:
	peer_joined.emit(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	peer_left.emit(peer_id)


func _on_connected_to_server() -> void:
	joined.emit()


func _on_connection_failed() -> void:
	connection_failed.emit("connection_failed")
	leave()


func _on_server_disconnected() -> void:
	connection_failed.emit("server_disconnected")
	leave()

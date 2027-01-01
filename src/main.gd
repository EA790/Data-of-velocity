extends Node3D
## Crystal Collector — the vertical-slice scene for this project.
##
## Proves the pipeline end to end: the crystals are the Blender-authored
## assets/models/crystal.glb (built by tools/asset-pipeline/build-assets.sh),
## instanced here at runtime. Move the player with WASD / arrow keys and touch
## a crystal to collect it.

const CRYSTAL_SCENE: PackedScene = preload("res://assets/models/crystal.glb")

@export var crystal_positions: Array[Vector3] = [
	Vector3(-2.2, 0.0, -1.0),
	Vector3(0.0, 0.0, -2.6),
	Vector3(2.2, 0.0, -1.0),
]
@export var move_speed := 4.0
@export var collect_radius := 0.9
@export var bounds := 5.5
@export var spin_speed := 1.6

var score := 0
var _crystals: Array[Node3D] = []
var _player: Node3D
var _completed := false


func _ready() -> void:
	_player = $Player
	for i in crystal_positions.size():
		var crystal: Node3D = CRYSTAL_SCENE.instantiate()
		crystal.position = crystal_positions[i]
		add_child(crystal)
		_crystals.append(crystal)
	print("CRYSTAL_COLLECTOR_READY crystals=%d" % _crystals.size())


func _process(delta: float) -> void:
	var input := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	_player.position += Vector3(input.x, 0.0, input.y) * move_speed * delta
	_player.position = _player.position.clamp(
		Vector3(-bounds, 0.0, -bounds), Vector3(bounds, 0.0, bounds)
	)

	for crystal in _crystals:
		if not crystal.visible:
			continue
		crystal.rotate_y(spin_speed * delta)
		if crystal.global_position.distance_to(_player.global_position) < collect_radius:
			crystal.visible = false
			score += 1
			print("COLLECTED score=%d/%d" % [score, _crystals.size()])

	if not _completed and not _crystals.is_empty() and score == _crystals.size():
		_completed = true
		print("LEVEL_COMPLETE score=%d" % score)

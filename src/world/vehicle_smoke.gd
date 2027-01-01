class_name VehicleSmoke
extends Node3D
## Hood/engine smoke shown while the car is in the broken_down (flooded) state.
##
## Preferred path: the Brackeys VFX Bundle smoke scene (category "vfx_smoke") instanced at
## the hood. When the bundle is not imported a built-in GPUParticles3D emitter is used: 24
## unshaded billboard quads rising from the hood, no textures, no screen-space effects, so
## it stays cheap on a Mali-G57. No placeholder files are created either way.

const PACK_CATEGORY := "vfx_smoke"
const HOOD_OFFSET := Vector3(0.0, 0.78, -1.35)
const AMOUNT := 24
const LIFETIME := 1.4

var _particles: GPUParticles3D
var _pack_instance: Node3D
var _source := "gpu_fallback"
var _active := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_build()


func _build() -> void:
	if _particles != null or _pack_instance != null:
		return
	var pack_path := AssetCatalog.find_file(PACK_CATEGORY, ["smoke", "engine_smoke", "smoke_alt"], [".tscn", ".scn"])
	if pack_path != "":
		var packed: Resource = load(pack_path)
		if packed is PackedScene:
			_pack_instance = (packed as PackedScene).instantiate() as Node3D
			if _pack_instance != null:
				_pack_instance.name = "BrackeysSmoke"
				_pack_instance.position = HOOD_OFFSET
				add_child(_pack_instance)
				_set_pack_emitting(false)
				_source = "brackeys_vfx"
				return
	_build_fallback()


func _build_fallback() -> void:
	_source = "gpu_fallback"
	_particles = GPUParticles3D.new()
	_particles.name = "HoodSmokeFallback"
	_particles.amount = AMOUNT
	_particles.lifetime = LIFETIME
	_particles.one_shot = false
	_particles.emitting = false
	_particles.local_coords = true
	_particles.explosiveness = 0.0
	_particles.randomness = 0.5
	_particles.fixed_fps = 30
	_particles.interpolate = false
	_particles.position = HOOD_OFFSET
	_particles.visibility_aabb = AABB(Vector3(-2.0, -0.5, -2.0), Vector3(4.0, 4.5, 4.0))
	_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.16
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 22.0
	pm.initial_velocity_min = 0.6
	pm.initial_velocity_max = 1.4
	pm.gravity = Vector3(0.0, 0.9, 0.0)
	pm.damping_min = 0.4
	pm.damping_max = 0.9
	pm.scale_min = 0.5
	pm.scale_max = 1.0
	pm.color = Color(0.30, 0.31, 0.33, 0.5)
	var fade := Gradient.new()
	fade.set_color(0, Color(1.0, 1.0, 1.0, 0.85))
	fade.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	_particles.process_material = pm

	var quad := QuadMesh.new()
	quad.size = Vector2(0.55, 0.55)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.30, 0.31, 0.33, 0.5)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.disable_receive_shadows = true
	quad.material = mat
	_particles.draw_pass_1 = quad
	add_child(_particles)


func _set_pack_emitting(on: bool) -> void:
	if _pack_instance == null:
		return
	for n: Node in _pack_instance.find_children("*", "GPUParticles3D", true, false):
		(n as GPUParticles3D).emitting = on
	for n: Node in _pack_instance.find_children("*", "CPUParticles3D", true, false):
		(n as CPUParticles3D).emitting = on
	_pack_instance.visible = on


func start() -> void:
	_build()
	_active = true
	visible = true
	if _particles != null:
		_particles.emitting = true
	_set_pack_emitting(true)


func stop() -> void:
	_active = false
	if _particles != null:
		_particles.emitting = false
	_set_pack_emitting(false)
	visible = false


func is_active() -> bool:
	return _active


## True when the emitter is actually producing particles (fallback: emitting flag; pack:
## visible with any emitting child).
func is_emitting() -> bool:
	if not _active:
		return false
	if _particles != null:
		return _particles.emitting
	if _pack_instance != null:
		return _pack_instance.visible
	return false


func get_source() -> String:
	return _source

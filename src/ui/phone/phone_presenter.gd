class_name PhonePresenter
extends Node
## Presents Velocity OS either as a 3D phone prop or as the responsive 2D framed overlay.
##
## 3D mode (when the Smart Phone or Lowpoly Phone model is imported under
## res://assets/models/phone/): a SubViewportContainer shows a transparent 3D SubViewport
## holding the phone model in front of a camera; the Velocity OS UI root is reparented into
## a second SubViewport whose texture is assigned to the model's screen material, and
## pointer events on the container are forwarded to the UI viewport. Slide-in/out is a
## tween on the model + container.
##
## 2D mode (fallback, used while no model is imported): the presenter does nothing and
## VelocityOS keeps its own CanvasLayer panel with the responsive layout, safe-area sizing
## and touch/keyboard/gamepad navigation.

const UI_VIEWPORT_SIZE := Vector2i(420, 900)
const FORWARDED_INPUTS: Array[String] = ["InputEventMouseButton", "InputEventMouseMotion", "InputEventScreenTouch", "InputEventScreenDrag"]

var mode := "2d_overlay"
var model_path := ""
var phone: VelocityOS
var camera: Camera3D

var _layer: CanvasLayer
var _container: SubViewportContainer
var _world_viewport: SubViewport
var _ui_viewport: SubViewport
var _model: Node3D
var _ui_root: Control
var _tween: Tween
var _open := false
var _base_container_pos := Vector2.ZERO


## Detects the phone model and builds the 3D presenter when one exists. Returns the mode.
func setup(phone_ui: VelocityOS, cam: Camera3D) -> String:
	phone = phone_ui
	camera = cam
	model_path = AssetCatalog.find_file("phone_model", ["model", "model_alt", "phone"], [".glb", ".gltf", ".tscn"])
	if model_path == "" or phone == null:
		mode = "2d_overlay"
		return mode
	var res: Resource = load(model_path)
	var instance: Node3D = null
	if res is PackedScene:
		instance = (res as PackedScene).instantiate() as Node3D
	if instance == null or (phone.get_ui_root() == null):
		mode = "2d_overlay"
		return mode
	if not _build_3d(instance):
		mode = "2d_overlay"
		instance.queue_free()
		return mode
	mode = "3d_viewport"
	return mode


func _build_3d(instance: Node3D) -> bool:
	_model = instance
	_model.name = "PhoneModel"
	_layer = CanvasLayer.new()
	_layer.name = "PhonePresenter3D"
	_layer.layer = 19
	_layer.visible = false
	add_child(_layer)

	_world_viewport = SubViewport.new()
	_world_viewport.name = "PhoneWorld"
	_world_viewport.own_world_3d = true
	_world_viewport.transparent_bg = true
	_world_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_world_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_world_viewport.size = Vector2i(540, 1080)

	var cam := Camera3D.new()
	cam.name = "PhoneCamera"
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 1.0
	cam.position = Vector3(0.0, 0.0, 2.0)
	_world_viewport.add_child(cam)
	cam.current = true

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-35.0, 20.0, 0.0)
	light.light_energy = 1.1
	_world_viewport.add_child(light)

	_world_viewport.add_child(_model)
	_model.position = Vector3.ZERO
	# Scale the prop so its largest side is ~0.9 world units in the orthographic view.
	var aabb := _combined_aabb(_model)
	var longest := maxf(0.001, maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z)))
	var s := 0.9 / longest
	_model.scale = Vector3(s, s, s)
	_model.position = -aabb.get_center() * s

	_ui_root = phone.get_ui_root()
	if _ui_root == null:
		return false
	_ui_viewport = SubViewport.new()
	_ui_viewport.name = "PhoneUISurface"
	_ui_viewport.size = UI_VIEWPORT_SIZE
	_ui_viewport.transparent_bg = false
	_ui_viewport.gui_disable_input = true
	_ui_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_ui_viewport)

	# Put the Velocity OS root (and therefore every screen widget) inside the UI viewport.
	if _ui_root.get_parent() != null:
		_ui_root.get_parent().remove_child(_ui_root)
	_ui_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui_root.position = Vector2.ZERO
	_ui_root.size = Vector2(UI_VIEWPORT_SIZE)
	_ui_viewport.add_child(_ui_root)

	# Apply the UI texture to the screen mesh (name containing "screen", else the flattest
	# mesh facing the camera).
	var screen := _pick_screen_mesh(_model)
	if screen == null:
		return false
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _ui_viewport.get_texture()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mat.emission_enabled = false
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	screen.material_override = mat

	_container = SubViewportContainer.new()
	_container.name = "Phone3DContainer"
	_container.stretch = true
	_container.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_container.mouse_filter = Control.MOUSE_FILTER_STOP
	_container.focus_mode = Control.FOCUS_ALL
	_container.add_child(_world_viewport)
	_container.gui_input.connect(_on_container_gui_input)
	_layer.add_child(_container)
	_layout()
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_layout):
		vp.size_changed.connect(_layout)
	return true


func _combined_aabb(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for n: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		var box := mi.global_transform * mi.mesh.get_aabb() if mi.is_inside_tree() else mi.transform * mi.mesh.get_aabb()
		if first:
			out = box
			first = false
		else:
			out = out.merge(box)
	return out


func _pick_screen_mesh(root: Node3D) -> MeshInstance3D:
	var best: MeshInstance3D = null
	var best_area := -1.0
	var named: MeshInstance3D = null
	for n: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		if mi.name.to_lower().contains("screen") or mi.name.to_lower().contains("display"):
			named = mi
		var box := mi.mesh.get_aabb()
		if box.size.z <= minf(box.size.x, box.size.y) and box.size.x * box.size.y > best_area:
			best_area = box.size.x * box.size.y
			best = mi
	return named if named != null else best


func _layout() -> void:
	if _container == null:
		return
	var vp := get_viewport()
	var size := vp.get_visible_rect().size if vp != null else Vector2(1280, 720)
	var h := minf(size.y * 0.92, 900.0)
	var w := h * 0.5
	_container.position = Vector2(size.x - w - 24.0, (size.y - h) * 0.5)
	_container.size = Vector2(w, h)
	_base_container_pos = _container.position


func _on_container_gui_input(event: InputEvent) -> void:
	if _ui_viewport == null or event == null:
		return
	# Forward pointer events into the UI surface with coordinates mapped to its pixels.
	var local_pos := Vector2.ZERO
	var has_pos := false
	if event is InputEventMouseButton:
		local_pos = (event as InputEventMouseButton).position
		has_pos = true
	elif event is InputEventMouseMotion:
		local_pos = (event as InputEventMouseMotion).position
		has_pos = true
	elif event is InputEventScreenTouch:
		local_pos = (event as InputEventScreenTouch).position
		has_pos = true
	elif event is InputEventScreenDrag:
		local_pos = (event as InputEventScreenDrag).position
		has_pos = true
	if not has_pos or _container.size.x <= 0.0:
		return
	var factor := Vector2(UI_VIEWPORT_SIZE) / _container.size
	var mapped := local_pos * factor
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var copy := InputEventMouseButton.new()
		copy.button_index = mb.button_index
		copy.pressed = mb.pressed
		copy.position = mapped
		copy.global_position = mapped
		_ui_viewport.push_input(copy, true)
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var copy2 := InputEventMouseMotion.new()
		copy2.position = mapped
		copy2.global_position = mapped
		_ui_viewport.push_input(copy2, true)
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		var copy3 := InputEventScreenTouch.new()
		copy3.index = st.index
		copy3.pressed = st.pressed
		copy3.position = mapped
		_ui_viewport.push_input(copy3, true)
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		var copy4 := InputEventScreenDrag.new()
		copy4.index = sd.index
		copy4.position = mapped
		_ui_viewport.push_input(copy4, true)


## Slide/fade the phone in (3D mode); 2D mode is animated inside VelocityOS itself.
func show_phone() -> void:
	_open = true
	if _container == null:
		return
	_layer.visible = true
	_container.modulate.a = 0.0
	_container.position = _base_container_pos + Vector2(0.0, 48.0)
	_kill_tween()
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.set_parallel(true)
	_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_container, "modulate:a", 1.0, 0.2)
	_tween.tween_property(_container, "position", _base_container_pos, 0.24)


func hide_phone() -> void:
	_open = false
	if _container == null:
		return
	_kill_tween()
	_tween = create_tween()
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.tween_property(_container, "modulate:a", 0.0, 0.16)
	_tween.tween_callback(func() -> void: _layer.visible = false)


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()


func is_open() -> bool:
	return _open


func is_3d() -> bool:
	return mode == "3d_viewport"

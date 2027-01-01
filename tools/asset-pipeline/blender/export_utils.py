"""Shared Blender 5.3.1 helpers for the Velocity asset pipeline.

Everything here avoids removed/deprecated APIs:
  * materials are always node based (no ``use_nodes`` toggling)
  * Principled BSDF uses 5.x socket names: ``Base Color``, ``Metallic``, ``Roughness``,
    ``Coat Weight``, ``Coat Roughness``, ``Emission Color``, ``Emission Strength``
  * smooth shading uses ``mesh.polygons.foreach_set("use_smooth", ...)`` plus
    ``bmesh`` sharp edges by angle (Auto Smooth no longer exists)
  * weighted normals come from the WEIGHTED_NORMAL modifier applied before export
"""

from __future__ import annotations

import math
import os
from typing import Iterable, Sequence

import bmesh
import bpy
from mathutils import Matrix, Vector


# --------------------------------------------------------------------------- scene

def reset_scene() -> None:
    """Start from a completely empty factory scene."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for block_list in (bpy.data.meshes, bpy.data.materials, bpy.data.cameras, bpy.data.lights):
        for block in list(block_list):
            if block.users == 0:
                block_list.remove(block)


def ensure_collection(name: str, parent: bpy.types.Collection | None = None) -> bpy.types.Collection:
    coll = bpy.data.collections.get(name)
    if coll is None:
        coll = bpy.data.collections.new(name)
        (parent or bpy.context.scene.collection).children.link(coll)
    return coll


def link_object(obj: bpy.types.Object, collection: bpy.types.Collection | None = None) -> bpy.types.Object:
    (collection or bpy.context.scene.collection).objects.link(obj)
    return obj


def new_empty(name: str, location=(0.0, 0.0, 0.0), parent: bpy.types.Object | None = None,
              collection: bpy.types.Collection | None = None) -> bpy.types.Object:
    obj = bpy.data.objects.new(name, None)
    obj.empty_display_size = 0.15
    obj.location = Vector(location)
    link_object(obj, collection)
    if parent is not None:
        obj.parent = parent
    return obj


# --------------------------------------------------------------------------- materials

def make_material(
    name: str,
    base_color: Sequence[float] = (0.5, 0.5, 0.5, 1.0),
    metallic: float = 0.0,
    roughness: float = 0.5,
    coat_weight: float = 0.0,
    coat_roughness: float = 0.03,
    emission_color: Sequence[float] | None = None,
    emission_strength: float = 0.0,
    alpha: float = 1.0,
    transmission: float = 0.0,
    ior: float = 1.5,
) -> bpy.types.Material:
    """Create a Principled BSDF material using Blender 5.x socket names."""
    mat = bpy.data.materials.get(name)
    if mat is not None:
        return mat
    mat = bpy.data.materials.new(name)
    # Blender 5.x: materials are always node based. Only build a tree if missing
    # (avoids the deprecated `use_nodes = True` assignment).
    if mat.node_tree is None:
        mat.use_nodes = True
    tree = mat.node_tree
    bsdf = next((n for n in tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if bsdf is None:
        bsdf = tree.nodes.new("ShaderNodeBsdfPrincipled")
        out = next((n for n in tree.nodes if n.type == "OUTPUT_MATERIAL"), None)
        if out is None:
            out = tree.nodes.new("ShaderNodeOutputMaterial")
        tree.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    def set_socket(names: Iterable[str], value) -> None:
        for socket_name in names:
            socket = bsdf.inputs.get(socket_name)
            if socket is not None:
                socket.default_value = value
                return

    rgba = (base_color[0], base_color[1], base_color[2], 1.0)
    set_socket(["Base Color"], rgba)
    set_socket(["Metallic"], float(metallic))
    set_socket(["Roughness"], float(roughness))
    set_socket(["IOR"], float(ior))
    set_socket(["Coat Weight", "Clearcoat"], float(coat_weight))
    set_socket(["Coat Roughness", "Clearcoat Roughness"], float(coat_roughness))
    set_socket(["Alpha"], float(alpha))
    set_socket(["Transmission Weight", "Transmission"], float(transmission))
    if emission_color is not None:
        set_socket(["Emission Color", "Emission"], (emission_color[0], emission_color[1], emission_color[2], 1.0))
        set_socket(["Emission Strength"], float(emission_strength))

    if alpha < 0.999 or transmission > 0.0:
        mat.blend_method = "BLEND"
    mat.diffuse_color = rgba
    mat.metallic = float(metallic)
    mat.roughness = float(roughness)
    return mat


# --------------------------------------------------------------------------- meshes

def mesh_object(
    name: str,
    bm: bmesh.types.BMesh,
    material: bpy.types.Material | None = None,
    collection: bpy.types.Collection | None = None,
    parent: bpy.types.Object | None = None,
    origin: Sequence[float] | None = None,
    smooth: bool = True,
    sharp_angle_deg: float | None = 38.0,
) -> bpy.types.Object:
    """Turn a bmesh into a scene object whose geometry is translated so the
    object origin sits at `origin` (world space)."""
    bm.normal_update()
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    if origin is not None:
        origin_v = Vector(origin)
        bmesh.ops.translate(bm, verts=bm.verts[:], vec=-origin_v)
    else:
        origin_v = Vector((0.0, 0.0, 0.0))

    mesh = bpy.data.meshes.new(name + "_mesh")
    bm.to_mesh(mesh)
    bm.free()

    if smooth and len(mesh.polygons) > 0:
        mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
        if sharp_angle_deg is not None:
            # 4.1+ replacement for the removed Auto Smooth toggle: mark edges sharp by angle.
            mesh.set_sharp_from_angle(angle=math.radians(sharp_angle_deg))
    if material is not None:
        mesh.materials.append(material)
    mesh.update()

    obj = bpy.data.objects.new(name, mesh)
    obj.location = origin_v
    link_object(obj, collection)
    if parent is not None:
        obj.parent = parent
    return obj


def bm_add_faces(bm: bmesh.types.BMesh, verts: Sequence[bmesh.types.BMVert], quads: Sequence[Sequence[int]],
                 material_index: int = 0) -> list:
    """Create faces from a global vertex list and index tuples."""
    created = []
    for idx in quads:
        try:
            face = bm.faces.new([verts[i] for i in idx])
            face.material_index = material_index
            created.append(face)
        except ValueError:
            pass  # duplicate face, skip
    return created


def apply_modifier(obj: bpy.types.Object, modifier: bpy.types.Modifier) -> None:
    """Apply a modifier headlessly without relying on the active object context."""
    depsgraph = bpy.context.evaluated_depsgraph_get()
    depsgraph.update()
    eval_obj = obj.evaluated_get(depsgraph)
    new_mesh = bpy.data.meshes.new_from_object(eval_obj, preserve_all_data_layers=True, depsgraph=depsgraph)
    old_mesh = obj.data
    obj.modifiers.clear()
    obj.data = new_mesh
    if old_mesh.users == 0:
        bpy.data.meshes.remove(old_mesh)


def add_weighted_normals(obj: bpy.types.Object, keep_sharp: bool = True) -> None:
    mod = obj.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
    mod.mode = "FACE_AREA_WITH_ANGLE"
    mod.weight = 50
    mod.keep_sharp = keep_sharp
    apply_modifier(obj, mod)


def add_bevel(obj: bpy.types.Object, width: float = 0.005, segments: int = 2, angle_deg: float = 45.0) -> None:
    mod = obj.modifiers.new("Bevel", "BEVEL")
    mod.width = width
    mod.segments = segments
    mod.limit_method = "ANGLE"
    mod.angle_limit = math.radians(angle_deg)
    mod.harden_normals = False
    apply_modifier(obj, mod)


def add_boolean_difference(target: bpy.types.Object, cutter: bpy.types.Object) -> None:
    mod = target.modifiers.new("BooleanCut", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    mod.solver = "EXACT"
    mod.object = cutter
    mod.material_mode = "TRANSFER"
    apply_modifier(target, mod)


def decimate_to_max(obj: bpy.types.Object, max_tris: int) -> int:
    """Collapse-decimate a single object until it is at or under `max_tris`."""
    tris = count_tris(obj)
    if tris <= max_tris:
        return tris
    ratio = max(0.05, (max_tris / float(tris)) * 0.985)
    mod = obj.modifiers.new("Decimate", "DECIMATE")
    mod.decimate_type = "COLLAPSE"
    mod.ratio = ratio
    apply_modifier(obj, mod)
    return count_tris(obj)


# --------------------------------------------------------------------------- geometry helpers

def catmull_rom(points: Sequence[Sequence[float]], samples_per_seg: int) -> list[Vector]:
    """Open Catmull-Rom spline through 2D/3D control points (tuples)."""
    pts = [Vector(p) if len(p) == 3 else Vector((p[0], p[1], 0.0)) for p in points]
    out: list[Vector] = []
    n = len(pts)
    for i in range(n - 1):
        p0 = pts[i - 1] if i > 0 else pts[0] * 2.0 - pts[1]
        p1 = pts[i]
        p2 = pts[i + 1]
        p3 = pts[i + 2] if i + 2 < n else pts[-1] * 2.0 - pts[-2]
        for s in range(samples_per_seg):
            t = s / float(samples_per_seg)
            t2 = t * t
            t3 = t2 * t
            out.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                              + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3))
    out.append(pts[-1].copy())
    return out


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    if edge0 == edge1:
        return 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def sample_piecewise(x: float, knots: Sequence[Sequence[float]]) -> float:
    """Smooth piecewise interpolation of (x, y) knots sorted by x (smoothstep blend)."""
    if x <= knots[0][0]:
        return knots[0][1]
    for i in range(len(knots) - 1):
        x0, y0 = knots[i]
        x1, y1 = knots[i + 1]
        if x <= x1:
            t = smoothstep(x0, x1, x)
            return y0 + (y1 - y0) * t
    return knots[-1][1]


# --------------------------------------------------------------------------- cylinders / primitives

def add_cylinder_bm(bm: bmesh.types.BMesh, center: Vector, axis: Vector, radius: float, depth: float,
                    segments: int = 16, radius2: float | None = None, cap: bool = True,
                    material_index: int = 0) -> list[bmesh.types.BMVert]:
    """Create a cylinder (or cone frustum when radius2 is given) in `bm`, return its verts."""
    axis_n = axis.normalized()
    rot = Vector((0.0, 0.0, 1.0)).rotation_difference(axis_n).to_matrix().to_4x4()
    mat = Matrix.Translation(center) @ rot
    r2 = radius if radius2 is None else radius2
    created = bmesh.ops.create_cone(
        bm, cap_ends=cap, cap_tris=False, segments=segments,
        radius1=radius, radius2=r2, depth=depth, matrix=mat, calc_uvs=False,
    )
    verts = created["verts"]
    for v in verts:
        for f in v.link_faces:
            f.material_index = material_index
    return verts


def add_box_bm(bm: bmesh.types.BMesh, center: Vector, size: Vector, material_index: int = 0,
               rotation: Matrix | None = None) -> list[bmesh.types.BMVert]:
    mat = Matrix.Translation(center)
    if rotation is not None:
        mat = mat @ rotation.to_4x4()
    mat = mat @ Matrix.Diagonal((size.x, size.y, size.z, 1.0))
    created = bmesh.ops.create_cube(bm, size=1.0, matrix=mat, calc_uvs=False)
    verts = created["verts"]
    for v in verts:
        for f in v.link_faces:
            f.material_index = material_index
    return verts


def add_uv_sphere_bm(bm: bmesh.types.BMesh, center: Vector, radius: float, u_seg: int = 12, v_seg: int = 8,
                     scale: Vector | None = None, material_index: int = 0) -> list[bmesh.types.BMVert]:
    mat = Matrix.Translation(center)
    if scale is not None:
        mat = mat @ Matrix.Diagonal((scale.x, scale.y, scale.z, 1.0))
    created = bmesh.ops.create_uvsphere(bm, u_segments=u_seg, v_segments=v_seg, radius=radius, matrix=mat,
                                        calc_uvs=False)
    verts = created["verts"]
    for v in verts:
        for f in v.link_faces:
            f.material_index = material_index
    return verts


# --------------------------------------------------------------------------- measuring

def count_tris(obj: bpy.types.Object) -> int:
    if obj.type != "MESH":
        return 0
    mesh = obj.data
    mesh.calc_loop_triangles()
    return len(mesh.loop_triangles)


def count_tris_recursive(root: bpy.types.Object) -> int:
    total = 0
    if root.type == "MESH":
        total += count_tris(root)
    for child in root.children:
        total += count_tris_recursive(child)
    return total


def world_bbox(objects: Sequence[bpy.types.Object]) -> tuple[Vector, Vector]:
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    depsgraph = bpy.context.evaluated_depsgraph_get()
    for obj in objects:
        if obj.type != "MESH":
            continue
        eval_obj = obj.evaluated_get(depsgraph)
        mesh = eval_obj.to_mesh()
        for v in mesh.vertices:
            w = eval_obj.matrix_world @ v.co
            lo.x = min(lo.x, w.x); lo.y = min(lo.y, w.y); lo.z = min(lo.z, w.z)
            hi.x = max(hi.x, w.x); hi.y = max(hi.y, w.y); hi.z = max(hi.z, w.z)
        eval_obj.to_mesh_clear()
    return lo, hi


def apply_all_transforms(objects: Sequence[bpy.types.Object]) -> None:
    for obj in objects:
        if obj.type != "MESH":
            continue
        mesh = obj.data
        mat = obj.matrix_world.copy()
        if obj.parent is None:
            mesh.transform(mat)
            obj.matrix_world = Matrix.Identity(4)
        else:
            # Keep parent-relative transforms (children of empties).
            obj.matrix_parent_inverse = Matrix.Identity(4)


# --------------------------------------------------------------------------- glTF export

def export_glb(path: str, extra_kwargs: dict | None = None) -> dict:
    """Export the whole scene to a single .glb with +Y up, tangents and normals.

    Returns the kwargs actually used so the build log can show which flags this
    Blender version accepts (e.g. `export_tangents`).
    """
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    rna = bpy.ops.export_scene.gltf.get_rna_type()
    supported = {p.identifier for p in rna.properties}
    wanted = {
        "filepath": path,
        "export_format": "GLB",
        "export_yup": True,
        "export_apply": True,
        "export_tangents": True,
        "export_normals": True,
        "export_texcoords": True,
        "export_materials": "EXPORT",
        "export_cameras": False,
        "export_lights": False,
        "export_extras": False,
        "export_animations": False,
        "use_selection": False,
        "export_image_format": "AUTO",
    }
    if extra_kwargs:
        wanted.update(extra_kwargs)
    used = {k: v for k, v in wanted.items() if k in supported}
    dropped = sorted(set(wanted) - set(used))
    bpy.ops.export_scene.gltf(**used)
    used["_dropped_unsupported_kwargs"] = dropped
    return used


# --------------------------------------------------------------------------- preview render

def setup_preview_world(strength: float = 0.35) -> None:
    scene = bpy.context.scene
    world = bpy.data.worlds.get("PreviewWorld")
    if world is None:
        world = bpy.data.worlds.new("PreviewWorld")
    if world.node_tree is None:
        world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg is not None:
        bg.inputs["Color"].default_value = (0.045, 0.052, 0.065, 1.0)
        bg.inputs["Strength"].default_value = strength
    scene.world = world


def add_preview_light(name: str, location: Vector, energy: float, size: float, color=(1.0, 0.97, 0.92)) -> bpy.types.Object:
    light = bpy.data.lights.new(name, "AREA")
    light.energy = energy
    light.size = size
    light.color = color
    obj = bpy.data.objects.new(name, light)
    obj.location = location
    link_object(obj)
    # Aim at the car centre.
    direction = Vector((0.0, 0.0, 0.6)) - location
    obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    return obj


def render_preview(path: str, camera_location: Vector, target: Vector, lens: float = 50.0,
                   resolution=(960, 540), samples: int = 48) -> None:
    """Render one Cycles CPU still (works headless, no GPU/display needed)."""
    scene = bpy.context.scene
    cam = bpy.data.objects.get("PreviewCam")
    if cam is None:
        cam_data = bpy.data.cameras.new("PreviewCam")
        cam = bpy.data.objects.new("PreviewCam", cam_data)
        link_object(cam)
    cam.data.lens = lens
    cam.data.clip_end = 200.0
    cam.location = camera_location
    cam.rotation_euler = (target - camera_location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam

    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    try:
        scene.cycles.denoiser = 'OPENIMAGEDENOISE'
    except Exception:
        pass
    scene.render.resolution_x = resolution[0]
    scene.render.resolution_y = resolution[1]
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = False
    scene.render.image_settings.file_format = "PNG"
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def add_preview_ground(z: float = 0.0, size: float = 40.0) -> bpy.types.Object:
    """Matte ground plane for preview renders only (never exported)."""
    mat = make_material("PreviewGround", base_color=(0.035, 0.037, 0.042, 1.0), roughness=0.72)
    bm = bmesh.new()
    s = size * 0.5
    vs = [bm.verts.new((-s, -s, z)), bm.verts.new((s, -s, z)), bm.verts.new((s, s, z)), bm.verts.new((-s, s, z))]
    bm.faces.new(vs)
    obj = mesh_object("PreviewGround", bm, mat, smooth=False)
    obj.location.z = z
    return obj

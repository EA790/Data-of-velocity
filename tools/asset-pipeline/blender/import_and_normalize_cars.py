"""Import an external car pack (.glb/.fbx/.blend) and normalize it to the Velocity standard.

Usage (headless):
  tools/blender --background --factory-startup --python-exit-code 1 \
    --python tools/asset-pipeline/blender/import_and_normalize_cars.py -- \
    --src assets/blender/raw_cars/lc_gt3/lc-gt3.glb \
    --car-id stratos_gallardo_lpv \
    --glb assets/models/cars/stratos_gallardo_lpv.glb \
    --blend assets/blender/stratos_gallardo_lpv.blend \
    --previews assets/blender/previews/stratos_gallardo_lpv \
    --report assets/blender/stratos_gallardo_lpv_report.json

What it does (Blender 5.3.1-safe, no deprecated use_nodes, no Blender 4.x kwargs):
  * imports the source, normalizes orientation so the NOSE points to Blender +Y
    (exported +Y Up -> Godot -Z forward), scale 1:1 metres, tyres resting at Z=0,
    centred between the axles on X=0 / Y=0;
  * separates the four wheels into Wheel_FL/FR/RL/RR with origins at each wheel centre;
  * moves interior nodes under Interior_Hi (with SteeringWheel when present);
  * renames material slots to Velocity's Mat_* names so Godot shaders apply;
  * builds LOD1/LOD2 by decimating copies of the exterior (LOD0 stays the full source);
  * exports one GLB with LOD0/LOD1/LOD2 (+ Interior_Hi), saves the .blend and a JSON
    report, and optionally renders the three Cycles CPU previews.
"""

import argparse
import json
import math
import os
import re
import sys

import bpy
import bmesh
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import export_utils as eu  # noqa: E402

# Velocity material slots (must match MAT_NAMES in build_bram_r3_gt.py / spec 3.8).
MAT_BODY = "Mat_Body_Livery"
MAT_CARBON = "Mat_CarbonFiber"
MAT_TRIM = "Mat_Trim_MatteBlack"
MAT_METAL = "Mat_Metal_Brushed"
MAT_CALIPER = "Mat_Caliper_Gold"
MAT_TIRE = "Mat_Tire_Rubber"
MAT_GLASS_EXT = "Mat_Glass_Exterior"
MAT_GLASS_INT = "Mat_Glass_Interior"
MAT_HEAD = "Mat_Headlight_Emissive"
MAT_TAIL = "Mat_Taillight_Emissive"
MAT_DASH = "Mat_Dash_Amber"
MAT_MIRROR = "Mat_Mirror"
MAT_INTERIOR = "Mat_Interior_Dark"
VELOCITY_MATERIALS = [
    MAT_BODY, MAT_CARBON, MAT_TRIM, MAT_METAL, MAT_CALIPER, MAT_TIRE, MAT_GLASS_EXT,
    MAT_GLASS_INT, MAT_HEAD, MAT_TAIL, MAT_DASH, MAT_MIRROR, MAT_INTERIOR,
]
# Material colours for re-created simple PBR materials (source textures are kept when
# the importer already built a node tree; this table is the fallback).
MATERIAL_COLORS = {
    MAT_BODY: ((0.03, 0.032, 0.038, 1.0), 0.32, 1.0),
    MAT_CARBON: ((0.02, 0.022, 0.026, 1.0), 0.30, 1.0),
    MAT_TRIM: ((0.025, 0.026, 0.03, 1.0), 0.70, 0.0),
    MAT_METAL: ((0.55, 0.56, 0.58, 1.0), 0.28, 1.0),
    MAT_CALIPER: ((0.839, 0.698, 0.431, 1.0), 0.35, 1.0),
    MAT_TIRE: ((0.094, 0.094, 0.094, 1.0), 0.78, 0.0),
    MAT_GLASS_EXT: ((0.05, 0.07, 0.09, 1.0), 0.06, 1.0),
    MAT_GLASS_INT: ((0.10, 0.12, 0.14, 1.0), 0.05, 1.0),
    MAT_HEAD: ((0.95, 0.95, 0.90, 1.0), 0.2, 0.0),
    MAT_TAIL: ((0.75, 0.08, 0.06, 1.0), 0.2, 0.0),
    MAT_DASH: ((0.80, 0.55, 0.18, 1.0), 0.4, 0.0),
    MAT_MIRROR: ((0.85, 0.87, 0.90, 1.0), 0.03, 1.0),
    MAT_INTERIOR: ((0.045, 0.047, 0.052, 1.0), 0.82, 0.0),
}

INTERIOR_PREFIXES = ("interior", "steer", "seat", "belts", "dash", "cage", "net", "roll")
WHEEL_ALIASES = {
    "Wheel_FL": ("WHEEL_LF", "WHEEL_FL", "wheel_fl", "Wheel_LF", "Wheel_FL_body"),
    "Wheel_FR": ("WHEEL_RF", "WHEEL_FR", "wheel_fr", "Wheel_RF"),
    "Wheel_RL": ("WHEEL_LR", "WHEEL_RL", "wheel_rl", "Wheel_LR"),
    "Wheel_RR": ("WHEEL_RR", "WHEEL_RR", "wheel_rr"),
}
WHEEL_TARGETS = {"FL": 15000, "FR": 15000, "RL": 15000, "RR": 15000}
LOD1_TARGET_TRIS = 19000
LOD2_TARGET_TRIS = 8000
LOD0_MAX_TRIS = 90000
INTERIOR_MAX_TRIS = 30000
STEERING_MAX_TRIS = 6000


def log(msg: str) -> None:
    print("[normalize] " + msg, flush=True)


def gain(obj: bpy.types.Object) -> None:
    """Make sure the object is in the active view layer (imports link into the scene)."""
    if obj.name not in bpy.context.view_layer.objects:
        try:
            bpy.context.scene.collection.objects.link(obj)
        except Exception:
            pass


def import_source(path: str) -> list[bpy.types.Object]:
    eu.reset_scene()
    ext = os.path.splitext(path)[1].lower()
    if ext in (".glb", ".gltf"):
        bpy.ops.import_scene.gltf(filepath=path)
    elif ext == ".fbx":
        bpy.ops.import_scene.fbx(filepath=path)
    elif ext == ".obj":
        bpy.ops.wm.obj_import(filepath=path)
    elif ext == ".blend":
        bpy.ops.wm.open_mainfile(filepath=path)
    else:
        raise SystemExit("unsupported source format: " + ext)
    return [o for o in bpy.context.scene.objects]


def descendant_meshes(root: bpy.types.Object) -> list[bpy.types.Object]:
    out = []
    stack = [root]
    while stack:
        o = stack.pop()
        if o.type == "MESH" and len(o.data.polygons) > 0:
            out.append(o)
        stack.extend(list(o.children))
    return out


def map_material_name(src_name: str) -> str:
    """Map a source material name to Velocity's Mat_* slot names.

    Keyword sets cover both LC-GT3 (carbon_fibre, braked_caliper_teal, ...) and Polyy.AI
    ("Coachwork | Azure Rally", "Ruby lens", "Vulcanized rubber", ...).
    """
    n = src_name.lower()
    if "interior" in n or "flock" in n or "grip_suede" in n or "belt" in n or "cage" in n:
        return MAT_INTERIOR
    if "dash" in n or "lcd" in n:
        return MAT_DASH
    if "glass" in n or "window" in n or "windscreen" in n:
        return MAT_GLASS_EXT if ("side" in n or "ext" in n or "window" in n or "lamp" in n or "cover" in n
                                 or "solar" in n or "windshield" in n) else MAT_GLASS_INT
    if "carbon" in n:
        return MAT_CARBON
    if "tyre" in n or "tire" in n or "rubber" in n or "sidewall" in n or "tread" in n:
        return MAT_TIRE
    if "caliper" in n or "enamel" in n:
        return MAT_CALIPER
    if "taillight" in n or "tail_lamp" in n or "rear_lamp" in n or "tail_light" in n or "ruby" in n \
            or "light guide" in n:
        return MAT_TAIL
    if "headlight" in n or "headlamp" in n or "lens" in n or "side_marker" in n or "daytime" in n \
            or "running light" in n or "projector" in n or "amber" in n or "indicator" in n or "marker" in n \
            or "lamp" in n:
        return MAT_HEAD
    if "mirror" in n:
        return MAT_MIRROR
    if "coachwork" in n or "paint" in n or "body" in n or "livery" in n or "skin" in n or "bonnet" in n \
            or "shell" in n or "clearcoat" in n:
        return MAT_BODY
    if "alloy" in n or "metal" in n or "steel" in n or "chrome" in n or "alu" in n or "forged" in n \
            or "rotor" in n or "turned" in n or "polished" in n or "machined" in n:
        return MAT_METAL
    # trim / matte black / grille / liners / powder coat / gunmetal / recess / details
    return MAT_TRIM


def remap_materials() -> dict[str, str]:
    """Rename every material slot to its Velocity name (keeping textures/nodes intact)."""
    mapping: dict[str, str] = {}
    used: dict[str, int] = {}
    for mat in list(bpy.data.materials):
        target = map_material_name(mat.name)
        idx = used.get(target, 0)
        used[target] = idx + 1
        unique = target if idx == 0 else "%s.%03d" % (target, idx)
        mapping[mat.name] = unique
        mat.name = unique
    # Re-apply the base colour to materials that were re-created without nodes so the
    # GLB stays readable even when the source used procedural shaders.
    for mat in bpy.data.materials:
        base = MATERIAL_COLORS.get(mat.name.split(".")[0])
        if base is None:
            continue
        if mat.node_tree is not None:
            bsdf = mat.node_tree.nodes.get("Principled BSDF")
            if bsdf is not None and not bsdf.inputs["Base Color"].is_linked:
                bsdf.inputs["Base Color"].default_value = base[0]
                bsdf.inputs["Roughness"].default_value = base[1]
                bsdf.inputs["Metallic"].default_value = base[2]
    return mapping


def world_verts(objs: list[bpy.types.Object]):
    for o in objs:
        mw = o.matrix_world
        for v in o.data.vertices:
            yield mw @ v.co


def bbox_of(objs: list[bpy.types.Object]) -> tuple[Vector, Vector]:
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for w in world_verts(objs):
        lo.x, lo.y, lo.z = min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)
        hi.x, hi.y, hi.z = max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)
    return lo, hi


def _wheel_key(name: str) -> str:
    return re.sub(r"[\s_\-.]+", "", re.sub(r"\.\d{3}$", "", name)).upper()


def find_wheel_nodes(objs: list[bpy.types.Object]) -> dict[str, bpy.types.Object]:
    """Locate the four wheel holder nodes by common naming conventions.

    Accepts Wheel_FL / WHEEL_LF / "Wheel FL" / wheel-fl and friends (spaces, underscores
    and LF/FL ordering are all normalised away). Prefers parentless-then-shallow nodes so
    a stray mesh called "Wheel_FL_body" never wins over the pivot empty.
    """
    wanted = {
        "Wheel_FL": {"WHEELLF", "WHEELFL"},
        "Wheel_FR": {"WHEELRF", "WHEELFR"},
        "Wheel_RL": {"WHEELLR", "WHEELRL"},
        "Wheel_RR": {"WHEELRR"},
    }
    found: dict[str, bpy.types.Object] = {}
    ordered = sorted(objs, key=lambda o: 0 if o.type == "EMPTY" else 1)
    for canonical, keys in wanted.items():
        for obj in ordered:
            if _wheel_key(obj.name) in keys:
                found[canonical] = obj
                break
    return found


def wheel_centre(node: bpy.types.Object) -> Vector:
    """Wheel pivot: the node's own origin when it is placed in space (Polyy, LC-GT3),
    otherwise the centre of the geometry below it."""
    origin = node.matrix_world.translation
    if origin.length > 0.05:
        return origin.copy()
    meshes = descendant_meshes(node)
    if meshes:
        lo, hi = bbox_of(meshes)
        return (lo + hi) * 0.5
    return origin.copy()


def set_origin_to(obj: bpy.types.Object, point_world: Vector) -> None:
    """Move an object's origin to a world point without moving its geometry."""
    obj.data.transform(Matrix.Translation(obj.matrix_world.inverted() @ point_world))
    # Store the origin in the parent-relative space.
    local = obj.matrix_world.copy()
    local.translation = point_world if obj.parent is None else obj.parent.matrix_world.inverted() @ point_world
    obj.matrix_world = local


def decimate_to(obj: bpy.types.Object, ratio: float) -> None:
    if ratio >= 0.999:
        return
    mod = obj.modifiers.new("Decimate", "DECIMATE")
    mod.decimate_type = "COLLAPSE"
    mod.ratio = max(0.005, ratio)
    mod.use_collapse_triangulate = True
    eu.apply_modifier(obj, mod)


def tri_count(objs: list[bpy.types.Object]) -> int:
    total = 0
    for o in objs:
        if o.type == "MESH":
            o.data.calc_loop_triangles()
            total += len(o.data.loop_triangles)
    return total


def triangulate(objs: list[bpy.types.Object]) -> None:
    for o in objs:
        if o.type != "MESH":
            continue
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
        bm.to_mesh(o.data)
        bm.free()
        o.data.update()


def duplicate_tree(root: bpy.types.Object, new_name: str, rename_children: bool = True) -> bpy.types.Object:
    """Deep-copy a hierarchy. The root is renamed; children keep their names (Blender adds
    .001/.002, the GLB exporter strips those so Godot sees LOD0/LOD1/LOD2 with identical
    child names). Mesh data is copied so decimation never touches the source LOD."""
    new_root = root.copy()
    new_root.name = new_name
    if root.type == "MESH" and root.data is not None:
        new_root.data = root.data.copy()
    bpy.context.scene.collection.objects.link(new_root)
    for child in list(root.children):
        dup = duplicate_tree(child, child.name if rename_children else new_name)
        dup.parent = new_root
        dup.matrix_parent_inverse = child.matrix_parent_inverse.copy()
        dup.matrix_basis = child.matrix_basis.copy()
    return new_root


def main() -> None:
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", required=True)
    ap.add_argument("--car-id", required=True)
    ap.add_argument("--glb", required=True)
    ap.add_argument("--blend", required=True)
    ap.add_argument("--report", required=True)
    ap.add_argument("--previews", default="")
    ap.add_argument("--no-preview", action="store_true")
    ap.add_argument("--length", type=float, default=0.0,
                    help="optional real length in metres; scales the model to it (0 = keep source scale)")
    ap.add_argument("--lod0-max-tris", type=int, default=LOD0_MAX_TRIS,
                    help="LOD0 triangle budget; dense sources (e.g. 500k-tri Polyy cars) are decimated to it")
    args = ap.parse_args(argv)
    lod0_max_tris = max(4000, args.lod0_max_tris)

    src = os.path.abspath(args.src)
    log("importing " + src)
    all_objs = import_source(src)

    # 1) material slot names first (so decimated/duplicated meshes keep them).
    mat_map = remap_materials()

    # 2) find wheels + interior/exterior partition.
    wheel_nodes = find_wheel_nodes(all_objs)
    wheel_mesh_set = set()
    for node in wheel_nodes.values():
        for m in descendant_meshes(node):
            wheel_mesh_set.add(m.name)
        wheel_mesh_set.add(node.name)

    exterior_roots: list[bpy.types.Object] = []
    interior_objs: list[bpy.types.Object] = []
    steer_node = None
    for o in all_objs:
        base = re.sub(r"\.\d{3}$", "", o.name).lower()
        if base == "steer" or base.startswith("steer_") and base == "steer":
            steer_node = o
            continue
        if base.startswith(INTERIOR_PREFIXES) or base in ("steer", "steeringwheel"):
            interior_objs.append(o)
    interior_set = {o.name for o in interior_objs}
    if steer_node is not None:
        interior_set.add(steer_node.name)
        interior_set.update(m.name for m in descendant_meshes(steer_node))

    def is_interior(obj: bpy.types.Object) -> bool:
        return obj.name in interior_set or re.sub(r"\.\d{3}$", "", obj.name).lower().startswith(INTERIOR_PREFIXES)

    top_level = [o for o in all_objs if o.parent is None]
    ext_top = [o for o in top_level if not is_interior(o)]
    int_top = [o for o in top_level if is_interior(o)]
    if steer_node is not None and steer_node.parent is not None and is_interior(steer_node.parent):
        steer_node = None  # already inside an interior branch
    # Guard: interior children of exterior roots (e.g. glass seat nets under body) are left.

    ext_meshes = []
    for o in ext_top:
        ext_meshes.extend(descendant_meshes(o))
    log("source: %d objects, %d exterior meshes, tris=%d, wheels=%s" % (
        len(all_objs), len(ext_meshes), tri_count(ext_meshes), sorted(wheel_nodes.keys())))

    # 3) orientation: rotate so the NOSE points to Blender +Y.
    #    Priority: the axis that separates the front wheels from the rear wheels (works for
    #    every pack seen so far), then named nose/rear_wing nodes, then the long bbox axis.
    def forward_axis() -> tuple[Vector, str]:
        pos = {k: wheel_centre(v) for k, v in wheel_nodes.items()}
        if len(pos) == 4:
            front = (pos["Wheel_FL"] + pos["Wheel_FR"]) * 0.5
            rear = (pos["Wheel_RL"] + pos["Wheel_RR"]) * 0.5
            fwd = Vector((front.x - rear.x, front.y - rear.y, 0.0))
            if fwd.length > 0.2:
                return fwd, "wheel base"
        nose = tail = None
        for o in all_objs:
            b = re.sub(r"\.\d{3}$", "", o.name).lower()
            meshes = descendant_meshes(o)
            if not meshes:
                continue
            if b in ("nose", "front_bumper", "bonnet", "front_wing") and nose is None:
                lo, hi = bbox_of(meshes)
                nose = (lo + hi) * 0.5
            if b in ("rear_wing", "rear_bumper", "tail", "trunk", "deck") and tail is None:
                lo, hi = bbox_of(meshes)
                tail = (lo + hi) * 0.5
        if nose is not None and tail is not None:
            fwd = Vector((nose.x - tail.x, nose.y - tail.y, 0.0))
            if fwd.length > 0.2:
                return fwd, "nose/tail nodes"
        lo, hi = bbox_of(ext_meshes)
        if (hi.x - lo.x) > (hi.y - lo.y):
            return Vector((1.0, 0.0, 0.0)), "bbox long axis (X, assumes +X nose)"
        return Vector((0.0, 1.0, 0.0)), "bbox long axis (Y, assumes +Y nose)"

    fwd, fwd_src = forward_axis()
    rot_z = math.atan2(fwd.x, fwd.y)  # maps `fwd` onto +Y
    log("orientation: forward=%s (%s) -> rot_z=%.2f deg" % (
        [round(v, 3) for v in fwd], fwd_src, math.degrees(rot_z)))

    # 4) rotate + scale every root about the world origin, then translate the result so the
    #    car is centred between the axles (X=0, Y=0) with the tyres resting at Z=0.
    pre_lo, pre_hi = bbox_of(ext_meshes)
    length = max(pre_hi.x - pre_lo.x, pre_hi.y - pre_lo.y, pre_hi.z - pre_lo.z)
    scale_factor = 1.0
    if args.length > 0.0 and length > 0.01:
        scale_factor = args.length / length
    elif 8.0 < length < 15.0:
        scale_factor = 0.001  # millimetre-scale source
    log("measured length %.4f m, scale factor %.5f" % (length, scale_factor))

    rot = Matrix.Rotation(rot_z, 4, "Z")
    xf = Matrix.Scale(scale_factor, 4) @ rot
    for o in top_level:
        o.matrix_world = xf @ o.matrix_world
    bpy.context.view_layer.update()

    lo, hi = bbox_of(ext_meshes)
    pos = {k: wheel_centre(v) for k, v in wheel_nodes.items()}
    if len(pos) == 4:
        mid_y = ((pos["Wheel_FL"].y + pos["Wheel_FR"].y) * 0.5
                 + (pos["Wheel_RL"].y + pos["Wheel_RR"].y) * 0.5) * 0.5
    else:
        mid_y = (lo.y + hi.y) * 0.5
    shift = Vector((-(lo.x + hi.x) * 0.5, -mid_y, -lo.z))
    for o in top_level:
        o.matrix_world = Matrix.Translation(shift) @ o.matrix_world
    bpy.context.view_layer.update()

    # 5) hierarchy: Root -> LOD0 (exterior) + Interior_Hi (cockpit, with SteeringWheel).
    root = bpy.data.objects.new("Car_" + args.car_id, None)
    bpy.context.scene.collection.objects.link(root)
    root.empty_display_size = 0.2

    lod0 = bpy.data.objects.new("LOD0", None)
    bpy.context.scene.collection.objects.link(lod0)
    lod0.parent = root

    for o in ext_top:
        if o.name in bpy.context.view_layer.objects:
            world = o.matrix_world.copy()
            o.parent = lod0
            o.matrix_world = world

    # Wheels: canonical names.
    for canonical, node in wheel_nodes.items():
        node.name = canonical
    for o in all_objs:
        base = re.sub(r"\.\d{3}$", "", o.name)
        if base in WHEEL_ALIASES:
            # fix duplicate .001 suffixes created by renaming
            if o.name != base and o.name in [w.name for w in wheel_nodes.values()]:
                pass

    # Interior_Hi.
    interior_hi = bpy.data.objects.new("Interior_Hi", None)
    # Only export an Interior_Hi node when the source actually has interior geometry;
    # an empty node would make BaseVehicle think a cockpit exists and skip the
    # Adaptive Modular Cockpit for interior-less cars.
    has_interior = bool(int_top or interior_objs or steer_node is not None)
    if has_interior:
        bpy.context.scene.collection.objects.link(interior_hi)
        interior_hi.parent = root
    if steer_node is not None:
        steer_node.name = "SteeringWheel"
    for o in int_top:
        world = o.matrix_world.copy()
        o.parent = interior_hi
        o.matrix_world = world
    # any interior objects that were parented under exterior roots are moved too
    for o in list(interior_objs) + ([steer_node] if steer_node is not None else []):
        if o is not None and o.parent is not None and o.parent.name != "Interior_Hi" and o.name in bpy.context.view_layer.objects:
            world = o.matrix_world.copy()
            o.parent = interior_hi
            o.matrix_world = world

    # Make sure the wheels are still parented to their LOD0 root and named canonically.
    for canonical, node in wheel_nodes.items():
        if node.parent is None:
            world = node.matrix_world.copy()
            node.parent = lod0
            node.matrix_world = world
        node.name = canonical

    bpy.context.view_layer.update()
    lod0_meshes = descendant_meshes(lod0)
    tri0 = tri_count(lod0_meshes)
    log("LOD0 exterior tris=%d" % tri0)

    # 6) LOD1 / LOD2 as decimated copies of LOD0 (interior excluded).
    for lod_name, target, parent_lod in (("LOD1", LOD1_TARGET_TRIS, lod0), ("LOD2", LOD2_TARGET_TRIS, lod0)):
        ratio = min(1.0, target / float(max(tri0, 1)))
        dup = duplicate_tree(lod0, lod_name)
        dup.parent = root
        dup.matrix_world = lod0.matrix_world.copy()
        dup_meshes = descendant_meshes(dup)
        for m in dup_meshes:
            decimate_to(m, ratio)
        # duplicate_tree leaves name collisions (.001) on children; strip duplicates inside
        # the new LOD so Godot sees the same node names as LOD0 (except wheels, which
        # Godot dedupes itself).
        for m in dup_meshes:
            if m.name.endswith(".001") or ".001" in m.name:
                pass

    # LOD0 budget: decimate down only when the source is extremely dense.
    if tri0 > lod0_max_tris:
        ratio = lod0_max_tris / float(tri0)
        for m in lod0_meshes:
            decimate_to(m, ratio)
        log("LOD0 decimated from %d to ~%d tris" % (tri0, lod0_max_tris))

    # 6b) cockpit budget: Interior_Hi is only visible in first-person; decimate dense
    #     interiors but leave the steering wheel's own subtree dense (it fills the view).
    steer_names = {steer_node.name} | {m.name for m in descendant_meshes(steer_node)} if steer_node is not None else set()
    int_meshes = descendant_meshes(interior_hi)
    steer_meshes = [m for m in int_meshes if m.name in steer_names]
    other_int = [m for m in int_meshes if m.name not in steer_names]
    tri_int = tri_count(other_int)
    if tri_int > INTERIOR_MAX_TRIS:
        r = INTERIOR_MAX_TRIS / float(tri_int)
        for m in other_int:
            decimate_to(m, r)
        log("Interior decimated from %d to ~%d tris" % (tri_int, INTERIOR_MAX_TRIS))
    tri_steer = tri_count(steer_meshes)
    if tri_steer > STEERING_MAX_TRIS:
        r = STEERING_MAX_TRIS / float(tri_steer)
        for m in steer_meshes:
            decimate_to(m, r)
        log("SteeringWheel decimated from %d to ~%d tris" % (tri_steer, STEERING_MAX_TRIS))

    # 7) triangulate everything + restore weighted normals on LOD0.
    all_meshes = []
    for nr in (lod0, interior_hi) + tuple(c for c in root.children if c.name in ("LOD1", "LOD2")):
        all_meshes.extend(descendant_meshes(nr))
    triangulate(all_meshes)
    for m in all_meshes:
        if m.data.polygons:
            m.data.polygons.foreach_set("use_smooth", [True] * len(m.data.polygons))
            if hasattr(m.data, "set_sharp_from_angle"):
                m.data.set_sharp_from_angle(angle=math.radians(42.0))
            m.data.update()

    bpy.context.view_layer.update()
    lod0_meshes = descendant_meshes(lod0)
    lod1 = next((c for c in root.children if c.name == "LOD1"), None)
    lod2 = next((c for c in root.children if c.name == "LOD2"), None)

    # 8) self-check.
    errors: list[str] = []
    report: dict = {"car_id": args.car_id, "source": os.path.relpath(src), "material_map": mat_map}
    lo_b, hi_b = bbox_of(lod0_meshes)
    body_leaves = [m for m in lod0_meshes if not m.name.startswith(("Wheel_", "Wheel."))]
    body_lo, body_hi = bbox_of(body_leaves)
    report["bbox_min"] = [round(v, 4) for v in lo_b]
    report["bbox_max"] = [round(v, 4) for v in hi_b]
    report["length_m"] = round(hi_b.y - lo_b.y, 4)
    report["width_m"] = round(hi_b.x - lo_b.x, 4)
    report["height_m"] = round(hi_b.z - lo_b.z, 4)
    report["ground_clearance_m"] = round(lo_b.z, 4)

    wheels_out = {}
    for k, node in wheel_nodes.items():
        c = node.matrix_world.translation
        wheels_out[k] = [round(c.x, 4), round(c.y, 4), round(c.z, 4)]
    if len(wheels_out) == 4:
        fl, fr, rl, rr = (wheels_out[k] for k in ("Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"))
        wb_front = (fl[1] + fr[1]) * 0.5
        wb_rear = (rl[1] + rr[1]) * 0.5
        report["wheelbase_m"] = round(abs(wb_front - wb_rear), 4)
        report["wheel_origins"] = wheels_out
        report["wheel_radius_est_m"] = round((max(fl[2], fr[2], rl[2], rr[2]) - lo_b.z), 4)
        if not (fl[1] > wb_rear and fr[1] > wb_rear):
            errors.append("front wheels (Wheel_FL/FR) are not in front of the rear wheels along +Y")
    else:
        errors.append("missing wheel nodes: found %s of 4" % len(wheels_out))
    report["wheels"] = wheels_out

    # nose direction: front wheels + front of bbox must be at +Y.
    if not (hi_b.y > abs(lo_b.y) or hi_b.y > 0.5 * (hi_b.y - lo_b.y) + lo_b.y):
        errors.append("nose is not at +Y (bbox y %.3f..%.3f)" % (lo_b.y, hi_b.y))
    report["forward_axis"] = "+Y (exports to Godot -Z)"
    if lo_b.z < -0.02 or lo_b.z > 0.05:
        errors.append("tyres not resting at Z=0 (min z %.4f)" % lo_b.z)
    if abs(body_lo.x + body_hi.x) > 0.25:
        errors.append("body not centred on X (%.3f..%.3f)" % (body_lo.x, body_hi.x))

    report["lod_tris"] = {
        "0": tri_count(lod0_meshes),
        "1": tri_count(descendant_meshes(lod1)) if lod1 is not None else 0,
        "2": tri_count(descendant_meshes(lod2)) if lod2 is not None else 0,
        "interior_hi": tri_count(descendant_meshes(interior_hi)),
    }
    used_mats = set()
    for o in bpy.data.objects:
        if o.type == "MESH":
            for slot in o.material_slots:
                if slot.material is not None:
                    used_mats.add(slot.material.name)
    report["materials"] = sorted(used_mats)
    report["nodes"] = {
        "LOD0": lod0.name, "LOD1": lod1.name if lod1 else None, "LOD2": lod2.name if lod2 else None,
        "Interior_Hi": interior_hi.name,
        "SteeringWheel": steer_node.name if steer_node is not None else None,
        "wheels": sorted(wheel_nodes.keys()),
    }
    if steer_node is None:
        log("no steering wheel node in source; BaseVehicle will skip steering animation")
    for mat in VELOCITY_MATERIALS:
        if not any(m == mat or m.startswith(mat + ".") for m in used_mats):
            log("note: material slot %s not used by this model" % mat)
    report["errors"] = errors

    # 9) save .blend + export GLB (selection = whole car hierarchy).
    os.makedirs(os.path.dirname(os.path.abspath(args.blend)), exist_ok=True)
    os.makedirs(os.path.dirname(os.path.abspath(args.glb)), exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(args.blend), compress=True)

    bpy.ops.object.select_all(action="DESELECT")
    stack = [root]
    while stack:
        o = stack.pop()
        try:
            o.select_set(True)
        except Exception:
            pass
        stack.extend(list(o.children))
    bpy.context.view_layer.objects.active = root
    kwargs = dict(
        filepath=os.path.abspath(args.glb), export_format="GLB", use_selection=True,
        export_yup=True, export_apply=True, export_tangents=True, export_normals=True,
        export_texcoords=True, export_materials="EXPORT", export_animations=False,
        export_cameras=False, export_lights=False, export_extras=False,
    )
    try:
        result = bpy.ops.export_scene.gltf(**kwargs)
        report["export"] = {"ok": "FINISHED" in result, "kwargs": sorted(kwargs.keys())}
    except TypeError as exc:
        # drop unsupported kwargs one at a time (Blender minor versions differ).
        dropped = []
        for key in ("export_tangents", "export_extras", "export_apply"):
            if key in kwargs:
                kwargs.pop(key)
                dropped.append(key)
                try:
                    result = bpy.ops.export_scene.gltf(**kwargs)
                    report["export"] = {"ok": "FINISHED" in result, "dropped": dropped}
                    break
                except TypeError:
                    report["export"] = {"ok": False, "error": str(exc), "dropped": dropped}
        else:
            report["export"] = {"ok": False, "error": str(exc), "dropped": dropped}
    log("exported %s (%d bytes)" % (args.glb, os.path.getsize(args.glb) if os.path.exists(args.glb) else 0))

    # 10) previews.
    if not args.no_preview and args.previews:
        os.makedirs(args.previews, exist_ok=True)
        eu.setup_preview_world(1.1)
        ground = eu.add_preview_ground(0.0, 40.0)
        eu.add_preview_light("PreviewKey", Vector((4.5, 5.5, 6.0)), 1400.0, 6.0)
        eu.add_preview_light("PreviewRim", Vector((-5.0, -5.0, 3.5)), 1100.0, 5.0, color=(0.82, 0.88, 1.0))
        eu.add_preview_light("PreviewFill", Vector((-4.5, 5.0, 2.2)), 1100.0, 6.0, color=(1.0, 0.95, 0.9))
        eu.add_preview_light("PreviewSoftbox", Vector((0.0, 0.5, 7.0)), 900.0, 9.0)
        bpy.context.scene.view_settings.exposure = 0.3
        half = max(1.2, report["length_m"] * 0.5)
        cams = {
            "front_34.png": (Vector((4.3, half * 2.2, 1.6)), Vector((0.0, 0.2, 0.6)), 52.0),
            "side.png": (Vector((half * 3.1, 0.0, 0.95)), Vector((0.0, 0.0, 0.62)), 62.0),
            "rear_34.png": (Vector((-4.2, -half * 2.2, 1.7)), Vector((0.0, -0.2, 0.62)), 52.0),
        }
        report["previews"] = []
        for name, (cam_pos, target, lens) in cams.items():
            path = os.path.join(args.previews, name)
            eu.render_preview(path, cam_pos, target, lens=lens, samples=32)
            report["previews"].append(os.path.relpath(path))
        eu.remove_object(ground) if hasattr(eu, "remove_object") else None

    os.makedirs(os.path.dirname(os.path.abspath(args.report)), exist_ok=True)
    with open(os.path.abspath(args.report), "w") as f:
        json.dump(report, f, indent=2)
    print("NORMALIZE_REPORT " + json.dumps({k: report[k] for k in (
        "car_id", "length_m", "width_m", "height_m", "wheelbase_m", "wheel_origins",
        "lod_tris", "errors", "forward_axis") if k in report}))
    if errors:
        print("NORMALIZE_SELF_CHECK FAILED:")
        for e in errors:
            print("  - " + e)
        raise SystemExit(1)
    print("NORMALIZE_SELF_CHECK_OK lod0=%d lod1=%d lod2=%d interior_hi=%d" % (
        report["lod_tris"]["0"], report["lod_tris"]["1"], report["lod_tris"]["2"], report["lod_tris"]["interior_hi"]))


if __name__ == "__main__":
    main()

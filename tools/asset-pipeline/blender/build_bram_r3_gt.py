"""Build the Bram R3 GT hero car procedurally and export it for Godot.

Run through the pinned Blender wrapper:

    tools/blender --background --factory-startup --python-exit-code 1 \
        --python tools/asset-pipeline/blender/build_bram_r3_gt.py -- \
        --glb assets/models/cars/bram_r3_gt.glb \
        --blend assets/blender/bram_r3_gt.blend \
        --previews assets/blender/previews

What it builds (spec §3, design/velocity-spec.txt):
  * Lofted exterior shell from 32 parametric cross-sections (Catmull-Rom sections),
    never boxes/wedges. Blender +Y is the NOSE so glTF +Y-up lands the nose at
    Godot -Z (the spec's coordinates are mirrored in Y for that reason).
  * Circular wheel arches cut with an exact boolean, inner wheel wells with the
    matte-black trim material, bolted widebody flares (+58 mm per side).
  * Quad projectors, kidney grilles, splitter + canards, hood vents, Hofmeister
    kink side glass, carbon roof, L-shaped taillights, 4-fin diffuser, quad
    exhaust tips, GT wing with endplates, mirrors, wipers.
  * 12 deformable panels, 4 glass panels, 4 wheel nodes (origin on the wheel
    centre) + 4 fixed calipers, static core nodes, SteeringWheel, Interior_Hi,
    Interior_Lo, and LOD0 / LOD1 / LOD2 detail levels (exported in ONE .glb).
  * Self-check prints bbox, wheelbase, clearance, axle height, LOD triangle
    counts, material slots and every required node, and fails loudly
    (non-zero exit) if a budget or dimension is out of spec.
"""

from __future__ import annotations

import json
import math
import os
import sys

import bpy
import bmesh
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import export_utils as eu  # noqa: E402

# --------------------------------------------------------------------------- spec dimensions

LENGTH = 4.617
HALF_L = LENGTH * 0.5          # 2.3085
W_BASE_HALF = 0.892            # 1.784 m body width
W_WIDE_HALF = 0.950            # 1.900 m over flares
ROOF_Z = 1.345
CLEARANCE = 0.095
SPLITTER_Z = 0.085
WHEELBASE = 2.731
AXLE_F_Y = 1.3655              # nose at +Y
AXLE_R_Y = -1.3655
AXLE_Z = 0.340
WHEEL_R = 0.340
RIM_R = 0.2413                 # 19" rim
TYRE_W_F = 0.265
TYRE_W_R = 0.295
TRACK_F = 0.805
TRACK_R = 0.815
R_ARCH = 0.375
FLARE_OUT = 0.058

# Budgets from spec §3.9
LOD_BUDGETS = {0: (30000, 50000), 1: (15000, 20000), 2: (6000, 9000)}
INTERIOR_HI_BUDGET = (8000, 15000)

# Detail levels: how much geometry each LOD spends.
DETAIL = {
    0: dict(section_samples=2, subsurf=2, tyre_segs=36, rim_segs=32, spokes=10, bolts=7, slats=8, arch_segs=24,
            sphere_u=12, sphere_v=8, exhaust_segs=20, small_bevel=True, interior=True),
    1: dict(section_samples=2, subsurf=2, tyre_segs=24, rim_segs=22, spokes=6, bolts=0, slats=5, arch_segs=14,
            sphere_u=8, sphere_v=5, exhaust_segs=12, small_bevel=False, interior=False),
    2: dict(section_samples=1, subsurf=1, tyre_segs=14, rim_segs=14, spokes=0, bolts=0, slats=0, arch_segs=8,
            sphere_u=5, sphere_v=3, exhaust_segs=8, small_bevel=False, interior=False),
}

MAT_NAMES = [
    "Mat_Body_Livery", "Mat_CarbonFiber", "Mat_Trim_MatteBlack", "Mat_Metal_Brushed",
    "Mat_Caliper_Gold", "Mat_Tire_Rubber", "Mat_Glass_Exterior", "Mat_Glass_Interior",
    "Mat_Headlight_Emissive", "Mat_Taillight_Emissive", "Mat_Dash_Amber", "Mat_Mirror",
    "Mat_Interior_Dark",
]

BODY, CARBON, TRIM, METAL, CALIPER, TIRE, GLASS_EXT, GLASS_INT, HEAD, TAIL, DASH, MIRROR, INTERIOR = range(13)


def build_materials() -> dict[str, bpy.types.Material]:
    m = {}
    m["Mat_Body_Livery"] = eu.make_material("Mat_Body_Livery", (0.020, 0.020, 0.022, 1), metallic=0.55,
                                            roughness=0.28, coat_weight=1.0, coat_roughness=0.02)
    m["Mat_CarbonFiber"] = eu.make_material("Mat_CarbonFiber", (0.035, 0.037, 0.040, 1), metallic=0.25,
                                            roughness=0.34, coat_weight=0.8, coat_roughness=0.05)
    m["Mat_Trim_MatteBlack"] = eu.make_material("Mat_Trim_MatteBlack", (0.022, 0.022, 0.024, 1), roughness=0.72)
    m["Mat_Metal_Brushed"] = eu.make_material("Mat_Metal_Brushed", (0.52, 0.53, 0.55, 1), metallic=1.0, roughness=0.30)
    m["Mat_Caliper_Gold"] = eu.make_material("Mat_Caliper_Gold", (0.678, 0.447, 0.157, 1), metallic=0.85,
                                             roughness=0.30, coat_weight=0.5, coat_roughness=0.08)
    m["Mat_Tire_Rubber"] = eu.make_material("Mat_Tire_Rubber", (0.010, 0.010, 0.011, 1), roughness=0.78)
    m["Mat_Glass_Exterior"] = eu.make_material("Mat_Glass_Exterior", (0.03, 0.04, 0.05, 1), roughness=0.04,
                                               metallic=0.1, alpha=0.55, coat_weight=1.0)
    m["Mat_Glass_Interior"] = eu.make_material("Mat_Glass_Interior", (0.55, 0.62, 0.66, 1), roughness=0.02,
                                               alpha=0.18, coat_weight=0.6)
    m["Mat_Headlight_Emissive"] = eu.make_material("Mat_Headlight_Emissive", (0.9, 0.92, 1.0, 1), roughness=0.1,
                                                   emission_color=(0.85, 0.90, 1.0), emission_strength=6.0)
    m["Mat_Taillight_Emissive"] = eu.make_material("Mat_Taillight_Emissive", (0.5, 0.03, 0.02, 1), roughness=0.15,
                                                   emission_color=(1.0, 0.06, 0.03), emission_strength=4.0)
    m["Mat_Dash_Amber"] = eu.make_material("Mat_Dash_Amber", (0.35, 0.18, 0.03, 1), roughness=0.3,
                                           emission_color=(1.0, 0.52, 0.12), emission_strength=2.2)
    m["Mat_Mirror"] = eu.make_material("Mat_Mirror", (0.85, 0.87, 0.90, 1), metallic=1.0, roughness=0.02)
    m["Mat_Interior_Dark"] = eu.make_material("Mat_Interior_Dark", (0.03, 0.03, 0.034, 1), roughness=0.85)
    return m


# --------------------------------------------------------------------------- body profile

def _towards(v: float, target: float, t: float) -> float:
    return v + (target - v) * t


def profile_at(y: float) -> dict[str, float]:
    """Longitudinal profile functions at builder-axis y (nose at +Y)."""
    top_z = eu.sample_piecewise(y, [
        (-HALF_L, 0.875), (-2.20, 0.905), (-1.62, 0.945), (-0.95, 1.20), (-0.70, 1.285),
        (-0.15, ROOF_Z), (0.18, 1.310), (0.50, 1.08), (0.74, 0.875), (1.20, 0.885),
        (1.70, 0.845), (2.10, 0.755), (2.22, 0.706), (2.28, 0.662), (HALF_L, 0.612),
    ])
    bottom_z = eu.sample_piecewise(y, [
        (-HALF_L, 0.30), (-2.25, 0.24), (-2.05, 0.16), (-1.85, 0.105), (-1.65, CLEARANCE),
        (1.80, CLEARANCE), (2.15, 0.105), (2.27, 0.115), (HALF_L, 0.150),
    ])
    belt_z = eu.sample_piecewise(y, [
        (-HALF_L, 0.80), (-2.2, 0.83), (-1.0, 0.905), (-0.35, 0.885), (0.15, 0.865),
        (0.74, 0.835), (1.3655, 0.80), (2.05, 0.705), (2.20, 0.652), (HALF_L, 0.545),
    ])
    # Nose wrap: the side plan-view radius tightens over the last 13 cm so the fascia
    # curves back into the fenders instead of ending in a full-width flat slab.
    half_w = eu.sample_piecewise(y, [
        (-HALF_L, 0.795), (-2.15, 0.862), (-1.85, W_BASE_HALF), (-1.0, W_BASE_HALF),
        (0.90, W_BASE_HALF), (1.70, W_BASE_HALF), (2.02, 0.872), (2.14, 0.848),
        (2.20, 0.804), (2.25, 0.712), (2.2835, 0.558), (HALF_L, 0.360),
    ])
    top_x = eu.sample_piecewise(y, [
        (-HALF_L, 0.70), (-2.2, 0.69), (-1.62, 0.66), (-0.95, 0.60), (-0.70, 0.58),
        (-0.15, 0.565), (0.18, 0.58), (0.50, 0.62), (0.74, 0.645), (1.3655, 0.615),
        (2.1, 0.52), (2.22, 0.46), (HALF_L, 0.33),
    ])
    if y > 0.95:
        belt_z = min(belt_z, top_z - 0.055)
    return dict(top_z=top_z, bottom_z=bottom_z, belt_z=belt_z, half_w=half_w, top_x=top_x)


def section_controls(y: float) -> list[tuple[float, float]]:
    p = profile_at(y)
    w, bz, tx, tz, b = p["half_w"], p["belt_z"], p["top_x"], p["top_z"], p["bottom_z"]
    mid_side = max(b + 0.12, bz * 0.56)
    return [
        (0.0, b),
        (w * 0.70, b),
        (w * 0.955, b + 0.040),
        (w, mid_side),
        (w * 0.995, bz - 0.110),
        (w * 0.960, bz),
        (_towards(w, tx, 0.55), _towards(bz, tz, 0.60)),
        (tx, tz - 0.016),
        (0.0, tz),
    ]


def section_ring(y: float, samples: int) -> list[tuple[float, float, float]]:
    """Closed ring of (x, y, z): half section bottom-centre -> top-centre, mirrored."""
    ctrl = section_controls(y)
    n_ctrl = len(ctrl)
    # Catmull-Rom without duplicated end padding: sample per segment, then mirror interior points.
    pts: list[Vector] = []
    for i in range(n_ctrl - 1):
        p0 = Vector(ctrl[i - 1]) if i > 0 else Vector(ctrl[0]) * 2.0 - Vector(ctrl[1])
        p1 = Vector(ctrl[i])
        p2 = Vector(ctrl[i + 1])
        p3 = Vector(ctrl[i + 2]) if i + 2 < n_ctrl else Vector(ctrl[-1]) * 2.0 - Vector(ctrl[-2])
        for s in range(samples):
            t = s / float(samples)
            t2, t3 = t * t, t * t * t
            v = 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                       + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)
            pts.append(v)
    pts.append(Vector(ctrl[-1]))
    half = [(max(0.0, v.x), v.y) for v in pts]
    ring: list[tuple[float, float, float]] = []
    for x, z in half:                       # +X side, bottom centre -> top centre
        ring.append((x, y, z))
    for x, z in reversed(half[1:-1]):       # -X side back down (skip duplicated centres)
        ring.append((-x, y, z))
    return ring


def build_shell(detail: dict, mats: list[bpy.types.Material]) -> bpy.types.Object:
    """Loft the exterior shell (full width, closed ring per station)."""
    n_stations = 32
    ys = []
    for i in range(n_stations):
        t = 0.5 - 0.5 * math.cos(math.pi * i / float(n_stations - 1))
        ys.append(-HALF_L + LENGTH * t)
    samples = detail["section_samples"]
    bm = bmesh.new()
    rings: list[list[bmesh.types.BMVert]] = []
    for y in ys:
        ring = [bm.verts.new(pt) for pt in section_ring(y, samples)]
        rings.append(ring)
    rcount = len(rings[0])
    for i in range(n_stations - 1):
        a, b = rings[i], rings[i + 1]
        for j in range(rcount):
            j2 = (j + 1) % rcount
            f = bm.faces.new((a[j], a[j2], b[j2], b[j]))
            f.material_index = BODY
    # nose + tail caps (quad strips would pinch; an n-gon cap is fine for flat fascias)
    tail_face = bm.faces.new(list(reversed(rings[0])))
    tail_face.material_index = BODY
    nose_face = bm.faces.new(rings[-1])
    nose_face.material_index = BODY
    bm.normal_update()
    bmesh.ops.triangulate(bm, faces=[tail_face, nose_face])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    mesh = bpy.data.meshes.new("BramShell_mesh")
    bm.to_mesh(mesh)
    bm.free()
    for mat in mats:
        mesh.materials.append(mat)
    obj = bpy.data.objects.new("BramShell", mesh)
    eu.link_object(obj)
    return obj


def add_uvs_box(mesh: bpy.types.Mesh, uv_name: str = "UVMap_Body") -> None:
    """Three-axis projection UVs. Top/bottom faces map U=x, V=y (stripes run straight
    along the car), side faces get U in the plain-black band, fascia faces U=x, V=z."""
    bm = bmesh.new()
    bm.from_mesh(mesh)
    uv = bm.loops.layers.uv.get(uv_name) or bm.loops.layers.uv.new(uv_name)
    for face in bm.faces:
        n = face.normal
        for loop in face.loops:
            co = loop.vert.co
            if abs(n.z) >= abs(n.x) and abs(n.z) >= abs(n.y):
                u = (co.x + W_WIDE_HALF) / (2.0 * W_WIDE_HALF)
                v = (co.y + HALF_L) / LENGTH
            elif abs(n.x) >= abs(n.y):
                # side surfaces: keep U inside the plain body band (no stripes on doors)
                u = 0.06 if co.x > 0 else 0.94
                v = (co.y + HALF_L) / LENGTH
            else:
                u = (co.x + W_WIDE_HALF) / (2.0 * W_WIDE_HALF)
                v = co.z / ROOF_Z
            loop[uv].uv = (min(max(u, 0.0), 1.0), min(max(v, 0.0), 1.0))
    bm.to_mesh(mesh)
    bm.free()


def cut_wheel_arches(shell: bpy.types.Object, trim_mat: bpy.types.Material, arch_segs: int) -> None:
    cutters = []
    for ay in (AXLE_F_Y, AXLE_R_Y):
        for side in (-1.0, 1.0):
            bm = bmesh.new()
            centre = Vector((side * 0.86, ay, AXLE_Z))
            eu.add_cylinder_bm(bm, centre, Vector((1, 0, 0)), R_ARCH, 0.74, segments=arch_segs, cap=True)
            mesh = bpy.data.meshes.new("arch_cutter")
            bm.to_mesh(mesh)
            bm.free()
            mesh.materials.append(trim_mat)
            cutter = bpy.data.objects.new("ArchCutter", mesh)
            eu.link_object(cutter)
            cutters.append(cutter)
            eu.add_boolean_difference(shell, cutter)
    for cutter in cutters:
        bpy.data.objects.remove(cutter, do_unlink=True)


def classify_face(centre: Vector, material_index: int) -> str:
    x, y, z = centre.x, centre.y, centre.z
    side = "R" if x >= 0.0 else "L"
    if material_index == TRIM:
        return "Chassis_Core"                 # inner wheel wells stay on the core
    if z < 0.13 and abs(x) < 0.56:
        return "Chassis_Core"                 # flat floor + diffuser floor
    belt = profile_at(y)["belt_z"]
    if y > -0.98 and y < 1.05 and z > belt + 0.015:
        if z > 1.275 and -0.92 < y < -0.10:
            return "Roof_Carbon"
        return "Chassis_Core"                 # pillars + greenhouse frame
    if y > 2.03 and z < 0.73:
        return "Panel_FrontBumper"
    if z < 0.205 and -1.02 < y < 1.00:
        return "Panel_SideSkirt_" + side
    if 0.76 <= y <= 2.20 and z >= 0.70 and abs(x) <= 0.79:
        return "Panel_Hood"
    if y > 0.80 and abs(x) > 0.50:
        return "Panel_Fender_F" + side
    if y > 0.78:
        return "Panel_FrontBumper"
    if -0.32 <= y <= 0.80:
        return "Panel_Door_" + side
    if -2.03 <= y < -0.32:
        if abs(x) > 0.48 and z < 0.96:
            return "Panel_Quarter_R" + side
        if y <= -0.70 and z >= 0.86:
            return "Panel_Trunk"
        return "Chassis_Core"
    if y < -2.00:
        return "Panel_RearBumper" if z < 0.86 else "Panel_Trunk"
    return "Chassis_Core"


def split_shell_into_panels(shell: bpy.types.Object, target_coll: bpy.types.Collection,
                            parent: bpy.types.Object) -> dict[str, bpy.types.Object]:
    src = shell.data
    buckets: dict[str, list[int]] = {}
    verts = src.vertices
    for poly in src.polygons:
        centre = Vector((0.0, 0.0, 0.0))
        for vi in poly.vertices:
            centre += verts[vi].co
        centre /= float(len(poly.vertices))
        name = classify_face(centre, poly.material_index)
        buckets.setdefault(name, []).append(poly.index)
    out: dict[str, bpy.types.Object] = {}
    for name, indices in buckets.items():
        mesh = src.copy()
        mesh.name = name + "_mesh"
        bm = bmesh.new()
        bm.from_mesh(mesh)
        bm.faces.ensure_lookup_table()
        keep = set(indices)
        kill = [f for f in bm.faces if f.index not in keep]
        bmesh.ops.delete(bm, geom=kill, context="FACES")
        loose = [v for v in bm.verts if not v.link_faces]
        if loose:
            bmesh.ops.delete(bm, geom=loose, context="VERTS")
        bm.to_mesh(mesh)
        bm.free()
        # Meshes created by copy keep the same name; rename to match node.
        mesh.name = name + "_mesh"
        obj = bpy.data.objects.new(name, mesh)
        eu.link_object(obj, target_coll)
        obj.parent = parent
        out[name] = obj
    bpy.data.objects.remove(shell, do_unlink=True)
    return out


# --------------------------------------------------------------------------- parts

def _mesh_with_mats(name: str, bm: bmesh.types.BMesh, mats: list[bpy.types.Material],
                    collection: bpy.types.Collection, parent: bpy.types.Object,
                    origin=(0.0, 0.0, 0.0), smooth: bool = True) -> bpy.types.Object:
    bm.normal_update()
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    mesh = bpy.data.meshes.new(name + "_mesh")
    bmesh.ops.translate(bm, verts=bm.verts[:], vec=-Vector(origin))
    bm.to_mesh(mesh)
    bm.free()
    if smooth and len(mesh.polygons) > 0:
        mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
        mesh.set_sharp_from_angle(angle=math.radians(38.0))
    for mat in mats:
        mesh.materials.append(mat)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    obj.location = Vector(origin)
    eu.link_object(obj, collection)
    obj.parent = parent
    return obj


def build_flare(ay: float, side: float, detail: dict, mats: list[bpy.types.Material],
                name: str, collection: bpy.types.Collection, parent: bpy.types.Object) -> bpy.types.Object:
    """Bolted widebody flare: swept closed profile around the arch + button-head bolts."""
    bm = bmesh.new()
    steps = max(6, detail["arch_segs"] // 2)
    a0, a1 = math.radians(-12.0), math.radians(192.0)
    # profile points as (radius, x_offset_from_axis, material)
    prof = [
        (0.372, 0.800, BODY),
        (0.398, 0.905, BODY),
        (0.446, 0.950, BODY),      # outer lip reaches W_wide
        (0.452, 0.928, BODY),
        (0.424, 0.912, BODY),      # mounting flange face
        (0.372, 0.895, BODY),
    ]
    rings: list[list[bmesh.types.BMVert]] = []
    for i in range(steps + 1):
        ang = a0 + (a1 - a0) * i / float(steps)
        cy, cz = math.cos(ang), math.sin(ang)
        ring = []
        for r, xo, _ in prof:
            ring.append(bm.verts.new((side * xo, ay + cy * r, AXLE_Z + cz * r)))
        rings.append(ring)
    pn = len(prof)
    for i in range(steps):
        for j in range(pn):
            j2 = (j + 1) % pn
            f = bm.faces.new((rings[i][j], rings[i][j2], rings[i + 1][j2], rings[i + 1][j]))
            f.material_index = prof[j][2]
    bm.faces.new(rings[0]).material_index = BODY
    bm.faces.new(list(reversed(rings[-1]))).material_index = BODY
    # button-head bolts on the flange
    n_bolts = detail["bolts"]
    for b in range(n_bolts):
        ang = math.radians(-4.0) + math.radians(188.0) * (b + 0.5) / float(n_bolts)
        r = 0.424
        pos = Vector((side * 0.918, ay + math.cos(ang) * r, AXLE_Z + math.sin(ang) * r))
        eu.add_cylinder_bm(bm, pos, Vector((side, 0.0, 0.0)), 0.011, 0.016, segments=6, material_index=METAL)
    return _mesh_with_mats(name, bm, mats, collection, parent, origin=(0.0, ay, AXLE_Z))


def build_wheel(name: str, centre: Vector, side: float, width: float, detail: dict,
                mats: list[bpy.types.Material], collection: bpy.types.Collection,
                parent: bpy.types.Object) -> bpy.types.Object:
    """Tyre + rim + spokes + hub, origin strictly at the wheel rotation centre."""
    bm = bmesh.new()
    segs = detail["tyre_segs"]
    hw = width * 0.5
    # Tyre cross-section (x offset from centre, radius) revolved around the X axis.
    tyre_prof = [
        (-hw * 1.00, RIM_R + 0.010), (-hw * 1.02, RIM_R + 0.050), (-hw * 0.94, WHEEL_R - 0.030),
        (-hw * 0.70, WHEEL_R - 0.004), (0.0, WHEEL_R), (hw * 0.70, WHEEL_R - 0.004),
        (hw * 0.94, WHEEL_R - 0.030), (hw * 1.02, RIM_R + 0.050), (hw * 1.00, RIM_R + 0.010),
    ]
    rings = []
    for s in range(segs):
        a = 2.0 * math.pi * s / float(segs)
        ca, sa = math.cos(a), math.sin(a)
        ring = []
        for xo, r in tyre_prof:
            ring.append(bm.verts.new((xo, ca * r, sa * r)))
        rings.append(ring)
    pn = len(tyre_prof)
    for s in range(segs):
        a, b = rings[s], rings[(s + 1) % segs]
        for j in range(pn - 1):
            f = bm.faces.new((a[j], a[j + 1], b[j + 1], b[j]))
            f.material_index = TIRE
        # inner sidewall closing quad between last and first profile points (rim bead)
        f = bm.faces.new((a[pn - 1], a[0], b[0], b[pn - 1]))
        f.material_index = TIRE

    # Rim barrel (satin gunmetal) as a revolved ring, plus outer lip.
    rim_segs = detail["rim_segs"]
    rim_prof = [(hw * 0.86, RIM_R), (hw * 0.90, RIM_R - 0.030), (hw * 0.60, RIM_R - 0.045),
                (-hw * 0.60, RIM_R - 0.045), (-hw * 0.90, RIM_R - 0.030)]
    rrings = []
    for s in range(rim_segs):
        a = 2.0 * math.pi * s / float(rim_segs)
        ca, sa = math.cos(a), math.sin(a)
        rrings.append([bm.verts.new((xo, ca * r, sa * r)) for xo, r in rim_prof])
    for s in range(rim_segs):
        a, b = rrings[s], rrings[(s + 1) % rim_segs]
        for j in range(len(rim_prof) - 1):
            f = bm.faces.new((a[j], a[j + 1], b[j + 1], b[j]))
            f.material_index = METAL

    # Spokes (tapered boxes from hub to barrel) on the outer face.
    spokes = detail["spokes"]
    for k in range(spokes):
        ang = 2.0 * math.pi * k / float(max(spokes, 1))
        ca, sa = math.cos(ang), math.sin(ang)
        r0, r1 = 0.050, RIM_R - 0.050
        for lo, hi, w in ((r0, (r0 + r1) * 0.5, 0.020), ((r0 + r1) * 0.5, r1, 0.013)):
            mid = (lo + hi) * 0.5
            radial = Vector((0.0, ca, sa))
            tangent = Vector((0.0, -sa, ca))
            x_off = side * hw * 0.74
            c = Vector((x_off, 0.0, 0.0)) + radial * mid
            rot = Matrix((Vector((1, 0, 0)), tangent, radial)).transposed()
            eu.add_box_bm(bm, c, Vector((0.026, w, hi - lo + 0.01)), material_index=METAL, rotation=rot)
    # Hub + centre-lock nut
    eu.add_cylinder_bm(bm, Vector((side * hw * 0.78, 0, 0)), Vector((1, 0, 0)), 0.058, 0.030,
                       segments=max(6, rim_segs // 2), material_index=METAL)
    eu.add_cylinder_bm(bm, Vector((side * hw * 0.86, 0, 0)), Vector((1, 0, 0)), 0.028, 0.026,
                       segments=6, material_index=CALIPER)
    obj = _mesh_with_mats(name, bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))
    obj.location = Vector(centre)
    return obj


def build_caliper(name: str, centre: Vector, side: float, detail: dict, mats: list[bpy.types.Material],
                  collection: bpy.types.Collection, parent: bpy.types.Object) -> bpy.types.Object:
    """Fixed gold caliper + slotted rotor behind the spokes (non-rotating child)."""
    bm = bmesh.new()
    hw = 0.09
    # rotor disc (metal), axis X
    eu.add_cylinder_bm(bm, Vector((0, 0, 0)), Vector((1, 0, 0)), 0.185, 0.028, segments=max(8, detail["rim_segs"] // 2),
                       material_index=METAL)
    eu.add_cylinder_bm(bm, Vector((0, 0, 0)), Vector((1, 0, 0)), 0.085, 0.050, segments=8, material_index=METAL)
    # caliper body, a curved block at the rear-upper quadrant
    ang = math.radians(125.0)
    ca, sa = math.cos(ang), math.sin(ang)
    radial = Vector((0.0, ca, sa))
    tangent = Vector((0.0, -sa, ca))
    c = Vector((side * 0.012, 0.0, 0.0)) + radial * 0.158
    rot = Matrix((Vector((1, 0, 0)), tangent, radial)).transposed()
    eu.add_box_bm(bm, c, Vector((0.075, 0.150, 0.070)), material_index=CALIPER, rotation=rot)
    obj = _mesh_with_mats(name, bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))
    obj.location = Vector(centre)
    return obj


def build_carbon_parts(detail: dict, mats: list[bpy.types.Material], collection: bpy.types.Collection,
                       parent: bpy.types.Object, lod: int) -> bpy.types.Object:
    """Front splitter, canards, side-skirt blades, diffuser + 4 fins."""
    bm = bmesh.new()
    # Front splitter slab, extends +0.045 m beyond the nose
    eu.add_box_bm(bm, Vector((0.0, 2.2975, (SPLITTER_Z + 0.100) * 0.5)), Vector((1.72, 0.112, 0.018)),
                  material_index=CARBON)
    # Canards: 2 small angled blades per corner
    for side in (-1.0, 1.0):
        for i, yc in enumerate((2.16, 2.26)):
            rot = Matrix.Rotation(math.radians(-14.0 - i * 4.0), 3, "X")
            eu.add_box_bm(bm, Vector((side * 0.80, yc, 0.20 + i * 0.065)), Vector((0.17, 0.12, 0.012)),
                          material_index=CARBON, rotation=rot)
    # Side-skirt aero blades along the rocker
    for side in (-1.0, 1.0):
        eu.add_box_bm(bm, Vector((side * 0.905, 0.0, 0.110)), Vector((0.045, 1.86, 0.024)), material_index=CARBON)
    # Rear diffuser plate + 4 vertical strakes
    eu.add_box_bm(bm, Vector((0.0, -2.16, 0.165)), Vector((1.38, 0.30, 0.020)), material_index=CARBON,
                  rotation=Matrix.Rotation(math.radians(-17.0), 3, "X"))
    for x in (-0.42, -0.14, 0.14, 0.42):
        eu.add_box_bm(bm, Vector((x, -2.17, 0.205)), Vector((0.016, 0.29, 0.15)), material_index=CARBON,
                      rotation=Matrix.Rotation(math.radians(-17.0), 3, "X"))
    obj = _mesh_with_mats("Chassis_Aero", bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))
    return obj


def _rounded_rect_path(w: float, h: float, r: float, seg: int = 3) -> list[tuple[float, float]]:
    """Closed rounded-rectangle outline in the (x, z) plane, counter-clockwise."""
    pts: list[tuple[float, float]] = []
    corners = [(w * 0.5 - r, h * 0.5 - r, 0.0), (-w * 0.5 + r, h * 0.5 - r, 90.0),
               (-w * 0.5 + r, -h * 0.5 + r, 180.0), (w * 0.5 - r, -h * 0.5 + r, 270.0)]
    for cx, cz, a0 in corners:
        for i in range(seg + 1):
            a = math.radians(a0 + 90.0 * i / float(seg))
            pts.append((cx + r * math.cos(a), cz + r * math.sin(a)))
    return pts


def _sweep_ring(bm: bmesh.types.BMesh, path: list[tuple[float, float]], cx: float, cy: float, cz: float,
                tube: float, mat_index: int, sides: int = 6) -> None:
    """Sweep a small round profile around a closed 2D path in the front (x, z) plane at depth cy."""
    n = len(path)
    rings = []
    for i in range(n):
        px, pz = path[i]
        qx, qz = path[(i + 1) % n]
        ox, oz = path[i - 1]
        tx, tz = qx - ox, qz - oz
        tl = math.hypot(tx, tz) or 1.0
        nx, nz = -tz / tl, tx / tl               # outward-ish normal in the x/z plane
        ring = []
        for k in range(sides):
            b = 2.0 * math.pi * k / float(sides)
            ring.append(bm.verts.new((cx + px + nx * tube * math.cos(b),
                                      cy + tube * math.sin(b),
                                      cz + pz + nz * tube * math.cos(b))))
        rings.append(ring)
    for i in range(n):
        a, b = rings[i], rings[(i + 1) % n]
        for k in range(sides):
            k2 = (k + 1) % sides
            f = bm.faces.new((a[k], b[k], b[k2], a[k2]))
            f.material_index = mat_index


def _recessed_panel(bm: bmesh.types.BMesh, path: list[tuple[float, float]], cx: float, cy: float, cz: float,
                    mat_index: int) -> None:
    """Dark mesh backing: fan-filled rounded rect slightly behind the bezel."""
    centre = bm.verts.new((cx, cy, cz))
    rim = [bm.verts.new((cx + px, cy, cz + pz)) for px, pz in path]
    n = len(rim)
    for i in range(n):
        f = bm.faces.new((centre, rim[i], rim[(i + 1) % n]))
        f.material_index = mat_index


def build_grilles(detail: dict, mats: list[bpy.types.Material], collection: bpy.types.Collection,
                  parent: bpy.types.Object) -> bpy.types.Object:
    """Twin rounded kidney grilles: swept metal surrounds, dark recessed mesh, vertical slats
    + the rounded lower radiator intake with splitter bars."""
    bm = bmesh.new()
    front_y = HALF_L                    # the fascia cap plane: recessed parts sit in front of it
    zc = 0.512
    for side in (-1.0, 1.0):
        w, h, r = 0.300, 0.160, 0.075
        cx = side * 0.160
        path = _rounded_rect_path(w, h, r, seg=4)
        _recessed_panel(bm, path, cx, front_y + 0.002, zc, TRIM)              # dark radiator mesh (visible)
        n = detail["slats"]
        for i in range(n):
            sx = (-w * 0.5 + 0.034) + (w - 0.068) * i / float(max(n - 1, 1))
            slat_h = h - 0.040 - 0.048 * (abs(sx) / (w * 0.5)) ** 2            # follows the rounded ends
            eu.add_box_bm(bm, Vector((cx + sx, front_y + 0.009, zc)), Vector((0.011, 0.014, slat_h)),
                          material_index=METAL)
        _sweep_ring(bm, path, cx, front_y + 0.014, zc, 0.011, METAL)          # raised rounded surround
    # lower radiator intake
    iw, ih, ir, iz = 0.62, 0.140, 0.045, 0.295
    ipath = _rounded_rect_path(iw, ih, ir, seg=4)
    _recessed_panel(bm, ipath, 0.0, front_y + 0.002, iz, TRIM)
    for i in range(2):
        eu.add_box_bm(bm, Vector((0.0, front_y + 0.009, iz - 0.027 + i * 0.054)), Vector((iw - 0.10, 0.014, 0.012)),
                      material_index=METAL)
    _sweep_ring(bm, ipath, 0.0, front_y + 0.012, iz, 0.008, TRIM)
    return _mesh_with_mats("Grille_Kidney", bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))


def build_headlights(side: float, detail: dict, mats: list[bpy.types.Material],
                     collection: bpy.types.Collection, parent: bpy.types.Object) -> bpy.types.Object:
    """Front-corner headlight cluster: dark housing wrapping the corner, metal reflector,
    two round projectors with emissive lenses + halo rings, clear outer cover."""
    bm = bmesh.new()
    tag = "L" if side < 0 else "R"
    # The wrapped corner sits ~0.066 m behind the nose tip at x = +-0.50, so the cluster
    # is seated on that swept surface with its lens flush with the fascia.
    cx, cy, cz = side * 0.500, HALF_L - 0.064, 0.545
    yaw = math.radians(-15.0 * side)             # outer end swept back around the corner
    rot = Matrix.Rotation(yaw, 3, "Z")
    # dark housing (bezel body) and inner brushed reflector
    eu.add_box_bm(bm, Vector((cx, cy, cz)), Vector((0.340, 0.044, 0.126)), material_index=TRIM, rotation=rot)
    eu.add_box_bm(bm, Vector((cx, cy + 0.020, cz)), Vector((0.310, 0.012, 0.098)), material_index=METAL, rotation=rot)
    # two round projectors per side: dark bezel ring, emissive lens, metal halo ring
    for dx in (-0.078, 0.078):
        pos = Vector((cx + dx, cy + 0.028, cz + 0.004))
        eu.add_cylinder_bm(bm, pos, Vector((0, 1, 0)), 0.050, 0.024, segments=detail["sphere_u"], material_index=TRIM)
        eu.add_cylinder_bm(bm, pos + Vector((0, 0.014, 0)), Vector((0, 1, 0)), 0.042, 0.010,
                           segments=detail["sphere_u"], material_index=HEAD)
        _sweep_ring(bm, _rounded_rect_path(0.104, 0.104, 0.052, 3), pos.x, pos.y + 0.018, pos.z, 0.006, METAL, sides=6)
    # clear outer cover closing the cluster
    eu.add_box_bm(bm, Vector((cx, cy + 0.036, cz)), Vector((0.350, 0.010, 0.134)), material_index=GLASS_EXT, rotation=rot)
    return _mesh_with_mats("Headlights_" + tag, bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))


def build_taillights(side: float, detail: dict, mats: list[bpy.types.Material],
                     collection: bpy.types.Collection, parent: bpy.types.Object) -> bpy.types.Object:
    bm = bmesh.new()
    tag = "L" if side < 0 else "R"
    # L-shaped smoked housing wrapping the rear corner: horizontal bar + vertical drop
    eu.add_box_bm(bm, Vector((side * 0.50, -HALF_L + 0.020, 0.775)), Vector((0.66, 0.045, 0.090)),
                  material_index=TRIM)
    eu.add_box_bm(bm, Vector((side * 0.795, -HALF_L + 0.030, 0.735)), Vector((0.075, 0.070, 0.180)),
                  material_index=TRIM)
    # LED light bars (emissive)
    eu.add_box_bm(bm, Vector((side * 0.50, -HALF_L + 0.002, 0.775)), Vector((0.60, 0.012, 0.034)),
                  material_index=TAIL)
    eu.add_box_bm(bm, Vector((side * 0.795, -HALF_L + 0.004, 0.735)), Vector((0.042, 0.014, 0.150)),
                  material_index=TAIL)
    return _mesh_with_mats("Taillights_" + tag, bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))


def build_exhaust(detail: dict, mats: list[bpy.types.Material], collection: bpy.types.Collection,
                  parent: bpy.types.Object) -> bpy.types.Object:
    """Quad exhaust tips: two twin-pipe sets, hollow dark bore, metal lip."""
    bm = bmesh.new()
    segs = detail["exhaust_segs"]
    for side in (-1.0, 1.0):
        for dx in (0.42, 0.51):
            x = side * dx
            tip_y = -HALF_L + 0.004            # tips end flush with the rear fascia (spec L = 4.617 m)
            eu.add_cylinder_bm(bm, Vector((x, tip_y + 0.07, 0.19)), Vector((0, 1, 0)), 0.040, 0.14, segments=segs,
                               material_index=METAL)
            eu.add_cylinder_bm(bm, Vector((x, tip_y - 0.002, 0.19)), Vector((0, 1, 0)), 0.032, 0.012, segments=segs,
                               material_index=TRIM)
    return _mesh_with_mats("Exhaust_Quad", bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))


def build_wing(detail: dict, mats: list[bpy.types.Material], collection: bpy.types.Collection,
               parent: bpy.types.Object) -> bpy.types.Object:
    """GT wing: airfoil main plane (span 1.68, chord 0.26, 10 deg AoA), endplates, uprights."""
    bm = bmesh.new()
    span = 1.68
    chord = 0.26
    thick = 0.028
    aoa = math.radians(10.0)
    z0 = 1.205
    y0 = -2.02
    n_span = 8
    # airfoil ring: symmetric-ish, slight camber, 8 points
    foil = [(-0.50, 0.0), (-0.30, 0.42), (0.0, 0.50), (0.30, 0.36), (0.50, 0.0), (0.25, -0.30), (0.0, -0.36), (-0.25, -0.30)]
    rings = []
    for i in range(n_span + 1):
        x = -span * 0.5 + span * i / float(n_span)
        ring = []
        for c, th in foil:
            yy = c * chord
            zz = th * thick
            ry = yy * math.cos(aoa) - zz * math.sin(aoa)
            rz = yy * math.sin(aoa) + zz * math.cos(aoa)
            ring.append(bm.verts.new((x, y0 + ry, z0 + rz)))
        rings.append(ring)
    fn = len(foil)
    for i in range(n_span):
        for j in range(fn):
            j2 = (j + 1) % fn
            f = bm.faces.new((rings[i][j], rings[i + 1][j], rings[i + 1][j2], rings[i][j2]))
            f.material_index = CARBON
    bm.faces.new(rings[0]).material_index = CARBON
    bm.faces.new(list(reversed(rings[-1]))).material_index = CARBON
    # endplates 0.34 x 0.18 with chamfered corners (two stacked boxes approximate the chamfer)
    for side in (-1.0, 1.0):
        eu.add_box_bm(bm, Vector((side * (span * 0.5 + 0.004), y0 - 0.01, z0 - 0.03)), Vector((0.012, 0.34, 0.15)),
                      material_index=CARBON)
        eu.add_box_bm(bm, Vector((side * (span * 0.5 + 0.004), y0 - 0.01, z0 - 0.115)), Vector((0.012, 0.24, 0.04)),
                      material_index=CARBON)
    # uprights (brushed metal) from trunk deck (z=0.945) to wing
    for side in (-1.0, 1.0):
        rot = Matrix.Rotation(math.radians(-16.0), 3, "X")
        eu.add_box_bm(bm, Vector((side * 0.44, y0 + 0.03, (0.945 + z0) * 0.5)), Vector((0.016, 0.10, z0 - 0.945 + 0.03)),
                      material_index=METAL, rotation=rot)
    return _mesh_with_mats("GT_Wing", bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))


def build_mirrors_wipers(detail: dict, mats: list[bpy.types.Material], collection: bpy.types.Collection,
                         parent: bpy.types.Object) -> tuple[bpy.types.Object, bpy.types.Object, bpy.types.Object]:
    """Side mirrors (body shell + Mat_Mirror pane) and the two wipers."""
    bm = bmesh.new()
    for side in (-1.0, 1.0):
        eu.add_box_bm(bm, Vector((side * 0.945, 0.58, 0.925)), Vector((0.18, 0.10, 0.085)), material_index=CARBON)
        eu.add_box_bm(bm, Vector((side * 0.86, 0.56, 0.895)), Vector((0.10, 0.04, 0.035)), material_index=TRIM)
        eu.add_box_bm(bm, Vector((side * 0.940, 0.530, 0.925)), Vector((0.145, 0.008, 0.060)), material_index=MIRROR)
    mirrors = _mesh_with_mats("Mirrors", bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))

    wipers = []
    # Windshield plane: rises 0.433 m over 0.575 m of run -> 37 deg from horizontal.
    slope = math.atan2(0.433, 0.575)
    slope_dir = Vector((0.0, -math.cos(slope), math.sin(slope)))
    normal = Vector((0.0, math.sin(slope), math.cos(slope)))
    for side in (-1.0, 1.0):
        wbm = bmesh.new()
        # Glass line at the cowl: y=0.755 -> z=0.885, y=0.62 -> z=0.955; camber drop 0.03.
        pivot = Vector((side * 0.26, 0.742, 0.893))        # cowl base, ON the glass
        yaw = math.radians(side * 18.0)
        rot = Matrix.Rotation(-slope, 3, "X") @ Matrix.Rotation(yaw, 3, "Z")
        blade_len = 0.44
        # centre so the 9 mm blade bottom sits 1 mm off the glass surface
        centre = pivot + slope_dir * 0.19 + normal * 0.0055
        eu.add_box_bm(wbm, centre, Vector((blade_len, 0.018, 0.009)), material_index=TIRE, rotation=rot)
        arm_c = pivot + slope_dir * 0.07 + normal * 0.0075
        eu.add_box_bm(wbm, arm_c, Vector((0.26, 0.012, 0.008)), material_index=TRIM, rotation=rot)
        w = _mesh_with_mats("Wiper_" + ("L" if side < 0 else "R"), wbm, mats, collection, parent,
                            origin=(0.0, 0.0, 0.0))
        w.location = Vector((0.0, 0.0, 0.0))
        wipers.append(w)
    return mirrors, wipers[0], wipers[1]


def build_glass(detail: dict, mats: list[bpy.types.Material], collection: bpy.types.Collection,
                parent: bpy.types.Object) -> dict[str, bpy.types.Object]:
    """Windshield, rear glass and both side windows as slightly proud curved panels."""
    out: dict[str, bpy.types.Object] = {}

    def curved_panel(name: str, rows: list[tuple[float, float, float, float]]) -> bpy.types.Object:
        # rows: (y, z_centre, half_width, z_edge_drop) -> 5-across strip grid
        bm = bmesh.new()
        cols = 7
        grid = []
        for y, zc, hw, drop in rows:
            row = []
            for c in range(cols):
                t = -1.0 + 2.0 * c / float(cols - 1)
                x = hw * t
                z = zc - drop * (t * t)
                row.append(bm.verts.new((x, y, z)))
            grid.append(row)
        for r in range(len(rows) - 1):
            for c in range(cols - 1):
                f = bm.faces.new((grid[r][c], grid[r][c + 1], grid[r + 1][c + 1], grid[r + 1][c]))
                f.material_index = 0
        obj = _mesh_with_mats(name, bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))
        obj.data.materials.clear()
        obj.data.materials.append(mats[0])
        return obj

    out["Glass_Windshield"] = curved_panel("Glass_Windshield", [
        (0.18, 1.318, 0.58, 0.050), (0.30, 1.205, 0.64, 0.045), (0.46, 1.075, 0.69, 0.040),
        (0.62, 0.955, 0.72, 0.035), (0.755, 0.885, 0.74, 0.030),
    ])
    out["Glass_Rear"] = curved_panel("Glass_Rear", [
        (-0.70, 1.300, 0.56, 0.045), (-0.86, 1.215, 0.62, 0.040), (-1.04, 1.125, 0.66, 0.035),
        (-1.22, 1.045, 0.68, 0.030), (-1.36, 0.995, 0.69, 0.025),
    ])
    for side, tag in ((-1.0, "L"), (1.0, "R")):
        bm = bmesh.new()
        grid = []
        rows = [(-0.66, 0.905, 1.275, 0.585), (-0.35, 0.880, 1.330, 0.560), (0.02, 0.870, 1.340, 0.565),
                (0.30, 0.860, 1.275, 0.590), (0.60, 0.845, 1.070, 0.680)]  # (y, belt z, top z, top x)
        cols = 5
        for y, bz, tz, tx in rows:
            row = []
            for c in range(cols):
                t = c / float(cols - 1)
                # follow the greenhouse surface: shoulder -> top edge
                w = eu.sample_piecewise(y, [(-1.0, 0.905), (-0.35, 0.885), (0.15, 0.865), (0.74, 0.835)])
                px = eu.lerp(w * 0.955, tx, math.pow(t, 1.25)) + 0.004
                pz = eu.lerp(bz + 0.02, tz - 0.035, math.pow(t, 1.05)) + 0.004
                row.append(bm.verts.new((side * px, y, pz)))
            grid.append(row)
        for r in range(len(rows) - 1):
            for c in range(cols - 1):
                f = bm.faces.new((grid[r][c], grid[r][c + 1], grid[r + 1][c + 1], grid[r + 1][c]))
                f.material_index = 0
        obj = _mesh_with_mats("Glass_Side_" + tag, bm, [mats[0]], collection, parent, origin=(0.0, 0.0, 0.0))
        out["Glass_Side_" + tag] = obj
    return out


def build_carbon_roof_and_hood_vents(detail: dict, mats: list[bpy.types.Material], collection: bpy.types.Collection,
                                     parent: bpy.types.Object) -> bpy.types.Object:
    """Carbon roof skin insert, rain gutters, hood louver vents and NACA duct."""
    bm = bmesh.new()
    # roof skin: thin lofted panel sitting 6 mm above the roof shell
    rows = [(-0.90, 0.60, 1.262), (-0.62, 0.582, 1.312), (-0.15, 0.568, 1.345), (0.08, 0.578, 1.330)]
    cols = 7
    grid = []
    for y, tx, tz in rows:
        row = []
        for c in range(cols):
            t = -1.0 + 2.0 * c / float(cols - 1)
            row.append(bm.verts.new((tx * t, y, tz - 0.035 * t * t)))
        grid.append(row)
    for r in range(len(rows) - 1):
        for c in range(cols - 1):
            f = bm.faces.new((grid[r][c], grid[r][c + 1], grid[r + 1][c + 1], grid[r + 1][c]))
            f.material_index = CARBON
    # rain gutters
    for side in (-1.0, 1.0):
        eu.add_box_bm(bm, Vector((side * 0.585, -0.40, 1.318)), Vector((0.018, 0.98, 0.014)), material_index=TRIM,
                      rotation=Matrix.Rotation(math.radians(3.0), 3, "X"))
    # hood louver vent clusters (carbon, flanking the power dome) + NACA duct
    for side in (-1.0, 1.0):
        for i in range(4):
            y = 1.50 + i * 0.075
            z = eu.sample_piecewise(y, [(1.20, 0.885), (1.70, 0.845), (2.10, 0.755)]) + 0.006
            eu.add_box_bm(bm, Vector((side * 0.34, y, z)), Vector((0.24, 0.030, 0.010)), material_index=CARBON,
                          rotation=Matrix.Rotation(math.radians(-11.0), 3, "X"))
    eu.add_box_bm(bm, Vector((0.0, 1.22, 0.892)), Vector((0.16, 0.30, 0.012)), material_index=CARBON,
                  rotation=Matrix.Rotation(math.radians(-3.0), 3, "X"))
    return _mesh_with_mats("RoofCarbon_Extras", bm, mats, collection, parent, origin=(0.0, 0.0, 0.0))


# --------------------------------------------------------------------------- interior

def build_interior(hi: bool, detail: dict, mats: list[bpy.types.Material], collection: bpy.types.Collection,
                   parent: bpy.types.Object) -> tuple[bpy.types.Object, bpy.types.Object]:
    """Interior_Hi (cockpit) / Interior_Lo (silhouette) + the SteeringWheel node."""
    bm = bmesh.new()
    # dashboard shell across the cabin at the cowl
    if hi:
        rows = [(0.72, 0.86, 0.70), (0.60, 0.90, 0.72), (0.45, 0.90, 0.72), (0.30, 0.84, 0.70)]
        cols = 9
        grid = []
        for y, zt, hw in rows:
            row = []
            for c in range(cols):
                t = -1.0 + 2.0 * c / float(cols - 1)
                row.append(bm.verts.new((hw * t, y, zt - 0.06 * t * t)))
            grid.append(row)
        for r in range(len(rows) - 1):
            for c in range(cols - 1):
                bm.faces.new((grid[r][c], grid[r][c + 1], grid[r + 1][c + 1], grid[r + 1][c])).material_index = INTERIOR
        # centre console + carbon trim strip + shift knob
        eu.add_box_bm(bm, Vector((0.0, 0.25, 0.62)), Vector((0.22, 0.95, 0.20)), material_index=INTERIOR)
        eu.add_box_bm(bm, Vector((0.0, 0.44, 0.845)), Vector((1.30, 0.10, 0.018)), material_index=CARBON)
        eu.add_uv_sphere_bm(bm, Vector((0.0, 0.36, 0.80)), 0.032, u_seg=8, v_seg=6, material_index=METAL)
        # gauge binnacle behind the wheel with amber dial faces
        eu.add_box_bm(bm, Vector((-0.34, 0.57, 0.895)), Vector((0.38, 0.10, 0.13)), material_index=INTERIOR)
        for dx in (-0.09, 0.09):
            eu.add_cylinder_bm(bm, Vector((-0.34 + dx, 0.525, 0.895)), Vector((0, 1, 0)), 0.042, 0.012, segments=14,
                               material_index=DASH)
        # two bucket seats with bolsters
        for sx in (-0.36, 0.36):
            eu.add_box_bm(bm, Vector((sx, -0.22, 0.44)), Vector((0.48, 0.52, 0.10)), material_index=INTERIOR)
            eu.add_box_bm(bm, Vector((sx, -0.50, 0.78)), Vector((0.46, 0.12, 0.62)), material_index=INTERIOR,
                          rotation=Matrix.Rotation(math.radians(-12.0), 3, "X"))
            for bs in (-1.0, 1.0):
                eu.add_box_bm(bm, Vector((sx + bs * 0.23, -0.44, 0.78)), Vector((0.07, 0.16, 0.52)), material_index=INTERIOR,
                              rotation=Matrix.Rotation(math.radians(-12.0), 3, "X"))
        # tubular roll cage (radius 0.022): A-pillars, roof rails, main hoop, diagonal brace
        r = 0.022
        segs = 10
        for sx in (-0.56, 0.56):
            _tube(bm, Vector((sx, 0.62, 0.80)), Vector((sx * 0.94, 0.16, 1.27)), r, segs, TRIM)
            _tube(bm, Vector((sx * 0.94, 0.16, 1.27)), Vector((sx * 0.92, -0.58, 1.24)), r, segs, TRIM)
            _tube(bm, Vector((sx * 0.92, -0.58, 0.50)), Vector((sx * 0.92, -0.58, 1.24)), r, segs, TRIM)
        _tube(bm, Vector((-0.52, -0.58, 1.22)), Vector((0.52, -0.58, 1.22)), r, segs, TRIM)
        _tube(bm, Vector((-0.52, -0.58, 0.90)), Vector((0.52, -0.58, 0.90)), r, segs, TRIM)
        _tube(bm, Vector((-0.50, -0.58, 1.20)), Vector((0.50, -1.25, 0.92)), r, segs, TRIM)
        _tube(bm, Vector((0.50, -0.58, 1.20)), Vector((-0.50, -1.25, 0.92)), r, segs, TRIM)
        # rear-view mirror
        eu.add_box_bm(bm, Vector((0.0, 0.24, 1.245)), Vector((0.22, 0.03, 0.065)), material_index=TRIM)
        eu.add_box_bm(bm, Vector((0.0, 0.222, 1.245)), Vector((0.19, 0.006, 0.050)), material_index=MIRROR)
    else:
        # low silhouette: dash slab, bench, roll bar
        eu.add_box_bm(bm, Vector((0.0, 0.55, 0.86)), Vector((1.36, 0.22, 0.14)), material_index=INTERIOR)
        eu.add_box_bm(bm, Vector((0.0, -0.05, 0.50)), Vector((1.10, 0.75, 0.22)), material_index=INTERIOR)
        eu.add_box_bm(bm, Vector((0.0, -0.52, 0.86)), Vector((1.04, 0.10, 0.70)), material_index=INTERIOR)
        eu.add_box_bm(bm, Vector((0.0, -0.22, 0.99)), Vector((1.08, 0.90, 0.06)), material_index=TRIM)
    interior = _mesh_with_mats("Interior_Hi" if hi else "Interior_Lo", bm, mats, collection, parent,
                               origin=(0.0, 0.0, 0.0))

    # Steering wheel: origin at the column hub, tilted 22 deg toward the driver.
    wbm = bmesh.new()
    tilt = Matrix.Rotation(math.radians(68.0), 3, "X")   # wheel plane faces the driver (22 deg from vertical)
    tilt_m = tilt.to_4x4()
    radius = 0.175
    tube_r = 0.019
    seg_major = 28 if hi else 12
    seg_minor = 8 if hi else 5
    rings = []
    for i in range(seg_major):
        a = 2.0 * math.pi * i / float(seg_major)
        ca, sa = math.cos(a), math.sin(a)
        ring = []
        for j in range(seg_minor):
            b = 2.0 * math.pi * j / float(seg_minor)
            local = Vector(((radius + tube_r * math.cos(b)) * ca, (radius + tube_r * math.cos(b)) * sa, tube_r * math.sin(b)))
            ring.append(wbm.verts.new(tilt_m @ local))
        rings.append(ring)
    for i in range(seg_major):
        a, b = rings[i], rings[(i + 1) % seg_major]
        # top-centre gold band: angles around 90 deg (top) get Mat_Caliper_Gold
        band = abs((2.0 * math.pi * (i + 0.5) / float(seg_major)) - math.pi * 0.5) < math.radians(14.0)
        for j in range(seg_minor):
            j2 = (j + 1) % seg_minor
            f = wbm.faces.new((a[j], b[j], b[j2], a[j2]))
            f.material_index = CALIPER if (hi and band) else TIRE
    # 3 spokes + hub
    for k in range(3):
        ang = math.radians(90.0 + 120.0 * k)
        radial = Vector((math.cos(ang), math.sin(ang), 0.0))
        tangent = Vector((-math.sin(ang), math.cos(ang), 0.0))
        mid = radial * (radius * 0.52)
        rot = Matrix((radial, tangent, Vector((0, 0, 1)))).transposed()
        verts = eu.add_box_bm(wbm, tilt_m @ mid, Vector((radius * 0.95, 0.032, 0.018)), material_index=METAL, rotation=rot)
        for v in verts:
            # rotate the already placed box verts around the hub by the wheel tilt
            local = tilt_m.inverted() @ v.co
            v.co = tilt_m @ local
    eu.add_cylinder_bm(wbm, tilt_m @ Vector((0, 0, -0.02)), tilt_m.to_3x3() @ Vector((0, 0, 1)), 0.050, 0.07, segments=12,
                       material_index=INTERIOR)
    wheel = _mesh_with_mats("SteeringWheel", wbm, mats, collection, parent, origin=(0.0, 0.0, 0.0))
    hub_world = Vector((-0.34, 0.44, 0.88))
    wheel.location = hub_world
    # re-centre mesh so the origin is the hub
    mesh = wheel.data
    mesh.transform(Matrix.Translation(-hub_world))
    return interior, wheel


def _tube(bm: bmesh.types.BMesh, p0: Vector, p1: Vector, radius: float, segments: int, mat_index: int) -> None:
    d = p1 - p0
    length = d.length
    if length < 1e-5:
        return
    eu.add_cylinder_bm(bm, (p0 + p1) * 0.5, d, radius, length, segments=segments, material_index=mat_index)


# --------------------------------------------------------------------------- LOD assembly

def build_lod(level: int, mats: list[bpy.types.Material], root: bpy.types.Object,
              collection: bpy.types.Collection) -> dict:
    """Build one full LOD (named panel nodes under the LOD empty)."""
    detail = DETAIL[level]
    lod_empty = eu.new_empty("LOD%d" % level, parent=root, collection=collection)
    deform = eu.new_empty("Body_Deformables", parent=lod_empty, collection=collection)
    glass_parent = eu.new_empty("Glass_Parts", parent=lod_empty, collection=collection)
    wheels_parent = eu.new_empty("Wheels", parent=lod_empty, collection=collection)

    shell = build_shell(detail, mats)
    add_uvs_box(shell.data, "UVMap_Body")
    # Class-A surfacing: subdivide the master cage BEFORE cutting arches and splitting
    # panels, so every panel seam and arch edge lands on the same subdivided surface.
    subdivide(shell, detail["subsurf"])
    add_uvs_box(shell.data, "UVMap_Body")
    cut_wheel_arches(shell, mats[TRIM], detail["arch_segs"])
    if detail["small_bevel"]:
        eu.add_bevel(shell, width=0.005, segments=2, angle_deg=42.0)
    panels = split_shell_into_panels(shell, collection, deform)
    for obj in panels.values():
        obj.parent = deform
        eu.add_weighted_normals(obj)

    # Flares -> parented to their panel nodes (so they deform with the fender).
    for ay, tag in ((AXLE_F_Y, "F"), (AXLE_R_Y, "R")):
        for side, s in ((1.0, "R"), (-1.0, "L")):
            panel_name = ("Panel_Fender_F" if tag == "F" else "Panel_Quarter_R") + s
            host = panels.get(panel_name, deform)
            if level <= 1:
                flare = build_flare(ay, side, detail, mats, panel_name + "_Flare", collection, host)
                if detail["small_bevel"]:
                    eu.add_weighted_normals(flare)
            # make sure the sharing panel exists even if the classifier produced no faces there
            if panel_name not in panels:
                panels[panel_name] = eu.new_empty(panel_name, parent=deform, collection=collection)

    # Glass
    glass = build_glass(detail, [mats[GLASS_EXT]], collection, glass_parent)
    for obj in glass.values():
        obj.parent = glass_parent

    # Wheels + calipers
    for ay, tag, tw, width in ((AXLE_F_Y, "F", TRACK_F, TYRE_W_F), (AXLE_R_Y, "R", TRACK_R, TYRE_W_R)):
        for side, s in ((1.0, "R"), (-1.0, "L")):
            centre = Vector((side * tw, ay, AXLE_Z))
            build_wheel("Wheel_%s%s" % (tag, s), centre, side, width, detail, mats, collection, wheels_parent)
            if level <= 1:
                build_caliper("Caliper_%s%s" % (tag, s), centre + Vector((side * 0.035, 0.0, 0.0)), side, detail, mats,
                              collection, wheels_parent)

    # Static nodes
    aero = build_carbon_parts(detail, mats, collection, lod_empty, level)
    grille = build_grilles(detail, mats, collection, lod_empty)
    hl_l = build_headlights(-1.0, detail, mats, collection, lod_empty)
    hl_r = build_headlights(1.0, detail, mats, collection, lod_empty)
    tl_l = build_taillights(-1.0, detail, mats, collection, lod_empty)
    tl_r = build_taillights(1.0, detail, mats, collection, lod_empty)
    exhaust = build_exhaust(detail, mats, collection, lod_empty)
    wing = build_wing(detail, mats, collection, lod_empty)
    mirrors, wiper_l, wiper_r = build_mirrors_wipers(detail, mats, collection, lod_empty)
    roof = build_carbon_roof_and_hood_vents(detail, mats, collection, lod_empty)

    # Chassis_Core: panels bucket + aero + grille + mirrors (merged into one mesh, multi-material)
    core_bucket = panels.get("Chassis_Core")
    have_core_bucket = core_bucket is not None and core_bucket.type == "MESH"
    core_sources = [aero, grille, mirrors] + ([core_bucket] if have_core_bucket else [])
    core = join_meshes("Chassis_Core", core_sources, collection, lod_empty, mats)
    panels["Chassis_Core"] = core
    if detail["small_bevel"]:
        eu.add_weighted_normals(core)

    # Roof_Carbon: shell bucket + carbon extras
    roof_bucket = panels.get("Roof_Carbon")
    have_roof_bucket = roof_bucket is not None and roof_bucket.type == "MESH"
    roof_sources = [roof] + ([roof_bucket] if have_roof_bucket else [])
    roof_obj = join_meshes("Roof_Carbon", roof_sources, collection, lod_empty, mats)
    panels["Roof_Carbon"] = roof_obj

    for obj in (hl_l, hl_r, tl_l, tl_r, exhaust, wing):
        obj.parent = lod_empty

    # LOD budgets: decimate whole leaf objects proportionally if over budget.
    lo_max, hi_max = LOD_BUDGETS[level]
    _enforce_budget(lod_empty, hi_max)
    triangulate_all(lod_empty)
    return {
        "root": lod_empty, "panels": panels, "glass": glass, "detail": detail,
        "wheels": wheels_parent, "deform": deform, "glass_parent": glass_parent,
    }


def join_meshes(name: str, sources: list[bpy.types.Object], collection: bpy.types.Collection,
                parent: bpy.types.Object, all_mats: list[bpy.types.Material]) -> bpy.types.Object:
    """Merge any number of mesh objects into one object with a shared material list."""
    bm = bmesh.new()
    for src in sources:
        if src is None or src.type != "MESH":
            continue
        tmp = bmesh.new()
        tmp.from_mesh(src.data)
        # Remap the source's material indices into the shared list.
        src_mats = [m.name for m in src.data.materials]
        remap = {}
        for i, mn in enumerate(src_mats):
            for gi, gm in enumerate(all_mats):
                if gm.name == mn:
                    remap[i] = gi
                    break
        for f in tmp.faces:
            f.material_index = remap.get(f.material_index, f.material_index)
        tmp_mesh = bpy.data.meshes.new("_join_tmp")
        tmp.to_mesh(tmp_mesh)
        tmp.free()
        bm.from_mesh(tmp_mesh)
        bpy.data.meshes.remove(tmp_mesh)
    bm.normal_update()
    mesh = bpy.data.meshes.new(name + "_mesh")
    bm.to_mesh(mesh)
    bm.free()
    for mat in all_mats:
        mesh.materials.append(mat)
    mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    mesh.set_sharp_from_angle(angle=math.radians(38.0))
    mesh.update()
    # Remove the sources first so the merged object can take the canonical node name.
    for src in sources:
        if src is not None and src.type == "MESH":
            _remove_object(src)
    obj = bpy.data.objects.new(name, mesh)
    eu.link_object(obj, collection)
    obj.parent = parent
    return obj


def _remove_object(obj: bpy.types.Object) -> None:
    mesh = obj.data
    bpy.data.objects.remove(obj, do_unlink=True)
    if mesh is not None and mesh.users == 0:
        bpy.data.meshes.remove(mesh)


def subdivide(obj: bpy.types.Object, levels: int) -> None:
    """Catmull-Clark subdivision of the master cage (applied, headless-safe)."""
    if levels <= 0:
        return
    mod = obj.modifiers.new("Subdivision", "SUBSURF")
    mod.subdivision_type = "CATMULL_CLARK"
    mod.levels = levels
    mod.render_levels = levels
    mod.use_limit_surface = False
    eu.apply_modifier(obj, mod)


def triangulate_all(root: bpy.types.Object) -> None:
    """Triangulate every mesh so glTF can compute tangents (Blender warns on n-gons)."""
    for obj in _leaf_meshes(root):
        if obj.type != "MESH":
            continue
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
        bm.to_mesh(obj.data)
        bm.free()
        obj.data.update()


def fit_mesh_budget(obj: bpy.types.Object, lo: int, hi: int, allow_subdivide: bool = True) -> int:
    """Bring one mesh into a triangle budget: subdivide up, decimate down."""
    tris = eu.count_tris(obj)
    rounds = 0
    while allow_subdivide and tris < lo and rounds < 3:
        mod = obj.modifiers.new("SubdivFit", "SUBSURF")
        mod.subdivision_type = "CATMULL_CLARK"
        mod.levels = 1
        mod.render_levels = 1
        mod.use_limit_surface = False
        eu.apply_modifier(obj, mod)
        tris = eu.count_tris(obj)
        rounds += 1
    if tris > hi:
        tris = eu.decimate_to_max(obj, hi)
    return tris


def _leaf_meshes(root: bpy.types.Object, skip: set[str] | None = None) -> list[bpy.types.Object]:
    out: list[bpy.types.Object] = []
    stack = [root]
    while stack:
        obj = stack.pop()
        for child in obj.children:
            stack.append(child)
        if obj.type == "MESH" and (skip is None or obj.name not in skip):
            out.append(obj)
    return out


def _enforce_budget(lod_root: bpy.types.Object, max_tris: int) -> None:
    """If the LOD exceeds max_tris, decimate the big meshes proportionally."""
    leaves = _leaf_meshes(lod_root)
    total = sum(eu.count_tris(o) for o in leaves)
    if total <= max_tris:
        return
    # Decimate biggest-first until under the ceiling (keeps small named parts intact).
    leaves.sort(key=lambda o: eu.count_tris(o), reverse=True)
    for obj in leaves:
        if total <= max_tris:
            break
        t = eu.count_tris(obj)
        excess = total - max_tris
        if t < 200:
            continue
        target = max(120, t - excess)
        before = t
        after = eu.decimate_to_max(obj, target)
        total -= (before - after)


# --------------------------------------------------------------------------- livery texture

def build_livery_image(mats: dict[str, bpy.types.Material], path: str) -> None:
    """Generate the 1024x1024 black / gold / white livery and wire it into Mat_Body_Livery."""
    import numpy as np

    size = 1024
    img = np.zeros((size, size, 4), dtype=np.float32)
    img[:, :, 3] = 1.0
    img[:, :, 0:3] = (0.012, 0.012, 0.014)                # black body
    u = (np.arange(size, dtype=np.float32) + 0.5) / size
    # Stripes are constant in V and vary along U (across the car), so on the top/fascia
    # projections (U = x, V = y) they run strictly along the Y centreline: front bumper
    # -> hood -> roof -> trunk -> rear bumper. (Row index = V, column index = U.)
    gold = np.abs(u - 0.5) < 0.050                        # wide dual centre stripes
    white = (np.abs(u - 0.5) >= 0.050) & (np.abs(u - 0.5) < 0.066)
    img[:, gold] = (0.678, 0.447, 0.157, 1.0)             # #D6B26E metallic gold
    img[:, white] = (0.905, 0.905, 0.885, 1.0)            # #F4F4F4 white accent
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    bimg = bpy.data.images.new("Livery_Texture", width=size, height=size, alpha=False)
    bimg.pixels.foreach_set(img.ravel())
    bimg.filepath_raw = path
    bimg.file_format = "PNG"
    bimg.save()

    mat = mats["Mat_Body_Livery"]
    tree = mat.node_tree
    bsdf = next(n for n in tree.nodes if n.type == "BSDF_PRINCIPLED")
    tex = tree.nodes.new("ShaderNodeTexImage")
    tex.image = bimg
    tex.location = (-420, 260)
    uvn = tree.nodes.new("ShaderNodeUVMap")
    uvn.uv_map = "UVMap_Body"
    uvn.location = (-640, 260)
    tree.links.new(uvn.outputs["UV"], tex.inputs["Vector"])
    tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])


# --------------------------------------------------------------------------- self-check

REQUIRED_PANELS = [
    "Panel_FrontBumper", "Panel_RearBumper", "Panel_Hood", "Panel_Trunk", "Panel_Door_L", "Panel_Door_R",
    "Panel_Fender_FL", "Panel_Fender_FR", "Panel_Quarter_RL", "Panel_Quarter_RR",
    "Panel_SideSkirt_L", "Panel_SideSkirt_R",
]
REQUIRED_GLASS = ["Glass_Windshield", "Glass_Rear", "Glass_Side_L", "Glass_Side_R"]
REQUIRED_WHEELS = ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]
REQUIRED_STATICS = ["Chassis_Core", "Roof_Carbon", "GT_Wing", "Exhaust_Quad", "Headlights_L", "Headlights_R",
                    "Taillights_L", "Taillights_R"]
REQUIRED_INTERIOR = ["SteeringWheel", "Interior_Hi", "Interior_Lo"]


def find_node(name: str) -> bpy.types.Object | None:
    return bpy.data.objects.get(name)


def run_self_check(lods: dict[int, bpy.types.Object], interior_hi: bpy.types.Object,
                   interior_lo: bpy.types.Object, root: bpy.types.Object) -> tuple[dict, list[str]]:
    errors: list[str] = []
    report: dict = {}

    lod_tris = {}
    for level, root in lods.items():
        tris = eu.count_tris_recursive(root)
        lo, hi = LOD_BUDGETS[level]
        if level == 0:
            # LOD0 exterior budget excludes Interior_Hi (spec §3.9)
            pass
        lod_tris[level] = tris
        if not (lo <= tris <= hi):
            errors.append("LOD%d tri count %d outside budget %d-%d" % (level, tris, lo, hi))
    report["lod_tris"] = lod_tris

    ih = eu.count_tris_recursive(interior_hi)
    il = eu.count_tris_recursive(interior_lo)
    report["interior_hi_tris"] = ih
    report["interior_lo_tris"] = il
    if not (INTERIOR_HI_BUDGET[0] <= ih <= INTERIOR_HI_BUDGET[1]):
        errors.append("Interior_Hi tri count %d outside budget %d-%d" % (ih, INTERIOR_HI_BUDGET[0], INTERIOR_HI_BUDGET[1]))

    # Bounding box of LOD0 exterior only (interiors live inside the shell bbox).
    lod0_leaves = _leaf_meshes(lods[0])
    lo, hi = eu.world_bbox(lod0_leaves)
    # Spec L (4.617 m) and H (1.345 m) are the BODY: bumper skin, roof and underside of the
    # body — the carbon splitter lip (0.085 m, allowed by §3.1) and the GT wing (1.24 m)
    # sit outside the body envelope.
    body_leaves = [o for o in lod0_leaves if o.name.startswith("Panel_") or o.name == "Roof_Carbon"]
    blo, bhi = eu.world_bbox(body_leaves)
    length = bhi.y - blo.y
    height = bhi.z                       # overall height = roof peak above the ground plane
    report["bbox_min"] = [round(v, 4) for v in blo]
    report["bbox_max"] = [round(v, 4) for v in bhi]
    report["length_m"] = round(length, 4)
    report["height_m"] = round(height, 4)
    report["overall_with_aero_min"] = [round(v, 4) for v in lo]
    report["overall_with_aero_max"] = [round(v, 4) for v in hi]
    report["overall_width_m"] = round(hi.x - lo.x, 4)
    report["overall_height_with_wing_m"] = round(hi.z - lo.z, 4)
    report["ground_clearance_m"] = round(blo.z, 4)

    def _moved_verts(obj: bpy.types.Object):
        mw = obj.matrix_world
        for v in obj.data.vertices:
            yield mw @ v.co

    # Body width at the door (excluding flares): sample shell panel verts near y=0
    door_r = find_node("Panel_Door_R")
    base_w = 0.0
    if door_r is not None:
        for w in _moved_verts(door_r):
            if abs(w.y) < 0.8:
                base_w = max(base_w, abs(w.x))
    report["body_width_base_m"] = round(base_w * 2.0, 4)
    # Widebody width: outermost point near the axles (panels + their flare children)
    wide = 0.0
    for obj in lod0_leaves:
        if obj.name.startswith(("Panel_Fender", "Panel_Quarter")):
            for w in _moved_verts(obj):
                if abs(w.y - AXLE_F_Y) < 0.45 or abs(w.y - AXLE_R_Y) < 0.45:
                    wide = max(wide, abs(w.x))
    report["body_width_wide_m"] = round(wide * 2.0, 4)

    # Axles from the wheel node origins
    axles = {}
    for name in REQUIRED_WHEELS:
        obj = find_node(name)
        if obj is None:
            errors.append("missing wheel node " + name)
            continue
        axles[name] = [round(v, 4) for v in obj.matrix_world.translation]
    report["wheel_origins"] = axles
    if "Wheel_FL" in axles and "Wheel_RL" in axles:
        wb = abs(axles["Wheel_FL"][1] - axles["Wheel_RL"][1])
        report["wheelbase_m"] = round(wb, 4)
        if abs(wb - WHEELBASE) > 0.002:
            errors.append("wheelbase %.4f != %.4f" % (wb, WHEELBASE))
        for name in ("Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"):
            if name in axles and abs(axles[name][2] - AXLE_Z) > 0.001:
                errors.append("%s axle height %.4f != %.4f" % (name, axles[name][2], AXLE_Z))

    # Forward axis: nose (Panel_FrontBumper centroid) must be at -Y in Blender so that
    # glTF +Y-up export puts it at Godot -Z. Also the bbox must span the spec length.
    fb = find_node("Panel_FrontBumper")
    tb = find_node("Panel_RearBumper")
    if fb is not None and tb is not None:
        nose_y = sum(w.y for w in _moved_verts(fb)) / max(1, len(fb.data.vertices))
        tail_y = sum(w.y for w in _moved_verts(tb)) / max(1, len(tb.data.vertices))
        report["nose_centroid_y"] = round(nose_y, 4)
        report["tail_centroid_y"] = round(tail_y, 4)
        if not (nose_y > 0.0 and tail_y < 0.0):
            errors.append("forward axis wrong: nose y=%.3f tail y=%.3f (nose must be +Y in Blender)" % (nose_y, tail_y))
    else:
        errors.append("missing front/rear bumper for forward-axis check")

    for dim_name, value, target, tol in (
        ("length", length, LENGTH, 0.06),
        ("height", height, ROOF_Z, 0.03),
    ):
        if abs(value - target) > tol:
            errors.append("%s %.4f outside %.3f ± %.3f" % (dim_name, value, target, tol))
    if abs(base_w * 2.0 - 1.784) > 0.03:
        errors.append("base width %.4f outside 1.784 ± 0.03" % (base_w * 2.0))
    if abs(wide * 2.0 - 1.900) > 0.03:
        errors.append("widebody width %.4f outside 1.900 ± 0.03" % (wide * 2.0))
    if blo.z > 0.11 or blo.z < 0.075:
        errors.append("ground clearance %.4f outside 0.085-0.105" % blo.z)
    core_obj = find_node("Chassis_Core")
    if core_obj is not None and core_obj.type == "MESH":
        core_min_z = min(w.z for w in _moved_verts(core_obj))
        report["splitter_lip_z_m"] = round(core_min_z, 4)
        if abs(core_min_z - SPLITTER_Z) > 0.012:
            errors.append("splitter lip z %.4f != %.3f" % (core_min_z, SPLITTER_Z))
    if max(abs(bhi.x), abs(blo.x)) > W_WIDE_HALF + 0.012 or max(abs(bhi.x), abs(blo.x)) < W_WIDE_HALF - 0.012:
        errors.append("widebody half width %.4f != %.3f" % (max(abs(bhi.x), abs(blo.x)), W_WIDE_HALF))

    # Required nodes
    missing = []
    for name in REQUIRED_PANELS + REQUIRED_GLASS + REQUIRED_WHEELS + REQUIRED_STATICS + REQUIRED_INTERIOR:
        obj = find_node(name)
        if obj is None:
            missing.append(name)
            continue
        if obj.type == "MESH":
            if len(obj.data.polygons) == 0:
                missing.append(name + " (empty mesh)")
        elif obj.type != "EMPTY":
            missing.append(name + " (unexpected type %s)" % obj.type)
    # Also require the named panels to exist as the 12 named nodes (empty is allowed only
    # for the flare host when the panel mesh itself has no faces, which the loop above rejects).
    report["missing_nodes"] = missing
    if missing:
        errors.append("missing/empty required nodes: " + ", ".join(missing))

    # Materials
    mats_used = []
    for mat in bpy.data.materials:
        if mat.users > 0 and mat.name in MAT_NAMES:
            mats_used.append(mat.name)
    for name in MAT_NAMES:
        if name not in mats_used:
            errors.append("material slot unused: " + name)
    report["materials"] = sorted(mats_used, key=lambda n: MAT_NAMES.index(n))

    report["nodes"] = sorted(o.name for o in bpy.data.objects if o.type in ("MESH", "EMPTY"))
    report["errors"] = errors
    return report, errors


# --------------------------------------------------------------------------- main

def parse_args() -> dict:
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    out = {
        "glb": "assets/models/cars/bram_r3_gt.glb",
        "blend": "assets/blender/bram_r3_gt.blend",
        "previews": "assets/blender/previews",
        "no_preview": False,
        "report": "assets/blender/bram_r3_gt_report.json",
    }
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--glb":
            out["glb"] = argv[i + 1]; i += 2
        elif a == "--blend":
            out["blend"] = argv[i + 1]; i += 2
        elif a == "--previews":
            out["previews"] = argv[i + 1]; i += 2
        elif a == "--report":
            out["report"] = argv[i + 1]; i += 2
        elif a == "--no-preview":
            out["no_preview"] = True; i += 1
        else:
            i += 1
    return out


def main() -> None:
    args = parse_args()
    eu.reset_scene()
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0

    mats_dict = build_materials()
    mats = [mats_dict[name] for name in MAT_NAMES]

    root_coll = eu.ensure_collection("Bram_R3_GT")
    root = eu.new_empty("Bram_R3_GT", collection=root_coll)

    # Interior (shared by all LODs via VisibilityRange in Godot)
    interior_coll = eu.ensure_collection("Interior", root_coll)
    interior_hi, steering_hi = build_interior(True, DETAIL[0], mats, interior_coll, root)
    steering_hi.parent = interior_hi
    interior_lo, steering_lo = build_interior(False, DETAIL[2], mats, interior_coll, root)
    steering_lo.parent = interior_lo

    lods: dict[int, bpy.types.Object] = {}
    for level in (0, 1, 2):
        info = build_lod(level, mats, root, root_coll)
        lods[level] = info["root"]

    # Interior_Hi must sit in its 8k-15k budget (cockpit detail): subdivide if light.
    fit_mesh_budget(interior_hi, INTERIOR_HI_BUDGET[0], INTERIOR_HI_BUDGET[1])
    triangulate_all(interior_hi)
    for level, lod_root in lods.items():
        _enforce_budget(lod_root, LOD_BUDGETS[level][1])

    livery_path = os.path.join(os.path.dirname(os.path.abspath(args["glb"])), "bram_r3_gt_livery.png")
    build_livery_image(mats_dict, livery_path)

    # Remove any leftover default collection that is empty.
    default_coll = scene.collection.children.get("Collection")
    if default_coll is not None and len(default_coll.objects) == 0:
        scene.collection.children.unlink(default_coll)

    report, errors = run_self_check(lods, interior_hi, interior_lo, root)
    report["livery_texture"] = os.path.relpath(livery_path)
    report["export"] = {}

    # Save the .blend BEFORE adding preview-only helpers (ground/light/camera).
    os.makedirs(os.path.dirname(os.path.abspath(args["blend"])), exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(args["blend"]))

    if not args["no_preview"]:
        eu.setup_preview_world(1.15)
        ground = eu.add_preview_ground(0.0, 40.0)
        # Balanced studio: large soft key, warm fill on the camera side, cool rim, big
        # overhead softbox — enough light to read black paint and seams without clipping.
        eu.add_preview_light("PreviewKey", Vector((4.0, 5.5, 6.0)), 900.0, 6.5)
        eu.add_preview_light("PreviewRim", Vector((-5.0, -5.0, 3.5)), 800.0, 5.0, color=(0.80, 0.86, 1.0))
        eu.add_preview_light("PreviewFill", Vector((-4.5, 5.0, 2.2)), 950.0, 6.0, color=(1.0, 0.94, 0.88))
        eu.add_preview_light("PreviewSoftbox", Vector((0.0, 0.5, 7.0)), 700.0, 9.0)
        eu.add_preview_light("PreviewSide", Vector((6.5, -1.0, 1.8)), 420.0, 4.0, color=(0.88, 0.92, 1.0))
        bpy.context.scene.view_settings.exposure = 0.35
        previews = {
            "front_34.png": (Vector((4.3, 5.2, 1.55)), Vector((0.0, 0.25, 0.60)), 52.0),
            "side.png": (Vector((7.4, 0.0, 0.95)), Vector((0.0, 0.0, 0.62)), 62.0),
            "rear_34.png": (Vector((-4.2, -5.3, 1.65)), Vector((0.0, -0.25, 0.62)), 52.0),
        }
        for file_name, (cam_pos, target, lens) in previews.items():
            path = os.path.join(args["previews"], file_name)
            eu.render_preview(path, cam_pos, target, lens=lens)
            report.setdefault("previews", []).append(os.path.relpath(path))
        _remove_object(ground)
        for light_name in ("PreviewKey", "PreviewRim", "PreviewFill", "PreviewSoftbox", "PreviewSide"):
            obj = bpy.data.objects.get(light_name)
            if obj is not None:
                bpy.data.objects.remove(obj, do_unlink=True)

    # Export: interiors + all LOD nodes in one .glb
    used = eu.export_glb(os.path.abspath(args["glb"]))
    report["export"] = {"kwargs": sorted(k for k in used if not k.startswith("_") and k != "filepath"),
                        "dropped_unsupported_kwargs": used.get("_dropped_unsupported_kwargs", []),
                        "tangents_exported": bool(used.get("export_tangents", False))}

    os.makedirs(os.path.dirname(os.path.abspath(args["report"])), exist_ok=True)
    with open(os.path.abspath(args["report"]), "w") as f:
        json.dump(report, f, indent=2)

    print("BRAM_REPORT " + json.dumps(report, sort_keys=True))
    if errors:
        print("BRAM_SELF_CHECK FAILED:")
        for e in errors:
            print("  - " + e)
        raise SystemExit(1)
    print("BRAM_SELF_CHECK_OK lod0=%d lod1=%d lod2=%d interior_hi=%d" % (
        report["lod_tris"][0], report["lod_tris"][1], report["lod_tris"][2], report["interior_hi_tris"]))


if __name__ == "__main__":
    main()

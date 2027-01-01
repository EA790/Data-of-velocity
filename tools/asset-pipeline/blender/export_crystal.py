"""Build the Crystal collectible in Blender and export it for Godot.

Run headless from the project root:

    tools/blender --background --factory-startup --python-exit-code 1 \
        --python tools/asset-pipeline/blender/export_crystal.py -- \
        --out assets/models/crystal.glb --blend assets/blender/crystal.blend

Writes two files:
  * the .blend source (artists open this to edit the asset)
  * the .glb that Godot imports as res://assets/models/crystal.glb

Everything here is deterministic: the same --seed always gives the same mesh,
so re-running the pipeline never churns the committed .glb.
"""
import argparse
import math
import os
import random
import sys

import bmesh
import bpy


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", default="assets/models/crystal.glb", help="glTF binary to write")
    ap.add_argument("--blend", default="assets/blender/crystal.blend", help="Blender source to save")
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--name", default="Crystal")
    return ap.parse_args(argv)


def build_mesh(name, seed):
    """A faceted crystal: hexagonal body with a point at each end, slightly jittered."""
    rng = random.Random(seed)
    sides = 6
    radius = 0.34
    half_body = 0.30     # body runs from -half_body to +half_body
    top_tip = 0.50       # apex above the body
    bottom_tip = 0.34    # apex below the body

    bm = bmesh.new()

    # Rings: (height, radius multiplier). Three rings give the body its shoulder.
    rings = []
    for height, mult in ((-half_body, 0.82), (0.0, 1.0), (half_body, 0.9)):
        ring = []
        for i in range(sides):
            angle = (i / sides) * math.tau
            r = radius * mult * (1.0 + rng.uniform(-0.06, 0.06))
            ring.append(bm.verts.new((math.cos(angle) * r, math.sin(angle) * r, height)))
        rings.append(ring)

    top = bm.verts.new((0.0, 0.0, half_body + top_tip))
    bottom = bm.verts.new((0.0, 0.0, -half_body - bottom_tip))

    for lower, upper in zip(rings, rings[1:]):
        for i in range(sides):
            j = (i + 1) % sides
            bm.faces.new((lower[i], lower[j], upper[j], upper[i]))
    for i in range(sides):
        j = (i + 1) % sides
        bm.faces.new((rings[-1][i], rings[-1][j], top))
        bm.faces.new((rings[0][j], rings[0][i], bottom))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    for poly in mesh.polygons:
        poly.use_smooth = False  # flat shading: faceted gem look
    mesh.update()
    return mesh


def build_material(name):
    mat = bpy.data.materials.new(name + "Mat")
    # Blender 5.x always uses nodes (flipping use_nodes is deprecated and warns);
    # older 4.x releases still need it to create the default node tree.
    if getattr(mat, "node_tree", None) is None:
        mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (0.10, 0.62, 0.95, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = 0.18
    # Blender 4.x renamed the emission inputs.
    emission = bsdf.inputs.get("Emission Color") or bsdf.inputs.get("Emission")
    if emission is not None:
        emission.default_value = (0.05, 0.45, 0.95, 1.0)
    strength = bsdf.inputs.get("Emission Strength")
    if strength is not None:
        strength.default_value = 1.2
    return mat


def main():
    args = parse_args()
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

    out = os.path.join(root, args.out)
    blend = os.path.join(root, args.blend)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    os.makedirs(os.path.dirname(blend), exist_ok=True)

    bpy.ops.wm.read_factory_settings(use_empty=True)

    mesh = build_mesh(args.name, args.seed)
    obj = bpy.data.objects.new(args.name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(build_material(args.name))
    # Origin at the base so a crystal sits on the ground when Godot places it at y=0.
    bottom_z = min(v.co.z for v in mesh.vertices)
    obj.location.z = -bottom_z
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.transform_apply(location=True)

    bpy.ops.wm.save_as_mainfile(filepath=blend)

    bpy.ops.export_scene.gltf(
        filepath=out,
        export_format="GLB",
        export_apply=True,
        export_yup=True,
    )

    size = os.path.getsize(out)
    tris = len(mesh.polygons)
    print(f"EXPORT_OK out={args.out} blend={args.blend} tris={tris} bytes={size}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # surface a clear failure to the shell wrapper
        print(f"EXPORT_FAILED: {exc}", file=sys.stderr)
        raise

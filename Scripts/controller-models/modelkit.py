"""Shared Blender helpers for OmniEmu's controller models.

Model space, in centimetres: +x right, +y up, +z toward the viewer. `at`
turns that into Blender's Z-up space so the Y-up export arrives in SceneKit
as model space unchanged.
"""

import math
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

# Turns model space into Blender space: (x, y, z) -> (x, -z, y).
MODEL_TO_BLENDER = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))


def at(x, y, z):
    return MODEL_TO_BLENDER @ Vector((x, y, z))


def material(spec):
    name, color, roughness = spec
    existing = bpy.data.materials.get(name)
    if existing:
        return existing
    result = bpy.data.materials.new(name)
    result.use_nodes = True
    shader = next(n for n in result.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = roughness
    return result


def triangulate(mesh):
    """SceneKit draws many-sided faces but its hit test misses them, which
    would leave the flat tops of round buttons unclickable."""
    work = bmesh.new()
    work.from_mesh(mesh)
    bmesh.ops.triangulate(work, faces=work.faces)
    work.to_mesh(mesh)
    work.free()


def finish(obj, name, spec, parent=None):
    """Names the object and its mesh, shades it smooth and bakes its transform
    down to a plain translation so the app can animate it from its origin."""
    obj.name = name
    obj.data.name = f"{name}_mesh"
    obj.data.materials.clear()
    obj.data.materials.append(material(spec))
    bpy.context.view_layer.update()
    location = obj.matrix_world.translation.copy()
    obj.data.transform(Matrix.Translation(-location) @ obj.matrix_world)
    obj.matrix_world = Matrix.Translation(location)
    triangulate(obj.data)
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    obj.data.set_sharp_from_angle(angle=math.radians(35))
    if parent:
        bpy.context.view_layer.update()
        obj.parent = parent
        obj.matrix_parent_inverse = Matrix()
        obj.location = location - parent.matrix_world.translation
    return obj


def apply_modifiers(obj):
    bpy.context.view_layer.objects.active = obj
    for modifier in list(obj.modifiers):
        bpy.ops.object.modifier_apply(modifier=modifier.name)


def bevel(obj, width, segments=3):
    modifier = obj.modifiers.new("bevel", "BEVEL")
    modifier.width = width
    modifier.segments = segments
    modifier.limit_method = "ANGLE"
    apply_modifiers(obj)


def ellipsoid(center, radii):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=48, ring_count=24)
    obj = bpy.context.object
    obj.matrix_world = (
        Matrix.Translation(at(*center)) @ MODEL_TO_BLENDER @ Matrix.Diagonal((*radii, 1))
    )
    return obj


def disc(x, y, z, radius, height, bevel_width, normal=Vector((0, 0, 1)), segments=48):
    bpy.ops.mesh.primitive_cylinder_add(vertices=segments, radius=radius, depth=height)
    obj = bpy.context.object
    turn = Vector((0, 0, 1)).rotation_difference(normal).to_matrix().to_4x4()
    obj.matrix_world = Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER @ turn
    bevel(obj, bevel_width)
    return obj


def slab(x, y, z, size, bevel_width, roll=0.0):
    """Box of model-space `size`, bevelled at its real scale."""
    bpy.ops.mesh.primitive_cube_add(size=1)
    obj = bpy.context.object
    obj.data.transform(Matrix.Diagonal((*size, 1)))
    bevel(obj, bevel_width, segments=5)
    obj.matrix_world = (
        Matrix.Translation(at(x, y, z)) @ MODEL_TO_BLENDER @ Matrix.Rotation(roll, 4, "Z")
    )
    return obj


def output_path():
    """The file named after `--` on Blender's command line."""
    return sys.argv[sys.argv.index("--") + 1]


def start_empty_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def join(pieces):
    """Merges the pieces into the last one and returns it."""
    bpy.ops.object.select_all(action="DESELECT")
    for piece in pieces:
        piece.select_set(True)
    bpy.context.view_layer.objects.active = pieces[-1]
    bpy.ops.object.join()
    return bpy.context.object


def export(output, root):
    bpy.ops.wm.usd_export(
        filepath=output,
        export_animation=False,
        export_uvmaps=False,
        export_materials=True,
        generate_preview_surface=True,
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        root_prim_path=f"/{root}",
    )
    triangles = sum(
        len(polygon.vertices) - 2
        for obj in bpy.data.objects if obj.type == "MESH"
        for polygon in obj.data.polygons
    )
    print(f"exported {output}: {triangles} triangles")

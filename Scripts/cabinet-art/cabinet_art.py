"""What the scripts that render cabinets have in common: maps to paint and
shape with, materials, objects, and the picture itself.

One unit is a hundredth of a 1080-line display's height. The screens lie at
depth 0, where sizes are what a player sees.
"""

import math

import bpy
import numpy as np

SCREEN = (7.6, 5.7)
PIXELS = 200  # per unit
DISTANCE = 34.0  # of the camera

HALF_W, HALF_H = SCREEN[0] / 2, SCREEN[1] / 2
FONTS = "/System/Library/Fonts/Supplemental/"
LIGHTS_OUT = -1.6  # the depth around a shell


# --- Maps -------------------------------------------------------------------

def blur(field, radius):
    """Gaussian; the radius is in cells."""
    reach = max(1, int(radius * 3))
    kernel = np.exp(-0.5 * (np.arange(-reach, reach + 1) / radius) ** 2)
    kernel /= kernel.sum()
    for axis in (0, 1):
        padded = np.pad(field, [(reach, reach) if a == axis else (0, 0) for a in (0, 1)], mode="edge")
        field = np.apply_along_axis(lambda line: np.convolve(line, kernel, "valid"), axis, padded)
    return field


def noise(shape, cells, seed, octaves=4):
    """Cloudy, about -1 to 1. `cells` is the size of its largest blobs."""
    random = np.random.default_rng(seed)
    total = np.zeros(shape)
    for octave in range(octaves):
        size = [max(1, c / 2 ** octave) for c in cells]
        coarse = random.normal(size=[int(n / s) + 3 for n, s in zip(shape, size)])
        ys, xs = (np.arange(n) / s for n, s in zip(shape, size))
        y0, x0 = ys.astype(int), xs.astype(int)
        fy, fx = ys - y0, xs - x0
        fy, fx = (fy * fy * (3 - 2 * fy))[:, None], (fx * fx * (3 - 2 * fx))[None, :]
        top = coarse[y0][:, x0] * (1 - fx) + coarse[y0][:, x0 + 1] * fx
        bottom = coarse[y0 + 1][:, x0] * (1 - fx) + coarse[y0 + 1][:, x0 + 1] * fx
        total += (top * (1 - fy) + bottom * fy) / 2 ** octave
    return total / 1.4


def inside(x, y, corners):
    """How far inside a convex outline, given clockwise; negative outside."""
    distance = np.full(x.shape, np.inf)
    for (x0, y0), (x1, y1) in zip(corners, corners[1:] + corners[:1]):
        length = math.hypot(x1 - x0, y1 - y0)
        distance = np.minimum(distance, ((x - x0) * (y1 - y0) - (y - y0) * (x1 - x0)) / length)
    return distance


def cover(distance, softness):
    return np.clip(distance / softness + 0.5, 0, 1)


def screen_distance(x, y):
    """How far inside the opening: a rectangle, slightly swollen as a tube."""
    radius = 0.14
    swell_x = 0.05 * (1 - np.clip(np.abs(y) / HALF_H, 0, 1) ** 2)
    swell_y = 0.05 * (1 - np.clip(np.abs(x) / HALF_W, 0, 1) ** 2)
    # A little less than the picture, whose very edge it covers.
    dx = np.abs(x) - (HALF_W - 0.08 + swell_x) + radius
    dy = np.abs(y) - (HALF_H - 0.08 + swell_y) + radius
    return radius - np.hypot(np.maximum(dx, 0), np.maximum(dy, 0)) - np.minimum(np.maximum(dx, dy), 0)


# --- Materials ----------------------------------------------------------------

def image(name, pixels):
    rows, columns = pixels.shape[:2]
    made = bpy.data.images.new(name, columns, rows, alpha=False, float_buffer=True, is_data=True)
    full = np.ones((rows, columns, 4), dtype=np.float32)
    full[..., :3] = pixels if pixels.ndim == 3 else pixels[..., None]
    made.pixels.foreach_set(full.ravel())
    made.update()
    return made


def grain(material, scale, strength, distance):
    """The fine unevenness of a real surface."""
    nodes, links = material.node_tree.nodes, material.node_tree.links
    place, texture, bump = (nodes.new(k) for k in ("ShaderNodeTexCoord", "ShaderNodeTexNoise", "ShaderNodeBump"))
    texture.inputs["Scale"].default_value, texture.inputs["Detail"].default_value = scale, 3
    bump.inputs["Strength"].default_value, bump.inputs["Distance"].default_value = strength, distance
    links.new(place.outputs["Object"], texture.inputs["Vector"])
    links.new(texture.outputs["Fac"], bump.inputs["Height"])
    links.new(bump.outputs["Normal"], nodes["Principled BSDF"].inputs["Normal"])


def material(name, color, roughness=0.5, metallic=0.0, glow=0.0):
    made = bpy.data.materials.new(name)
    made.use_nodes = True
    shader = made.node_tree.nodes["Principled BSDF"]
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Metallic"].default_value = metallic
    if glow:
        shader.inputs["Emission Color"].default_value = (*color, 1)
        shader.inputs["Emission Strength"].default_value = glow
    return made


def textured(name, color, rough=None, glow=0.0):
    made = material(name, (1, 1, 1), 0.4)
    nodes, links = made.node_tree.nodes, made.node_tree.links
    shader = nodes["Principled BSDF"]
    for key, pixels, sockets in (("color", color, ["Base Color"] + (["Emission Color"] if glow else [])), ("rough", rough, ["Roughness"])):
        if pixels is None:
            continue
        node = nodes.new("ShaderNodeTexImage")
        node.image = image(f"{name} {key}", pixels)
        node.extension = "EXTEND"
        for socket in sockets:
            links.new(node.outputs["Color"], shader.inputs[socket])
    shader.inputs["Emission Strength"].default_value = glow
    return made


# --- Objects ------------------------------------------------------------------

def add(name, data, paint_material):
    data.materials.append(paint_material)
    made = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(made)
    return made


def sheet(name, x, y, z, paint_material, seen=None):
    """A surface through a grid of points, its texture laid on from the front.
    With `seen`, a `Picture`, the grid is what its camera sees."""
    rows, columns = x.shape
    data = bpy.data.meshes.new(name)
    index = np.arange(rows * columns).reshape(rows, columns)
    faces = np.stack([index[:-1, :-1], index[:-1, 1:], index[1:, 1:], index[1:, :-1]], axis=-1).reshape(-1, 4)
    data.vertices.add(rows * columns)
    points = seen.seen_at(x, y, z) if seen else (x, y, z)
    data.vertices.foreach_set("co", np.stack(points, axis=-1).astype(np.float32).ravel())
    data.loops.add(faces.size)
    data.loops.foreach_set("vertex_index", faces.ravel().astype(np.int32))
    data.polygons.add(len(faces))
    data.polygons.foreach_set("loop_start", np.arange(0, faces.size, 4, dtype=np.int32))
    data.update(calc_edges=True)
    u = (x - x.min()) / (x.max() - x.min())
    v = (y - y.min()) / (y.max() - y.min())
    layer = data.uv_layers.new()
    layer.data.foreach_set("uv", np.stack([u.ravel()[faces], v.ravel()[faces]], axis=-1).astype(np.float32).ravel())
    data.polygons.foreach_set("use_smooth", np.ones(len(faces), dtype=bool))
    return add(name, data, paint_material)


def box(name, low, high, paint_material, bevel=0.02):
    bpy.ops.mesh.primitive_cube_add(size=1, location=[(a + b) / 2 for a, b in zip(low, high)])
    made = bpy.context.object
    made.name = name
    made.scale = [b - a for a, b in zip(low, high)]
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    made.data.materials.append(paint_material)
    rounding = made.modifiers.new("bevel", "BEVEL")
    rounding.width, rounding.segments = bevel, 3
    return made


def text(words, x, y, z, size, paint_material, font, shear, stretch, fatten=0.0, tilt=0.0):
    """Printed, so as flat as it goes."""
    data = bpy.data.curves.new(words, "FONT")
    data.body = words
    data.font = bpy.data.fonts.load(FONTS + font, check_existing=True)
    data.size, data.shear = size, shear
    data.align_x, data.align_y = "CENTER", "CENTER"
    data.materials.append(paint_material)
    # An outline is the word many times over, all around: Blender's own leaves
    # spikes at sharp corners.
    turns = [math.tau * i / 32 for i in range(32)] if fatten else []
    for dx, dy in [(0, 0)] + [(fatten * math.cos(a), fatten * math.sin(a)) for a in turns]:
        made = bpy.data.objects.new(words, data)
        bpy.context.collection.objects.link(made)
        made.location = (x + dx, y + dy * math.cos(tilt), z + dy * math.sin(tilt))
        made.scale.x = stretch
        made.rotation_euler.x = tilt


def shaded(name, bottom, top, low, high, glow=0.0, roughness=0.42):
    """A print that runs from one colour to another, bottom to top."""
    made = material(name, bottom, roughness)
    nodes, links = made.node_tree.nodes, made.node_tree.links
    place, split, ramp = (nodes.new(k) for k in ("ShaderNodeTexCoord", "ShaderNodeSeparateXYZ", "ShaderNodeValToRGB"))
    for element, at, color in zip(ramp.color_ramp.elements, (0, 1), (bottom, top)):
        element.position, element.color = at, (*color, 1)
    span = nodes.new("ShaderNodeMapRange")
    span.inputs["From Min"].default_value, span.inputs["From Max"].default_value = low, high
    links.new(place.outputs["Object"], split.inputs["Vector"])
    links.new(split.outputs["Y"], span.inputs["Value"])
    links.new(span.outputs["Result"], ramp.inputs["Fac"])
    shader = nodes["Principled BSDF"]
    links.new(ramp.outputs["Color"], shader.inputs["Base Color"])
    links.new(ramp.outputs["Color"], shader.inputs["Emission Color"])
    shader.inputs["Emission Strength"].default_value = glow
    return made


def light(name, location, target, size, power, color):
    data = bpy.data.lights.new(name, "AREA")
    data.shape, data.size, data.size_y = "RECTANGLE", size[0], size[1]
    data.energy, data.color = power, color
    made = bpy.data.objects.new(name, data)
    made.location = location
    bpy.context.collection.objects.link(made)
    direction = made.location.copy()
    direction.x, direction.y, direction.z = (t - l for t, l in zip(target, location))
    made.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    return made


# --- The picture --------------------------------------------------------------

class Picture:
    """A cabinet with a screen at each side, and the camera before it."""

    def __init__(self, width, height, center, view_up):
        self.width, self.height = width, height
        self.center = center  # of each screen, from the middle
        self.view_up = view_up  # how far the picture's middle is above the screens'

    def seen_at(self, x, y, z):
        """The point at depth `z` that the camera sees where (x, y) is at 0."""
        nearer = 1 - z / DISTANCE
        return x * nearer, self.view_up + (y - self.view_up) * nearer, z

    def render(self, target, percent, samples):
        camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
        camera.data.sensor_width = 36
        camera.data.lens = 36 * DISTANCE / self.width
        camera.location = (0, self.view_up, DISTANCE)
        bpy.context.collection.objects.link(camera)

        scene = bpy.context.scene
        scene.camera = camera
        render = scene.render
        render.engine = "CYCLES"
        render.resolution_x, render.resolution_y = round(self.width * PIXELS), round(self.height * PIXELS)
        render.resolution_percentage = percent
        render.image_settings.file_format = "PNG"
        render.image_settings.color_mode = "RGB"
        render.filepath = target + ".raw.png"
        scene.view_settings.view_transform = "AgX"
        scene.view_settings.exposure = 0.85
        scene.view_settings.look = "AgX - Medium High Contrast"
        scene.cycles.samples = samples
        scene.cycles.use_denoising = True
        # On the CPU: compiling the GPU kernels took longer than the render.
        scene.cycles.device = "CPU"
        bpy.ops.render.render(write_still=True)
        self.finish(render.filepath, target)

    def finish(self, source, target):
        """Opens the screens, and adds what a camera would."""
        rendered = bpy.data.images.load(source)
        # As stored in the file: no conversion on the way in or out.
        rendered.colorspace_settings.name = "Non-Color"
        columns, rows = rendered.size
        pixels = np.empty(rows * columns * 4, dtype=np.float32)
        rendered.pixels.foreach_get(pixels)
        pixels = pixels.reshape(rows, columns, 4).astype(np.float64)
        x = ((np.arange(columns) + 0.5) / columns - 0.5) * self.width
        y = ((np.arange(rows) + 0.5) / rows - 0.5) * self.height + self.view_up
        x, y = np.meshgrid(x, y)
        pixels[..., :3] += np.random.default_rng(1).normal(0, 0.008, (rows, columns, 1))
        opening = np.maximum(screen_distance(x + self.center, y), screen_distance(x - self.center, y))
        open_ = cover(opening, self.width / columns * 1.5)
        # The frame shades the glass next to it, most from above.
        shade = 0.62 * np.exp(-np.clip(opening, 0, None) / 0.07)
        above = np.clip(HALF_H - y, 0, None)
        shade = np.maximum(shade, 0.30 * np.exp(-above / 0.22))
        alpha = 1 - open_ * (1 - shade)
        pixels[..., :3] *= (1 - open_)[..., None] / np.maximum(alpha, 1e-6)[..., None]
        pixels[..., 3] = alpha
        done = bpy.data.images.new("done", columns, rows, alpha=True, float_buffer=False, is_data=True)
        done.alpha_mode = "STRAIGHT"
        done.pixels.foreach_set(np.clip(pixels, 0, 1).astype(np.float32).ravel())
        done.filepath_raw, done.file_format = target, "PNG"
        done.save()


def arguments(argv):
    """The file to make, its size in percent and the samples per pixel."""
    given = argv[argv.index("--") + 1:]
    return given[0], int(given[1]) if len(given) > 1 else 100, int(given[2]) if len(given) > 2 else 96

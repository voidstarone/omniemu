"""Renders what moves on build_twin_racer.py's cabinets: each player's steering
wheel, and their gear stick in several poses.

    /Applications/Blender.app/Contents/MacOS/Blender --background \
        --factory-startup --python Scripts/cabinet-art/build_twin_racer_parts.py \
        -- folder [percent] [samples]

A wheel is seen straight on, with nothing around it: the player turns it, and
then tilts it as it is on the cabinet. A stick has the dashboard around it, so
that its shadow moves as well, and fades out at the edges. Its poses are side by
side, from the lower gear to the higher. `SteeringWheelPart` and `GearStickPart`
in LibretroPlayerLib hold the same sizes.
"""

import math
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_twin_racer import CENTER, PICTURE, STICK_LEAN, WHEEL, WHEEL_DEPTH, WHEEL_TILT, assemble  # noqa: E402
from cabinet_art import add_noise, arguments, expose, load, save  # noqa: E402

WHEEL_SIZE = 4.4
STICK = (2.40, 3.55, -6.30, -4.70)  # beside a screen's middle: left, right, low, high
POSES = 7
SOFT = 0.05  # over how much a stick's edges fade


def render_wheel(turning, center, target, percent, samples):
    x, y, z = PICTURE.seen_at(center + WHEEL[0], WHEEL[1], WHEEL_DEPTH)
    away = 8
    camera = bpy.data.objects.new("front", bpy.data.cameras.new("front"))
    camera.data.type, camera.data.ortho_scale = "ORTHO", WHEEL_SIZE
    camera.location = (x, y - away * math.sin(WHEEL_TILT), z + away * math.cos(WHEEL_TILT))
    camera.rotation_euler.x = WHEEL_TILT
    bpy.context.collection.objects.link(camera)
    shown = {made: made.visible_camera for made in bpy.data.objects}
    for made in shown:
        made.visible_camera = made in turning
    source = target + ".raw.png"
    expose(camera, (WHEEL_SIZE, WHEEL_SIZE), source, percent, samples, clear=True)
    for made, was in shown.items():
        made.visible_camera = was
    pixels = load(source)
    add_noise(pixels)
    save(target, pixels)


def render_stick(lever, center, target, percent, samples):
    left, right, low, high = STICK
    poses = []
    for pose in np.linspace(-1, 1, POSES):
        lever.rotation_euler.x = -pose * STICK_LEAN
        source = f"{target}.{len(poses)}.raw.png"
        PICTURE.shoot(source, percent, samples, (center + left, center + right, low, high))
        pixels = load(source)
        add_noise(pixels)
        rows, columns = pixels.shape[:2]
        x = (np.arange(columns) + 0.5) / columns * (right - left)
        y = (np.arange(rows) + 0.5) / rows * (high - low)
        x, y = np.meshgrid(np.minimum(x, x[::-1]), np.minimum(y, y[::-1]))
        pixels[..., 3] = np.clip(x / SOFT, 0, 1) * np.clip(y / SOFT, 0, 1)
        poses.append(pixels)
    lever.rotation_euler.x = 0
    save(target, np.concatenate(poses, axis=1))


def main():
    folder, percent, samples = arguments(sys.argv)
    moving = assemble(percent)
    for number, center, (turning, lever) in zip((1, 2), (-CENTER, CENTER), moving):
        render_wheel(turning, center, os.path.join(folder, f"twin_racer_wheel_{number}.png"), percent, samples)
        render_stick(lever, center, os.path.join(folder, f"twin_racer_stick_{number}.png"), percent, samples)


main()

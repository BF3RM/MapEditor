#!/usr/bin/env python3
"""Make a level's textures readable by a DCC, without touching the authoritative stage.

BF3 ships DDS and the exporter points materials straight at it, which is correct: DDS is what the
game reads and what a rebuild must produce. Blender cannot read most of it -- measured on mp_001,
3 of 636 textures loaded, so 118 materials came in untextured and the level rendered grey.

So a DCC gets its own copy: PNGs beside the DDS, and a SIDECAR stage whose material inputs point at
them. The original stage keeps its DDS paths, because that is the one an import has to read back.

Converted lazily: a PNG that is newer than its DDS is left alone, so re-exporting a level does not
re-encode 636 textures every time.
"""
import os
import shutil

from pxr import Sdf, Usd, UsdShade


def convert(texture_dir, out_dir=None):
    """DDS -> PNG for everything in a texture directory. -> (converted, skipped, failed)."""
    from PIL import Image

    out_dir = out_dir or os.path.join(texture_dir, "png")
    os.makedirs(out_dir, exist_ok=True)
    made = skipped = failed = 0

    for name in sorted(os.listdir(texture_dir)):
        if not name.lower().endswith(".dds"):
            continue

        src = os.path.join(texture_dir, name)
        dst = os.path.join(out_dir, name[:-4] + ".png")

        if os.path.exists(dst) and os.path.getmtime(dst) >= os.path.getmtime(src):
            skipped += 1
            continue

        try:
            Image.open(src).convert("RGBA").save(dst)
            made += 1
        except Exception:                                            # noqa: BLE001
            # A format Pillow cannot decode is REPORTED, not skipped silently: a material that
            # renders grey because its texture failed looks exactly like a material with no texture.
            failed += 1

    return made, skipped, failed


def sidecar(stage_path, out_path, png_dir):
    """A copy of the stage whose texture inputs point at PNGs. -> (rewritten, missing)."""
    shutil.copy(stage_path, out_path)
    stage = Usd.Stage.Open(out_path)
    rewritten = missing = 0

    for prim in stage.Traverse():
        if not prim.IsA(UsdShade.Shader):
            continue

        attr = prim.GetAttribute("inputs:file")

        if not attr or not attr.Get():
            continue

        path = str(attr.Get()).strip("@")

        if not path.lower().endswith(".dds"):
            continue

        png = os.path.join(png_dir, os.path.basename(path)[:-4] + ".png")

        if not os.path.exists(png):
            missing += 1
            continue

        attr.Set(Sdf.AssetPath(png))
        rewritten += 1

    stage.GetRootLayer().Save()

    return rewritten, missing

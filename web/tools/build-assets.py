#!/usr/bin/env -S uv run --script
# /// script
# dependencies = ["fonttools", "brotli", "pillow"]
# ///
"""Regenerates the web fonts and the icon images from the app's own resources. Run after those change."""
import pathlib, subprocess
from PIL import Image

root = pathlib.Path(__file__).resolve().parents[2]
web = root / "web"

fonts = root / "Sources/PopAllInOneCore/WordmarkFonts"
for name in ("PlusJakartaSans", "Caveat"):
    subprocess.run(["pyftsubset", str(fonts / f"{name}.ttf"), "--unicodes=U+0020-007E,U+00A0-00FF,U+2013,U+2018-201D,U+2026,U+2190-2193,U+2318,U+2325,U+21E7",
                    "--layout-features=*", "--flavor=woff2", f"--output-file={web / 'public/fonts' / name}.woff2"], check=True)

icon = Image.open(root / "Resources/AppIcon.png").convert("RGBA")
for size in (32, 180, 512):
    icon.resize((size, size), Image.LANCZOS).save(web / f"public/icon-{size}.png", optimize=True)

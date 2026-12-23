#!/usr/bin/env python3
"""Step 4: the pictures of single panels, as small WebP files. Needs Pillow."""
from pathlib import Path
from PIL import Image

out = Path(__file__).parent / "out"
to = Path(__file__).parent / "../../public/media"
for lang in ("en", "zh"):
    for shot, name, width in (("translate-12", "translate", 920), ("ai", "ai", 1040), ("history", "history", 1680), ("settings", "settings", 1472), ("review", "review", 1120), ("guide-0", "guide", 1760)):
        image = Image.open(out / f"{shot}-{lang}.png")
        image = image.resize((width, round(image.height * width / image.width)), Image.LANCZOS)
        image.save(to / f"{name}-{lang}.webp", quality=88, method=6)
        print(name, lang, image.size)
Image.open(out / "dmg@2x.png").convert("RGB").save(to / "dmg.webp", quality=92, method=6)

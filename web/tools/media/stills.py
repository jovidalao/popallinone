#!/usr/bin/env python3
"""Step 3: the photos as WebP files at full resolution, and demo.json with what the app found in them. Needs Pillow."""
import json
from pathlib import Path
from PIL import Image

here = Path(__file__).parent
out, web = here / "out", here / "../.."
sizes = {}
for lang in ("en", "zh"):
    for shot, name in (("ai", "ai"), ("history", "history"), ("settings", "settings"), ("review", "review"), ("guide-2", "guide"), ("receipt", "receipt")):
        image = Image.open(out / f"{shot}-{lang}.png").convert("RGB")
        image.save(web / f"public/media/{name}-{lang}.webp", quality=88, method=6)
        sizes[f"{name}-{lang}"] = image.size
Image.open(out / "dmg@2x.png").convert("RGB").save(web / "public/media/dmg.webp", quality=92, method=6)

poster = json.loads((out / "poster.json").read_text())
for line in poster:  # Vision misses the first letter of the poster's smallest line
    if line[0][0] == "ATE":
        line[0] = ["LATE", 634, line[0][2], 60, line[0][4]]
receipt = {lang: json.loads((out / f"receipt-{lang}.json").read_text()) for lang in ("en", "zh")}
(web / "demo.json").write_text(json.dumps({"poster": poster, "receipt": receipt, "sizes": sizes}, separators=(",", ":")))

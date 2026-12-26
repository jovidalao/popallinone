"""Makes the Windows icons from those of the Mac app: python3 make_icon.py. Needs Pillow. The results are in the repository."""
import io
import pathlib
import struct

from PIL import Image

root = pathlib.Path(__file__).resolve().parents[2]
sizes = [16, 20, 24, 32, 40, 48, 64, 256]


def make(image, target):
    # The Mac keeps a wide margin for the shadow. Windows has none, so the picture would look smaller than its neighbours.
    box = image.getchannel("A").point(lambda a: 255 if a > 200 else 0).getbbox()
    side = max(box[2] - box[0], box[3] - box[1])
    x, y = (box[0] + box[2] - side) // 2, (box[1] + box[3] - side) // 2
    image = image.crop((x, y, x + side, y + side))
    pictures = []
    for size in sizes:
        file = io.BytesIO()
        image.resize((size, size), Image.LANCZOS).save(file, "PNG", optimize=True)
        pictures.append(file.getvalue())
    offset = 6 + 16 * len(sizes)
    with open(target, "wb") as out:
        out.write(struct.pack("<HHH", 0, 1, len(sizes)))
        for size, data in zip(sizes, pictures):
            out.write(struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(data), offset))
            offset += len(data)
        out.writelines(pictures)


assets = root / "windows/src/PopAllInOne.App/Assets"
make(Image.open(root / "macos/Resources/AppIcon.png").convert("RGBA"), assets / "App.ico")
make(Image.open(root / "macos/Resources/PluginIcon.icns").convert("RGBA"), assets / "Plugin.ico")

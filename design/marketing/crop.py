"""README pictures: crops of real Vane windows, rounded, nothing drawn on top.
Retake the four windows with `Vane --snapshot` (2600x1632), then: python3 design/marketing/crop.py"""
from pathlib import Path
from PIL import Image, ImageDraw

HERE = Path(__file__).parent
OUT = HERE.parent.parent / "docs/marketing"
SHOTS = {  # name: (window, crop box, width)
    "hero": ("themed", (0, 0, 2600, 1632), 2000),
    "folders": ("themed", (0, 180, 815, 820), 815),
    "shelf": ("themed", (0, 1028, 815, 1632), 815),
    "palette": ("palette", (640, 330, 1960, 1310), 1240),
    "reader": ("reader", (780, 0, 2600, 1348), 1240),
    "dark": ("dark", (0, 0, 2600, 1632), 2000),
}
for name, (window, box, width) in SHOTS.items():
    im = Image.open(HERE / f"{window}.png").convert("RGB").crop(box)
    im = im.resize((width, round(im.height * width / im.width)), Image.LANCZOS)
    mask = Image.new("L", (im.width * 2, im.height * 2))
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, mask.width - 1, mask.height - 1), 56, fill=255)
    im.putalpha(mask.resize(im.size, Image.LANCZOS))
    im.save(OUT / f"{name}.png", optimize=True)

#!/usr/bin/env python3
"""Generate the checked-in AsterTune artwork and platform icons (requires Pillow)."""

import argparse
import io
import json
import struct
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets/branding/astertune.jpeg"
LANCZOS = Image.Resampling.LANCZOS


def generate():
    with Image.open(SOURCE) as source:
        artwork = ImageOps.exif_transpose(source).convert("RGB")
    if artwork.width != artwork.height or artwork.width < 1024:
        raise ValueError("Use a square source image of at least 1024 pixels.")
    size = artwork.width
    crop = round(size * 0.12)
    small_artwork = artwork.crop((crop, crop, size - crop, size - crop))

    def desktop_icon(pixels, macos=False):
        art = small_artwork if pixels <= 48 else artwork
        canvas = Image.new("RGBA", (1024, 1024))
        inset = 100 if macos else 0
        edge = 1024 - 2 * inset
        mask = Image.new("L", (edge, edge))
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, edge - 1, edge - 1),
                                               radius=round(edge * 0.21), fill=255)
        canvas.paste(art.resize((edge, edge), LANCZOS), (inset, inset), mask)
        return canvas.resize((pixels, pixels), LANCZOS)

    outputs = {}

    def png(path, image, pixels=None):
        buffer = io.BytesIO()
        if pixels:
            image = image.resize((pixels, pixels), LANCZOS)
        image.save(buffer, "PNG", optimize=True)
        outputs[path] = buffer.getvalue()

    def ico(path, sizes):
        # Encode each frame separately so the small frames can use a tighter crop.
        directory = bytearray(struct.pack("<HHH", 0, 1, len(sizes)))
        frames = bytearray()
        for pixels in sizes:
            frame = io.BytesIO()
            desktop_icon(pixels).save(frame, "PNG")
            contents = frame.getvalue()
            edge = pixels % 256
            offset = 6 + len(sizes) * 16 + len(frames)
            directory.extend(struct.pack("<BBBBHHII", edge, edge, 0, 0, 1, 32,
                                         len(contents), offset))
            frames.extend(contents)
        outputs[path] = bytes(directory + frames)

    png("assets/icons/astertune.png", artwork, 512)
    png("assets/icons/astertune_icon.png", desktop_icon(128))
    png("assets/tray/tray_icon.png", desktop_icon(48))
    ico("assets/tray/tray_icon.ico", (16, 20, 24, 32, 48))
    ico("windows/runner/resources/app_icon.ico", (16, 20, 24, 32, 48, 64, 128, 256))
    png("web/favicon.png", desktop_icon(48))
    png("ghpage/src/lib/assets/astertune.png", desktop_icon(128))

    # Let round and squircle launchers crop the outer orbit without losing the note.
    layer_size = round(size * 0.84)
    margin = (size - layer_size) // 2
    background = artwork.filter(ImageFilter.GaussianBlur(size * 0.045))
    foreground = Image.new("RGBA", artwork.size)
    mask = Image.new("L", (layer_size, layer_size))
    feather = round(size * 0.035)
    ImageDraw.Draw(mask).rectangle((feather, feather, layer_size - feather - 1,
                                    layer_size - feather - 1), fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(feather / 3))
    note = artwork.resize((layer_size, layer_size), LANCZOS)
    note.putalpha(mask)
    foreground.paste(note, (margin, margin))
    padded = Image.alpha_composite(background.convert("RGBA"), foreground).convert("RGB")

    android = "android/app/src/main/res"
    for density, pixels in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96),
                            ("xxhdpi", 144), ("xxxhdpi", 192)):
        for name in ("ic_launcher", "launcher_icon"):
            png(f"{android}/mipmap-{density}/{name}.png", artwork, pixels)
        layer_pixels = pixels * 108 // 48
        png(f"{android}/drawable-{density}/ic_launcher_background.png", background, layer_pixels)
        png(f"{android}/drawable-{density}/ic_launcher_foreground.png", foreground, layer_pixels)

    for pixels in (192, 512):
        png(f"web/icons/Icon-{pixels}.png", artwork, pixels)
        png(f"web/icons/Icon-maskable-{pixels}.png", padded, pixels)

    for platform in ("ios", "macos"):
        catalog = f"{platform}/Runner/Assets.xcassets/AppIcon.appiconset"
        entries = json.loads((ROOT / catalog / "Contents.json").read_text(encoding="utf-8"))
        for entry in entries["images"]:
            pixels = round(float(entry["size"].split("x")[0]) * int(entry["scale"][0]))
            path = f"{catalog}/{entry['filename']}"
            if path not in outputs:
                if platform == "macos":
                    png(path, desktop_icon(pixels, macos=True))
                else:
                    png(path, artwork, pixels)

    listing = "fastlane/metadata/android/en-US/images"
    png(f"{listing}/icon.png", artwork, 512)
    banner = ImageOps.fit(artwork, (1024, 500), method=LANCZOS)
    banner = Image.blend(banner.filter(ImageFilter.GaussianBlur(26)),
                         Image.new("RGB", banner.size, "#15172f"), 0.72)
    mark = desktop_icon(304)
    banner.paste(mark, (80, 98), mark)
    fonts = ROOT / "assets/fonts/Unageo"
    draw = ImageDraw.Draw(banner)
    draw.text((440, 218), "AsterTune", fill="white", anchor="lm",
              font=ImageFont.truetype(fonts / "Unageo-Bold.ttf", 81))
    draw.text((444, 295), "Open-source local music player", fill="#e5e7f9", anchor="lm",
              font=ImageFont.truetype(fonts / "Unageo-Medium.ttf", 29))
    png(f"{listing}/featureGraphic.png", banner)
    return outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Do not write files; check for drift.")
    args = parser.parse_args()
    stale = []
    outputs = generate()
    for relative, expected in outputs.items():
        path = ROOT / relative
        if path.is_file() and path.read_bytes() == expected:
            continue
        if args.check:
            stale.append(relative)
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(expected)
    if stale:
        parser.exit(1, "Missing or out of date:\n  " + "\n  ".join(stale) + "\n")
    print(f"{'Verified' if args.check else 'Generated'} {len(outputs)} AsterTune assets.")


if __name__ == "__main__":
    main()

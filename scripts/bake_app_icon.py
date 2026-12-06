#!/usr/bin/env python3
"""
Bake a 1024x1024 source artwork into iOS 18+ 3-state AppIcon PNG assets:
  - AppIcon-Default.png (full RGB, sRGB, lossless PNG)
  - AppIcon-Dark.png    (deeper obsidian backdrop contrast + luminous amber ember pop)
  - AppIcon-Tinted.png  (high-contrast monochrome grayscale for iOS 18 Tinted Home Screen)

Usage:
  python scripts/bake_app_icon.py <source_image_path> [output_appiconset_dir]
"""

import sys
from pathlib import Path

try:
    from PIL import Image, ImageEnhance, ImageOps
except ImportError as exc:
    sys.stderr.write("Pillow is required: pip install pillow\n")
    raise SystemExit(1) from exc


def center_crop_square(img: Image.Image) -> Image.Image:
    w, h = img.size
    side = min(w, h)
    left = (w - side) // 2
    top = (h - side) // 2
    return img.crop((left, top, left + side, top + side))


def bake_icons(source_path: Path, out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    src = Image.open(source_path).convert("RGB")
    base = center_crop_square(src).resize((1024, 1024), Image.Resampling.LANCZOS)

    # 1. Default 1024x1024 PNG (opaque RGB per Apple AppIcon guideline)
    default_path = out_dir / "AppIcon-Default.png"
    base.save(default_path, format="PNG", optimize=True)

    # 2. Dark 1024x1024 PNG (deeper obsidian blacks + slightly richer warm amber glow)
    dark = ImageEnhance.Brightness(base).enhance(0.90)
    dark = ImageEnhance.Contrast(dark).enhance(1.14)
    dark = ImageEnhance.Color(dark).enhance(1.10)
    dark_path = out_dir / "AppIcon-Dark.png"
    dark.save(dark_path, format="PNG", optimize=True)

    # 3. Tinted 1024x1024 PNG (crisp monochrome luminance for iOS 18 system tinting)
    tinted = ImageOps.grayscale(base)
    tinted = ImageEnhance.Contrast(tinted).enhance(1.22).convert("RGB")
    tinted_path = out_dir / "AppIcon-Tinted.png"
    tinted.save(tinted_path, format="PNG", optimize=True)

    print(f"Baked 3-state AppIcon assets into: {out_dir}")
    for p in (default_path, dark_path, tinted_path):
        im = Image.open(p)
        print(f"  - {p.name}: {im.size[0]}x{im.size[1]} ({im.mode}, {p.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Usage: python scripts/bake_app_icon.py <source_image> [output_dir]")
        raise SystemExit(2)
    src_file = Path(sys.argv[1])
    target_dir = (
        Path(sys.argv[2])
        if len(sys.argv) >= 3
        else Path("ios/Lgerkino/Resources/Assets.xcassets/AppIcon.appiconset")
    )
    bake_icons(src_file, target_dir)

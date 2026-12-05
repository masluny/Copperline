"""Builds the iPadOS app icons from the CrankUp mark, in the geometry of brand/make_icons.py.

    python3 ipados/make_icons.py

Needs rsvg-convert (brew install librsvg). Writes the light, dark and tinted 1024 px icons
into ipados/Resources/Assets.xcassets/AppIcon.appiconset. iPadOS rounds the corners itself,
so the icons are full-bleed squares.
"""
import pathlib
import subprocess
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"
CABLE = "M117.9,30.5 A62,62 0 1 0 78,140 L110,140"
# Visual bounds of the regular mark (left, top, right, bottom), as in brand/make_icons.py.
LEFT, TOP, RIGHT, BOTTOM = 1, 1, 244, 167.6


def mark(ink, accent, ring=None):
    """The cable that draws the C, the plug's grip and collar, the sleeve, the ring and the tip."""
    return (f'<path d="{CABLE}" fill="none" stroke="{ink}" stroke-width="30" stroke-linecap="round" stroke-linejoin="round"/>'
            f'<rect x="106" y="112.4" width="55.2" height="55.2" rx="8.4" fill="{ink}"/>'
            f'<rect x="158.8" y="120.8" width="12" height="38.4" rx="2.4" fill="{ink}"/>'
            f'<rect x="169.6" y="129.2" width="43.2" height="21.6" fill="{accent}"/>'
            f'<rect x="211.6" y="129.2" width="7.2" height="21.6" fill="{ring or ink}"/>'
            f'<path d="M217.6,129.2 L228.4,129.2 Q240.4,129.2 244,140 Q240.4,150.8 228.4,150.8 L217.6,150.8 Z" fill="{accent}"/>')


def icon(background, ink, accent, ring=None, fill=0.64):
    size = 1024
    s = fill * size / (RIGHT - LEFT)
    tx, ty = size / 2 - (LEFT + RIGHT) / 2 * s, size / 2 - (TOP + BOTTOM) / 2 * s
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {size} {size}" width="{size}" height="{size}">'
            f'{background}<g transform="translate({tx:.3f},{ty:.3f}) scale({s:.5f})">{mark(ink, accent, ring)}</g></svg>')


def gradient(top, bottom):
    return (f'<defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{top}"/>'
            f'<stop offset="1" stop-color="{bottom}"/></linearGradient></defs><rect width="1024" height="1024" fill="url(#bg)"/>')


def render(svg, path):
    with tempfile.NamedTemporaryFile("w", suffix=".svg", delete=False) as f:
        f.write(svg)
    subprocess.run(["rsvg-convert", "-w", "1024", "-h", "1024", "-o", str(path), f.name], check=True)
    pathlib.Path(f.name).unlink()


OUT.mkdir(parents=True, exist_ok=True)
# Light: the white paper tile of the macOS and Windows icons.
render(icon(gradient("#FFFFFF", "#F2F0EB"), "#1C1B19", "#0C7F79"), OUT / "AppIcon.png")
# Dark: the app's dark paper with light ink and the dark-mode sea green.
render(icon(gradient("#2A2A27", "#171716"), "#EDEAE3", "#3DBDB3"), OUT / "AppIcon-Dark.png")
# Tinted: greyscale on black; iPadOS colours it.
render(icon('<rect width="1024" height="1024" fill="#000000"/>', "#FFFFFF", "#9A9A9A", ring="#FFFFFF"), OUT / "AppIcon-Tinted.png")
print(f"Icons written to {OUT}")

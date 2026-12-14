"""Development-only artwork export for the installer window. Pillow is not used at build time.

Selkeä's installer window (MAC.md, Direction A), adapted from Kuulas's
packaging/dmg/render_backgrounds.py: Headphoner's name, its colour bar and
the system font (SF) in place of DejaVu Sans. Run on a Mac:

    python3 packaging/dmg/render_backgrounds.py
"""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

BASE = Path(__file__).resolve().parent
SF = "/System/Library/Fonts/SFNS.ttf"
NAME, COLOR = "Headphoner", "#63e29a"  # the app icon's EQ-bar green

# Kuulas's catalog text (dmg.*), Finnish first (owner, November 2026).
COPY = {
    "welcome": "Tervetuloa / Welcome",
    "install_fi": "Asenna vetämällä ohjelma Ohjelmat-kansioon.",
    "install_en": "Drag the app to Applications to install.",
    "open": "Avaa Ohjelmat-kansiosta. / Open from Applications.",
}


def font(size, weight="Regular"):
    f = ImageFont.truetype(SF, size)
    f.set_variation_by_name(weight)
    return f


def draw():
    im = Image.new("RGB", (4096, 2160), "#171a20")
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((30, 30, 36, 142), 3, fill=COLOR)
    d.text((54, 22), NAME, font=font(31, "Bold"), fill="#f6f5f0")
    d.text((55, 65), COPY["welcome"], font=font(17), fill="#bdc4ce")
    d.text((55, 101), COPY["install_fi"], font=font(17), fill="#f6f5f0")
    d.text((55, 128), COPY["install_en"], font=font(17), fill="#bdc4ce")
    for x in [96, 473]:
        d.rounded_rectangle((x, 166, x + 206, 373), 24, fill="#eef0ed")
    d.text((388, 221), "→", font=font(54), fill="#bfc8d2", anchor="mt")
    d.text((55, 396), COPY["open"], font=font(16), fill="#bdc4ce")
    return im


if __name__ == "__main__":
    draw().save(BASE / "welcome-headphoner.png", dpi=(72, 72))

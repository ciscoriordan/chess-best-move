#!/usr/bin/env python3
"""Render Google Play listing artwork from the Android icon and a native capture."""

import argparse
import io
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

from PIL import Image, ImageDraw, ImageFont


ROOT = Path(__file__).resolve().parents[2]
DRAWABLE = ROOT / "Android/app/src/main/res/drawable/chess_icon.xml"
WORDMARK = ROOT / "App/Resources/Assets.xcassets/HomeWordmark.imageset/wordmark@3x.png"
TYPEFACE = ROOT / "design/fonts/IBMPlexSans-Variable.ttf"
ANDROID = "{http://schemas.android.com/apk/res/android}"


def render_icon():
    vector = ET.parse(DRAWABLE).getroot()
    svg = ET.Element("svg", xmlns="http://www.w3.org/2000/svg", viewBox="0 0 108 108")
    for path in vector.findall("path"):
        shape = ET.SubElement(svg, "path", d=path.attrib[ANDROID + "pathData"])
        shape.set("fill", path.get(ANDROID + "fillColor", "none"))
        for android_name, svg_name in (
            ("strokeColor", "stroke"), ("strokeWidth", "stroke-width"),
            ("strokeLineCap", "stroke-linecap"), ("strokeLineJoin", "stroke-linejoin"),
        ):
            value = path.get(ANDROID + android_name)
            if value:
                shape.set(svg_name, value)
    png = subprocess.check_output(["rsvg-convert", "-w", "512", "-h", "512"], input=ET.tostring(svg))
    return Image.open(io.BytesIO(png)).convert("RGB")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path, help="native Android analysis screenshot")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)

    icon = render_icon()
    icon.save(args.output / "icon.png", optimize=True)

    graphic = Image.new("RGB", (1024, 500), "#26251f")
    draw = ImageDraw.Draw(graphic)
    graphic.paste(icon.resize((52, 52), Image.Resampling.LANCZOS), (60, 62))
    wordmark = Image.open(WORDMARK).convert("RGBA")
    wordmark.thumbnail((330, 42), Image.Resampling.LANCZOS)
    graphic.paste("#f4f2e8", (127, 67, 127 + wordmark.width, 67 + wordmark.height), wordmark.getchannel("A"))

    headline = ImageFont.truetype(TYPEFACE, 55)
    headline.set_variation_by_name("SemiBold")
    draw.multiline_text((60, 156), "Find your\nnext chess move", font=headline, fill="#f4f2e8", spacing=0)
    detail = ImageFont.truetype(TYPEFACE, 26)
    draw.text((62, 316), "From a screenshot or photo", font=detail, fill="#a2de57")
    draw.text((62, 356), "Analysis runs on your device", font=detail, fill="#cfccbe")

    with Image.open(args.capture) as capture:
        if capture.width * 16 != capture.height * 9:
            parser.error("capture must have a native 9:16 aspect ratio")
        phone = capture.convert("RGB").resize((234, 416), Image.Resampling.LANCZOS)
    draw.rounded_rectangle((677, 30, 934, 470), radius=27, fill="#36342b", outline="#656256", width=2)
    mask = Image.new("L", phone.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, phone.width - 1, phone.height - 1), radius=16, fill=255)
    graphic.paste(phone, (689, 42), mask)
    graphic.save(args.output / "feature-graphic.png", optimize=True)


if __name__ == "__main__":
    main()

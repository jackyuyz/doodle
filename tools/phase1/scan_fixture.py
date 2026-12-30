"""Rasterize the synthetic linear-functions workbook into unique grayscale scans."""
import argparse
from io import BytesIO
from pathlib import Path
from random import Random
from subprocess import check_output

from PIL import Image, ImageChops
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen.canvas import Canvas
from pdf_fixture import workbook


def scans(path, pages):
    original = BytesIO()
    workbook(original, pages)
    rng = Random(712)
    shades = bytes(244 + x % 12 for x in range(256))
    result = Canvas(str(path), pagesize=(540, 720), invariant=True, pageCompression=1)
    for number in range(1, pages + 1):
        raw = check_output(["pdftoppm", "-r", "300", "-gray", "-f", str(number), "-l",
                            str(number), "-singlefile", "-"], input=original.getvalue())
        page = Image.open(BytesIO(raw))
        assert page.size == (2250, 3000)
        noise = Image.frombytes("L", page.size, rng.randbytes(2250 * 3000).translate(shades))
        jpeg = BytesIO()
        ImageChops.darker(page, noise).save(jpeg, format="JPEG", quality=80)
        jpeg.seek(0)
        result.drawImage(ImageReader(jpeg), 0, 0, width=540, height=720)
        result.showPage()
    result.save()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--pages", type=int, default=100)
    args = parser.parse_args()
    if args.output.exists() or not 1 <= args.pages <= 100:
        parser.error("Use a new output path and 1 to 100 pages.")
    scans(args.output, args.pages)
    print(f"{args.pages} pages, {args.output.stat().st_size:,} bytes")

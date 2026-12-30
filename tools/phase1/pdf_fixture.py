"""Generate a small vector-only workbook for PDF import and alignment tests."""
import argparse
from pathlib import Path
from reportlab.pdfgen.canvas import Canvas
from reportlab.lib.colors import HexColor


def workbook(path, pages):
    pdf = Canvas(str(path) if isinstance(path, Path) else path, pagesize=(540, 720), invariant=True, pageCompression=1)
    pdf.setTitle("Doodle · Linear functions")
    dark, jade, light = map(HexColor, ("#162f33", "#0a6e5c", "#d6e6e4"))
    pdf.beginForm("worksheet", 0, 0, 540, 720)
    pdf.setFillColor(jade)
    pdf.setFont("Helvetica-Bold", 11)
    pdf.drawString(40, 668, "DOODLE     /     ALGEBRA")
    pdf.setFillColor(dark)
    pdf.setFont("Helvetica-Bold", 26)
    pdf.drawString(40, 610, "Linear functions")
    pdf.setFont("Helvetica", 13)
    pdf.drawString(40, 580, "Plot the intercept. Use the slope to find a second point and draw the line.")
    pdf.setStrokeColor(light)
    pdf.setLineWidth(0.6)
    for tick in range(-10, 11):
        pdf.line(270 + tick * 16, 173, 270 + tick * 16, 493)
        pdf.line(110, 333 + tick * 16, 430, 333 + tick * 16)
    pdf.setStrokeColor(jade)
    pdf.setLineWidth(1.25)
    pdf.line(106, 333, 434, 333)
    pdf.line(270, 169, 270, 497)
    pdf.setFont("Helvetica", 10)
    for x, y, label in [(440, 330, "x"), (267, 505, "y"), (259, 320, "0"),
                        (345, 320, "5"), (182, 320, "-5"), (258, 410, "5"), (255, 250, "-5")]:
        pdf.drawString(x, y, label)
    pdf.setFont("Helvetica-Bold", 12)
    pdf.drawString(40, 126, "Explain how you chose the two points.")
    pdf.setStrokeColor(light)
    pdf.setLineWidth(0.75)
    for y in [650, 92, 60]:
        pdf.line(40, y, 500, y)
    pdf.endForm()
    for n in range(1, pages + 1):
        pdf.doForm("worksheet")
        pdf.setFillColor(jade)
        pdf.setFont("Helvetica-Bold", 11)
        pdf.drawRightString(500, 668, f"PRACTICE     {n:03d} / {pages:03d}")
        pdf.setFont("Helvetica-Bold", 20)
        slope = (n - 1) % 10 - 5
        if slope >= 0:
            slope += 1
        b = (n - 1) // 10 % 10 - 5
        pdf.drawString(40, 532, f"y = {slope}x {'+' if b >= 0 else '-'} {abs(b)}")
        pdf.showPage()
    pdf.save()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--pages", type=int, default=100)
    args = parser.parse_args()
    if args.output.exists() or not 1 <= args.pages <= 2000:
        parser.error("Use a new output path and 1 to 2000 pages.")
    workbook(args.output, args.pages)
    print(f"{args.pages} pages, {args.output.stat().st_size:,} bytes")

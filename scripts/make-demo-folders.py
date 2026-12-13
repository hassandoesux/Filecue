#!/usr/bin/env python3
"""Creates demo folders and a FileCue library for screenshots.

Usage: make-demo-folders.py <demo root>
Writes ~/Library/Application Support/FileCue/library.json pointing at
<demo root>/Work, <demo root>/Personal and <demo root>/Downloads.
"""
import json, math, os, struct, sys, time, uuid, zlib, subprocess

root = os.path.abspath(sys.argv[1])

def png(path, w, h, top, bottom, hill):
    """A small landscape: sky gradient, a sun and a rolling hill."""
    rows = []
    sun = (int(w * 0.72), int(h * 0.3), int(h * 0.09))
    for y in range(h):
        t = y / (h - 1)
        sky = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        row = bytearray(b"\x00")
        horizon = []
        for x in range(w):
            hy = h * 0.62 + h * 0.08 * math.sin(x / w * 5.2)
            if y > hy:
                c = hill
            elif (x - sun[0]) ** 2 + (y - sun[1]) ** 2 < sun[2] ** 2:
                c = (250, 238, 200)
            else:
                c = sky
            row += bytes(c)
        rows.append(bytes(row))
    raw = b"".join(rows)
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw, 6)))
        f.write(chunk(b"IEND", b""))

def text_doc(path, body):
    """A PDF if cupsfilter can make one, else plain text."""
    txt = path.rsplit(".", 1)[0] + ".txt"
    with open(txt, "w") as f:
        f.write(body)
    if path.endswith(".pdf"):
        try:
            with open(path, "wb") as out:
                subprocess.run(["cupsfilter", txt], stdout=out, stderr=subprocess.DEVNULL, check=True, timeout=30)
            os.remove(txt)
            return path
        except Exception:
            if os.path.exists(path):
                os.remove(path)
            return txt
    if path.endswith(".rtf") or path.endswith(".docx"):
        fmt = path.rsplit(".", 1)[1]
        try:
            subprocess.run(["textutil", "-convert", fmt, txt, "-output", path], check=True, timeout=30,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            os.remove(txt)
            return path
        except Exception:
            return txt
    return txt

def age(path, days):
    t = time.time() - days * 86400
    os.utime(path, (t, t))

palettes = [
    ((236, 196, 160), (250, 226, 200), (150, 186, 150)),
    ((70, 80, 140), (150, 150, 200), (40, 50, 90)),
    ((150, 180, 230), (210, 220, 245), (110, 120, 170)),
    ((240, 200, 210), (250, 230, 230), (190, 140, 160)),
    ((180, 215, 190), (225, 240, 228), (90, 140, 110)),
]

plan = {
    "Work/Offsite": [("Lisbon day %d.png" % i, i % 5, i * 0.6) for i in range(1, 9)],
    "Work/Invoices": [("Invoice %d - Northwind.pdf" % n, None, d) for n, d in [(1041, 2), (1040, 5), (1039, 9), (1038, 21), (1037, 40)]],
    "Work/Decks": [("Q4 roadmap.pdf", None, 1.2), ("Brand refresh.pdf", None, 3), ("Hiring plan.docx", None, 12)],
    "Work/Hiring": [("Candidate notes.rtf", None, 15), ("Interview loop.docx", None, 50)],
    "Work": [("Team offsite agenda.docx", None, 0.3), ("Budget 2027.rtf", None, 4)],
    "Personal/Taxes": [("Tax return 2025.pdf", None, 200), ("Receipts.rtf", None, 33)],
    "Personal/Photos": [("Beach %d.png" % i, (i + 2) % 5, 60 + i) for i in range(1, 5)],
    "Personal": [("Résumé.docx", None, 70), ("Car registration.pdf", None, 120)],
    "Personal/Scans": [("Scan 9.pdf", None, 5), ("IMG_3310.png", 1, 4)],
    "Downloads/FAR - Lone Sails": [("FAR Lone Sails Setup.dmg", None, 3), ("Game manual.pdf", None, 3), ("Soundtrack.zip", None, 3)],
    "Downloads": [("Northwind statement.pdf", None, 0.1), ("Wallpaper.png", 2, 6), ("Lease agreement.pdf", None, 25)],
}

TOTALS = {1041: "1,240.00", 1040: "980.00", 1039: "2,115.50", 1038: "640.00", 1037: "1,075.00"}
BODIES = {
    "Invoice %d - Northwind.pdf" % n: (
        "Northwind Traders\nInvoice %d\nBilled to: Hassan Studio\nServices: design work, %s\n"
        "Total due: $%s\nPlease pay within 30 days.\n" % (n, "November 2026" if n == 1041 else "October 2026", t))
    for n, t in TOTALS.items()
}
BODIES.update({
    "Lease agreement.pdf": (
        "Residential Lease Agreement\nLandlord: Northwind Homes\nTenant: Hassan\nMonthly rent: $2,150\n"
        "Term: 12 months from 1 January 2027\nPets: One cat is allowed with a pet deposit of $300.\n"
        "Parking: one space, number 14.\n"),
    "Tax return 2025.pdf": (
        "Form 1040 summary, tax year 2025\nWages: $84,000\n"
        "Estimated tax payments made for 2025: $4,800.00\nRefund: $312\n"),
    "Car registration.pdf": (
        "Vehicle registration certificate\nOwner: Hassan\nVehicle: 2019 Honda Civic, blue\n"
        "VIN: 2HGFC2F59KH512345\nPlate: LEB-4471\nValid until: 30 June 2027\n"),
    "Receipts.rtf": "Receipt\nHearth and Home Furniture\nThree-seat couch, grey\nPaid $899 on 2 November 2026\n",
    "Scan 9.pdf": (
        "Blue Cross Health Insurance\nMember card\nMember: Hassan\nMember ID: XJH4471-02\n"
        "Group: 88120\nPharmacy BIN: 004336\n"),
    "Q4 roadmap.pdf": "Q4 roadmap\nShip FileCue 1.0 in December.\nOffsite in Lisbon to plan 2027.\n",
    "Team offsite agenda.docx": "Lisbon offsite agenda\nDay 1: strategy\nDay 2: workshops\nDay 3: tram 28 and dinner\n",
})

for folder, files in plan.items():
    os.makedirs(os.path.join(root, folder), exist_ok=True)
    for name, pal, days in files:
        path = os.path.join(root, folder, name)
        if name.rsplit(".", 1)[-1] in ("dmg", "zip", "exe", "app"):
            with open(path, "wb") as f:
                f.write(os.urandom(2048))
        elif name.endswith(".png"):
            top, bottom, hill = palettes[pal]
            png(path, 480, 360, top, bottom, hill)
        else:
            path = text_doc(path, BODIES.get(name, "%s\n\nDemo file for FileCue screenshots.\n" % name))
        age(path, days)

# A photo of a card with text on it, for text recognition (needs Pillow).
try:
    from PIL import Image, ImageDraw, ImageFont
    card = Image.new("RGB", (900, 560), (235, 242, 252))
    draw = ImageDraw.Draw(card)
    try:
        big = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 54)
        small = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial.ttf", 40)
    except Exception:
        big = small = ImageFont.load_default()
    draw.rectangle([0, 0, 900, 110], fill=(30, 70, 160))
    draw.text((40, 28), "BLUE CROSS", fill=(255, 255, 255), font=big)
    draw.text((40, 160), "HEALTH INSURANCE CARD", fill=(20, 30, 60), font=big)
    draw.text((40, 260), "Member: HASSAN", fill=(20, 30, 60), font=small)
    draw.text((40, 330), "ID: XJH4471-02", fill=(20, 30, 60), font=small)
    draw.text((40, 400), "Group 88120", fill=(20, 30, 60), font=small)
    out = os.path.join(root, "Personal/Scans/IMG_3310.png")
    card.save(out)
    age(out, 4)
except ImportError:
    pass

# Plain copies for Tidy: an invoice saved twice, and once more in Downloads.
import shutil, glob
invoices = sorted(glob.glob(os.path.join(root, "Work/Invoices/Invoice 1041*")))
if invoices:
    src = invoices[0]
    ext = os.path.splitext(src)[1]
    shutil.copy2(src, os.path.join(root, "Work/Invoices", "Invoice 1041 - Northwind (1)" + ext))
    shutil.copy2(src, os.path.join(root, "Downloads", os.path.basename(src)))

support = os.path.expanduser("~/Library/Application Support/FileCue")
os.makedirs(support, exist_ok=True)
library = {
    "roots": [
        {"id": str(uuid.uuid4()).upper(), "path": os.path.join(root, "Work"), "name": "Work", "color": "mist"},
        {"id": str(uuid.uuid4()).upper(), "path": os.path.join(root, "Personal"), "name": "Personal", "color": "butter"},
        {"id": str(uuid.uuid4()).upper(), "path": os.path.join(root, "Downloads"), "name": "Downloads", "color": "mint"},
    ],
    "saved": [
        {"id": str(uuid.uuid4()).upper(), "path": os.path.join(root, "Work/Invoices"), "name": "Invoices", "color": "mist"},
        {"id": str(uuid.uuid4()).upper(), "path": os.path.join(root, "Work/Offsite"), "name": "Offsite", "color": "butter"},
        {"id": str(uuid.uuid4()).upper(), "path": os.path.join(root, "Personal/Taxes"), "name": "Taxes", "color": "blush"},
    ],
}
with open(os.path.join(support, "library.json"), "w") as f:
    json.dump(library, f, indent=2)
print("demo folders in", root)

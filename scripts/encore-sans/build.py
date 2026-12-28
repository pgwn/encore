"""Builds Encore Sans from Inter (SIL OFL 1.1): static instances, reshaped toward a
cleaner streaming-subtitle look, renamed. Run with the fontTools venv."""
import sys, os
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer
from letters import redraw

SRC = sys.argv[1]   # folder with Inter.ttf, Inter-Italic.ttf
OUT = sys.argv[2]
REGULAR_WGHT, BOLD_WGHT = 640, 860   # a heavy regular, the way streaming captions are set: stems as
                    # thick for their height as Netflix Sans Medium's and Black's
OPSZ = 20           # between Inter's text and display cuts: open, even spacing
TRACK = 0.0         # em added to each side of every glyph
LINE = 1.33         # em: ascent + descent. libass sizes text by this (the Windows
                    # metrics), and Inter's own 1.43 drew it too small

STYLES = [  # file, style name, italic?, weight value, weight class
    ("Inter.ttf", "Regular", False, REGULAR_WGHT, 400),
    ("Inter.ttf", "Bold", False, BOLD_WGHT, 700),
    ("Inter-Italic.ttf", "Italic", True, REGULAR_WGHT, 400),
    ("Inter-Italic.ttf", "Bold Italic", True, BOLD_WGHT, 700),
]

def track(font, amount):
    upm = font["head"].unitsPerEm
    d = round(upm * amount / 2)          # per side
    glyf, hmtx = font["glyf"], font["hmtx"]
    for name in font.getGlyphOrder():
        adv, lsb = hmtx[name]
        if adv == 0: continue            # combining marks stay put
        g = glyf[name]
        if not g.isComposite() and g.numberOfContours > 0:
            g.coordinates.translate((d, 0))
            g.recalcBounds(glyf)
        hmtx[name] = (max(0, adv + 2 * d), (g.xMin if hasattr(g, "xMin") else lsb))
    # composites follow their (moved) components; refresh their bounds
    for name in font.getGlyphOrder():
        g = glyf[name]
        if g.isComposite():
            g.recalcBounds(glyf)
            hmtx[name] = (hmtx[name][0], g.xMin)

def set_line(font, total):
    """One set of vertical metrics (Windows, typo, hhea), scaled from the typo ones."""
    u, os2, hhea = font["head"].unitsPerEm, font["OS/2"], font["hhea"]
    asc, desc = os2.sTypoAscender, -os2.sTypoDescender
    k = total * u / (asc + desc)
    asc, desc = round(asc * k), round(desc * k)
    os2.usWinAscent, os2.usWinDescent = asc, desc
    os2.sTypoAscender, os2.sTypoDescender, os2.sTypoLineGap = asc, -desc, 0
    hhea.ascent, hhea.descent, hhea.lineGap = asc, -desc, 0

def rename(font, style, italic, weight_class):
    family = "Encore Sans"
    full = f"{family} {style}" if style != "Regular" else f"{family} Regular"
    ps = f"EncoreSans-{style.replace(' ', '')}"
    name = font["name"]
    keep_copyright = name.getDebugName(0) or ""
    for rec in list(name.names):
        if rec.nameID in (1, 2, 3, 4, 6, 16, 17, 21, 22, 25) or rec.nameID >= 256:
            name.removeNames(nameID=rec.nameID)
    name.setName(keep_copyright + " Modifications for Encore Sans, 2026.", 0, 3, 1, 0x409)
    name.setName(family, 1, 3, 1, 0x409)
    name.setName(style, 2, 3, 1, 0x409)
    name.setName(f"1.000;ENCR;{ps}", 3, 3, 1, 0x409)
    name.setName(full, 4, 3, 1, 0x409)
    name.setName(ps, 6, 3, 1, 0x409)
    name.setName("This Font Software is licensed under the SIL Open Font License, Version 1.1.", 13, 3, 1, 0x409)
    name.setName("https://openfontlicense.org", 14, 3, 1, 0x409)
    os2 = font["OS/2"]
    os2.usWeightClass = weight_class
    bold = weight_class >= 700
    sel = 0
    if italic: sel |= 1
    if bold: sel |= 1 << 5
    if not italic and not bold: sel |= 1 << 6
    os2.fsSelection = (os2.fsSelection & ~0b1100001) | sel
    font["head"].macStyle = (1 if bold else 0) | (2 if italic else 0)
    for t in ("STAT", "MVAR", "HVAR", "avar", "fvar", "gvar", "cvar"):
        if t in font: del font[t]

for file, style, italic, wght, wclass in STYLES:
    vf = TTFont(os.path.join(SRC, file))
    f = instancer.instantiateVariableFont(vf, {"wght": wght, "opsz": OPSZ}, updateFontNames=False)
    upright = None
    if italic:
        upright = instancer.instantiateVariableFont(TTFont(os.path.join(SRC, "Inter.ttf")),
                                                    {"wght": wght, "opsz": OPSZ}, updateFontNames=False)
    redraw(f, upright)
    if TRACK: track(f, TRACK)
    set_line(f, LINE)
    rename(f, style, italic, wclass)
    out = os.path.join(OUT, f"EncoreSans-{style.replace(' ', '')}.ttf")
    f.save(out)
    print("built", out, os.path.getsize(out), "bytes")

"""Encore Sans's own t, f, y and g, drawn from each weight's stem and crossbar so they sit
with Inter's other letters. The curved strokes of t, f and g end in upright cuts."""
import math
from array import array
from fontTools.cu2qu import curve_to_quadratic
from fontTools.ttLib.tables._g_l_y_f import Glyph, GlyphCoordinates
from fontTools.ttLib.tables.ttProgram import Program

X = 1097      # x-height
K = 0.56      # how far a curve's handles reach toward the corner (a circle's is 0.55)


class Path:
    """A closed outline as TrueType points: (x, y, on the curve?)."""
    def __init__(self): self.points = []

    def to(self, x, y):
        self.points.append((x, y, 1))
        return self

    def curve(self, a, b, end):
        quads = curve_to_quadratic([self.points[-1][:2], a, b, end], 1.0)
        self.points += [(x, y, 0) for x, y in quads[1:-1]] + [(*end, 1)]
        return self


def make_glyph(contours, slant=0.0, dx=0.0):
    points = [p for c in contours for p in c]
    g = Glyph()
    g.numberOfContours = len(contours)
    g.coordinates = GlyphCoordinates([(round(x + y * slant + dx), round(y)) for x, y, _ in points])
    g.flags = array("B", [on for _, _, on in points])
    g.endPtsOfContours = [sum(map(len, contours[:i + 1])) - 1 for i in range(len(contours))]
    g.program = Program()
    g.program.fromBytecode(b"")
    return g


def draw_t(stem, bar):
    """Flat top, foot along the baseline."""
    left, right = 196, 196 + stem
    end, curve = right + 232, bar + 4
    r = 118                      # inside corner
    o = r + stem * 0.8 + 40      # outside corner
    h = o * (1 - K) * 0.9
    return (Path().to(left, 1392).to(right, 1392).to(right, X).to(end, X).to(end, X - bar)
            .to(right, X - bar).to(right, curve + r)
            .curve((right, curve + r * (1 - K)), (right + r * (1 - K), curve), (right + r, curve))
            .to(end, curve).to(end, 0).to(left + o, 0)
            .curve((left + h, 0), (left, h), (left, o))
            .to(left, X - bar).to(24, X - bar).to(24, X).to(left, X).points), end + 44


def draw_f(stem, bar):
    """The t's foot turned over for the hook, and a crossbar on both sides."""
    left, right, top = 196, 196 + stem, 1512
    end, curve = right + 262, bar + 4
    r = 118
    o = r + stem * 0.8 + 40
    h = o * (1 - K) * 0.9
    under = top - curve
    return (Path().to(left, 0).to(left, X - bar).to(24, X - bar).to(24, X).to(left, X).to(left, top - o)
            .curve((left, top - h), (left + h, top), (left + o, top))
            .to(end, top).to(end, under).to(right + r, under)
            .curve((right + r * (1 - K), under), (right, under - r * (1 - K)), (right, under - r))
            .to(right, X).to(right + 232, X).to(right + 232, X - bar).to(right, X - bar)
            .to(right, 0).points), end + 22


def draw_y(old):
    """Two straight strokes; the right one runs on to a level cut below the baseline."""
    a, b, c, d = sorted(x for x, y in old.coordinates if y == X)
    slope, foot, width = 0.383, -404, d - c
    crotch = X - ((a + d) / 2 - b) / slope * 1.14
    join = (a + d - width) / 2                    # where the left stroke meets the tail
    end = d - (X - foot) * slope
    return (Path().to(a, X).to(b, X).to((a + d) / 2 - 4, crotch).to(c, X).to(d, X)
            .to(end, foot).to(end - width, foot).to(join, X - (join - a) / slope).points)


def draw_g(old, bar, slant):
    """Inter's bowl and stem with a rounder tail. Drawn upright; the slant goes back on after."""
    points = [(x - y * slant, y, flag & 1) for (x, y), flag in zip(old.coordinates, old.flags)]
    outer, counter = points[:old.endPtsOfContours[0] + 1], points[old.endPtsOfContours[0] + 1:]
    first = next(i for i, (_, y, on) in enumerate(outer) if on and 150 < y < 260)   # stem, under the bowl
    last = max(i for i, (_, y, _) in enumerate(outer) if y == X)                    # stem, top right
    body = outer[first:last + 1]
    right, left = body[-1][0], body[-2][0]
    curve, bottom = bar + 4, -436
    end = 150 + (right - 1146) * 0.5              # the tail's tip
    low = (end + right) / 2 - 10                  # its lowest point
    inside = bottom + curve
    tail = (Path().to(right, 0)
            .curve((right, -270), (right - (right - low) * 0.42, bottom), (low, bottom))
            .curve((low - 200, bottom), (end + 130, bottom + 45), (end, bottom + 128))
            .to(end, inside + 158)
            .curve((end + 120, inside + 60), (low - 150, inside), (low, inside))
            .curve((low + (left - low) * 0.6, inside), (left, inside + 75), (left, inside + 215)).points)
    return [body + tail, counter]


def redraw(font, upright=None):
    """Replaces t, f, y and g. Italics take the upright ones slanted, but keep their own g bowl."""
    glyf, hmtx, source = font["glyf"], font["hmtx"], (upright or font)["glyf"]
    for g in (source["l"], source["t"], source["y"], glyf["g"]):
        g.coordinates.toInt()                      # a fresh instance has fractions
    slant = math.tan(math.radians(-font["post"].italicAngle)) if upright else 0.0
    lean = -X / 2 * slant                          # slants about the middle of the x-height
    xs = [x for x, _ in source["l"].coordinates]
    stem = max(xs) - min(xs)
    bar = source["t"].coordinates[0][1] - source["t"].coordinates[1][1]

    def put(name, contours, advance=None, dx=lean):
        g = make_glyph(contours, slant, dx)
        g.recalcBounds(glyf)
        glyf[name] = g
        hmtx[name] = (round(advance or hmtx[name][0]), g.xMin)

    y, g = draw_y(source["y"]), draw_g(glyf["g"], bar, slant)
    put("t", *_one(draw_t(stem, bar)))
    for name in ("f", "f.i"):                      # f.i: the form used before i
        put(name, *_one(draw_f(stem, bar)))
    put("y", [y])
    put("g", g, dx=0)
    for name in font.getGlyphOrder():              # accented forms follow their letter
        if glyf[name].isComposite():
            glyf[name].recalcBounds(glyf)
            hmtx[name] = (hmtx[name][0], glyf[name].xMin)


def _one(drawn): return [drawn[0]], drawn[1]

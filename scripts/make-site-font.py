"""Makes the web page's typeface: EB Garamond, narrowed. Needs fonttools and brotli.

    python3 scripts/make-site-font.py EBGaramond[wght].ttf EBGaramond-Italic[wght].ttf site/fonts

EB Garamond is under the SIL Open Font License, and so is the result (site/fonts/OFL.txt).
"""
import sys
from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont
from fontTools.ttLib.tables.otTables import ValueRecord
from fontTools.varLib.instancer import instantiateVariableFont

NARROW = 0.82


def values(node, seen):
    """Every kerning value under a table, once."""
    if id(node) in seen:
        return
    seen.add(id(node))
    if isinstance(node, ValueRecord) or type(node).__name__ == "ValueRecord":
        yield node
    elif isinstance(node, (list, tuple)):
        for item in node:
            yield from values(item, seen)
    elif hasattr(node, "__dict__"):
        for item in list(vars(node).values()):
            yield from values(item, seen)


def make(source, target, style, weight):
    font = instantiateVariableFont(TTFont(source), {"wght": weight})
    options = Options()
    options.layout_features = ["kern", "liga"]
    subsetter = Subsetter(options)
    subsetter.populate(unicodes=[*range(0x20, 0x7F), *range(0xA0, 0x100), 0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2026, 0x2318])
    subsetter.subset(font)
    glyphs = font["glyf"]
    for name in glyphs.keys():
        glyph = glyphs[name]
        if glyph.isComposite():
            for part in glyph.components:
                part.x = round(part.x * NARROW)
        elif glyph.numberOfContours > 0:
            glyph.coordinates.scale((NARROW, 1))
            glyph.coordinates.toInt()
        # Instructions were written for the wider shapes.
        glyph.removeHinting()
    for name in glyphs.keys():
        glyphs[name].recalcBounds(glyphs)
        width, _ = font["hmtx"][name]
        font["hmtx"][name] = (round(width * NARROW), getattr(glyphs[name], "xMin", 0))
    for value in values(font["GPOS"].table, set()) if "GPOS" in font else []:
        for key in ("XAdvance", "XPlacement"):
            if getattr(value, key, 0):
                setattr(value, key, round(getattr(value, key) * NARROW))
    for tag in ("fpgm", "prep", "cvt ", "gasp"):
        if tag in font:
            del font[tag]
    for record in font["name"].names:
        if record.nameID in (1, 4, 16):
            record.string = "Finderp Garamond"
        elif record.nameID == 6:
            record.string = "FinderpGaramond-" + style
    font.flavor = "woff2"
    font.save(target)


regular, italic, out = sys.argv[1:]
make(regular, f"{out}/garamond.woff2", "Regular", 450)
make(italic, f"{out}/garamond-italic.woff2", "Italic", 450)

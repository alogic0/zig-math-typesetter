#!/usr/bin/env python3
"""Create the packaged WOFF2 with a deterministic glyph-id PUA cmap."""

import hashlib
import pathlib
import sys

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.ttLib.tables._c_m_a_p import CmapSubtable

EXPECTED_SHA256 = "2e0331951fd61efb60e4247db7e1b6b7f516f224987d6290c1d45437809a0977"
PUA_BASE = 0xF0000


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: generate_browser_font.py INPUT.ttf OUTPUT.woff2", file=sys.stderr)
        return 2
    source = pathlib.Path(sys.argv[1])
    output = pathlib.Path(sys.argv[2])
    source_bytes = source.read_bytes()
    if hashlib.sha256(source_bytes).hexdigest() != EXPECTED_SHA256:
        raise ValueError("input is not the pinned STIX Two Math 2.13 font")

    font = TTFont(source, recalcBBoxes=False, recalcTimestamp=False)
    glyph_order = font.getGlyphOrder()
    pua_mappings = {PUA_BASE + glyph_id: name for glyph_id, name in enumerate(glyph_order)}
    unicode_full = [table for table in font["cmap"].tables if table.format == 12]
    if unicode_full:
        for table in unicode_full:
            table.cmap.update(pua_mappings)
    else:
        pua = CmapSubtable.newSubtable(12)
        pua.platformID = 3
        pua.platEncID = 10
        pua.language = 0
        pua.cmap = pua_mappings
        font["cmap"].tables.append(pua)

    # Retain every glyph: layout metrics address variants and assembly parts by
    # glyph ID, including glyphs that have no upstream Unicode mapping.
    options = subset.Options()
    options.recalc_timestamp = False
    options.canonical_order = True
    options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14]
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(glyphs=glyph_order)
    subsetter.subset(font)

    for record in font["name"].names:
        if record.nameID in (1, 4, 6):
            replacement = "ZigMathSTIX" if record.nameID != 4 else "Zig Math STIX Two"
            record.string = replacement.encode(record.getEncoding(), errors="replace")

    font.flavor = "woff2"
    output.parent.mkdir(parents=True, exist_ok=True)
    font.save(output, reorderTables=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

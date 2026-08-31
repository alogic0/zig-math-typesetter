# Font metric assets

The first compiled metric set is generated from **STIX Two Math 2.13**, released
under the SIL Open Font License 1.1.

- Upstream: `stipub/stixfonts`
- Tag: `v2.13`
- Commit: `37308d44583ef882dc8b544aaa2e80ac8c406ebf`
- Source: `fonts/static_ttf/STIXTwoMath-Regular.ttf`
- SHA-256: `2e0331951fd61efb60e4247db7e1b6b7f516f224987d6290c1d45437809a0977`
- License: `OFL-1.1`
- Generated table SHA-256: `b28b19d01e01ab2609b7fc6302e659643c7b82851827e466efe7fd1b4393c355`

The font binary is not part of the Zig package. Download that exact source file,
verify its hash, then regenerate the checked-in table with:

```sh
./build.sh generate-font-metrics \
  -Dfont-file=/path/to/STIXTwoMath-Regular.ttf
./build.sh test
```

The generator independently checks the pinned SHA-256 before parsing. It reads
the TrueType `cmap`, `head`, `hhea`, `hmtx`, `maxp`, `loca`, and `glyf` tables,
plus the OpenType `MATH` constants, italic corrections, top-accent attachment
points, delimiter and accent variants, glyph assemblies, and minimum connector
overlap. Device-table corrections are deliberately ignored so output remains
independent of display resolution.

Generation fails on a malformed or unsupported table, arithmetic overflow, or
missing ASCII/registered-command/accent coverage. Generated glyph records are
ordered by Unicode scalar and contain only reviewed math-oriented ranges rather
than the font outlines.

## Packaged browser font

The optional HTML backend packages a modified WOFF2 derivative at
`src/assets/fonts/ZigMathSTIX.woff2`. It retains every upstream glyph and adds
a deterministic Plane 15 private-use cmap entry `U+F0000 + glyph_id` for each
glyph. The visual serializer emits ordinary glyphs through their original
Unicode mappings. It uses the private entries only for OpenType MATH variants
and assembly parts that have no distinct Unicode mappings, keeping ordinary
HTML text readable without losing exact stretched glyph selection.
The adjacent `OFL.txt` contains the required font license and notices; the
derivative uses a new primary font name rather than the reserved upstream name.

- Asset ID: `stix-two-math-2.13-html-v5`
- WOFF2 size: 539,912 bytes
- WOFF2 SHA-256: `a126ea63cf5e9772223bc1275f53bce9333aa75f26d53bd2283a836c47a24760`
- CSS SHA-256: `03dffa2950c2e42c5c972ee83234664ccd56e28efca60a8321430a02e357ae35`
- Generator: `tools/generate_browser_font.py`
- Generator dependencies: Python 3, fontTools 4.59.1, Brotli 1.1.0

Rebuild and verify the derivative from the same pinned TTF with:

```sh
python3 tools/generate_browser_font.py \
  /path/to/STIXTwoMath-Regular.ttf \
  src/assets/fonts/ZigMathSTIX.woff2
sha256sum src/assets/fonts/ZigMathSTIX.woff2
```

The font is a separately served browser asset; it is not embedded in the core
or Wasm module. `math.html.asset_id`, `font_asset_path`,
`font_asset_sha256`, and `stylesheet_sha256` let hosts verify that the metrics,
serializer, CSS, and font belong to the same compatibility set.

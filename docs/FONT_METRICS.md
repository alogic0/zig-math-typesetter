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

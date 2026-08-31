# HTML/CSS Layout Backend Design

## Status

This document defines the implemented contract for a staged KaTeX-style visual
HTML/CSS backend. All eight planned slices are complete, including the pinned
metrics and browser font, fixed-point layout algorithms, safe composite HTML
serialization, browser regression fixture, Wasm size baseline, and downstream
viewer integration behind an explicit document-local choice. This is not a
compatibility claim or a commitment to reproduce KaTeX markup. Presentation
MathML remains the viewer's production default.

Implemented groundwork includes the pinned STIX Two Math 2.13 generator and
compiled metric set, checked fixed-point `MathUnit`, immutable metric lookup,
bounded owned box trees, metric-backed leaf runs, automatic and explicit
spacing, row aggregation, metric-driven script and limit placement,
metric-driven fractions and roots, deterministic box debugging, native tests,
and a freestanding-Wasm compile probe.

With the package's pinned Zig compiler, the reviewed `ReleaseSmall`
freestanding layout and HTML probe is 168,521 bytes. The separately served
WOFF2 asset is 539,912 bytes and is intentionally not embedded in Wasm. Both
values have checked-in baselines or integrity tests.

The backend must consume the existing normalized semantic tree. Parser and
normalization nodes must not gain HTML tags, CSS classes, font names, or pixel
measurements.

## Goals

- Produce deterministic browser layout when native MathML quality is
  insufficient or inconsistent.
- Reuse the exact parser, profiles, macros, diagnostics, limits, and normalized
  semantics used by the MathML backend.
- Compile for native and `wasm32-freestanding` targets without browser, DOM,
  filesystem, network, or global mutable state dependencies.
- Keep layout, serialization, CSS, and font assets independently testable and
  removable from MathML-only builds.
- Emit only compiled HTML elements, classes, attributes, and numeric layout
  properties.
- Pair visual HTML with the existing MathML output for accessibility.

## Non-goals

- TeX, LaTeX, AMS, or KaTeX markup compatibility beyond the documented command
  profile.
- Reusing KaTeX JavaScript, DOM code, CSS class names, or generated markup.
- Runtime font discovery, downloading, parsing, or platform-dependent metric
  selection.
- Arbitrary source-controlled HTML, CSS, classes, IDs, URLs, fonts, colors, or
  dimensions.
- Complex-script text shaping, equation numbering, cross-references, line
  breaking across an expression, or editor hit-testing in the first phase.

## Pipeline

```text
source
  -> lexer and bounded macro expansion
  -> semantic parser
  -> backend-neutral normalization
  -> deterministic layout tree
  -> safe HTML serializer
  -> visual HTML + versioned CSS + accessible MathML
```

Layout is a separate allocating stage. A parsed and normalized document remains
immutable and may be rendered by MathML, debug-tree, or HTML/CSS backends
without reparsing.

## Proposed module layout

```text
src/
├── layout/
│   ├── box.zig          # owned box tree and fixed-point dimensions
│   ├── metrics.zig      # metric-provider contract and compiled tables
│   ├── spacing.zig      # atom classes and inter-atom spacing
│   ├── delimiter.zig    # fixed and assembled delimiter selection
│   └── layout.zig       # normalized tree to box tree
├── render/
│   ├── html.zig         # box tree to fixed HTML vocabulary
│   └── mathml.zig
└── assets/
    ├── math.css         # versioned static stylesheet
    └── metrics/         # generated, reviewed metric tables

tools/
└── generate_font_metrics.zig

tests/
├── layout.zig
├── html_conformance.zig
└── visual/
    ├── fixtures/
    └── baselines/
```

Font binaries are packaged as downstream assets rather than imported by the
core Zig module. Their licenses, versions, hashes, and generation commands must
be recorded beside the assets.

## Deterministic units

All layout arithmetic uses signed fixed-point math units rather than runtime
floating-point measurements. One em is `65,536` math units. Checked conversion
and arithmetic must report a typed limit failure instead of overflowing.

Every box records:

- advance width;
- height above the baseline;
- depth below the baseline; and
- optional italic correction and skew where the primitive requires them.

The HTML serializer converts final units to a canonical decimal `em` spelling.
It removes trailing zeroes, never emits exponent notation, and clamps the
number of fractional digits. The same input, metrics, options, and Zig version
must produce byte-identical output.

## Font metric contract

The runtime backend receives an immutable metric provider. It does not inspect
installed fonts.

Conceptually, the provider supplies:

```zig
pub const GlyphMetrics = struct {
    advance: MathUnit,
    height: MathUnit,
    depth: MathUnit,
    italic_correction: MathUnit,
    skew: MathUnit,
};

pub const MetricSet = struct {
    id: MetricSetId,
    glyphs: []const GlyphMetrics,
    constants: MathConstants,
};
```

`MathConstants` contains the reviewed OpenType MATH values needed for script
shifts, fraction rules and gaps, radical placement, accent attachment,
operator limits, delimiter sizing, axis height, and minimum connector overlap.

Metric tables are generated at build or release time from pinned OpenType font
files. Generation validates scalar coverage, table bounds, monotonic delimiter
variants, connector overlap, and integer conversion. Generated tables contain
no parser or filesystem logic and are safe to compile for freestanding Wasm.

The first metric set must select one redistributable math family with suitable
Latin, Greek, operator, delimiter, and mathematical-alphanumeric coverage.
Missing required glyphs fail asset generation. Runtime missing optional glyphs
produce a typed `missing_glyph` diagnostic; browser fallback metrics are never
guessed.

## Box model

The owned layout tree uses a small tagged union of backend-neutral visual
primitives:

- glyph run;
- horizontal list;
- vertical list;
- kern;
- rule;
- overlap;
- shifted box;
- sized or assembled delimiter; and
- accessibility boundary.

Boxes refer to checked child ranges in one owned array, following the current
AST and normalized-tree ownership model. Source spans remain available for
diagnostics, but source text is not used as markup or a CSS value.

The layout limits extend the existing resource contract:

- layout boxes are bounded by a checked multiple of normalized nodes;
- delimiter assembly parts are bounded per delimiter;
- glyphs emitted from text are bounded by source and token limits;
- output bytes have an independent limit; and
- layout recursion cannot exceed the parser nesting limit.

Allocation failure and every limit failure deinitialize partial box storage and
produce no partial HTML.

## Layout algorithms

Implementation proceeds from leaves to structures:

1. Map semantic identifiers, numbers, operators, punctuation, text, and fixed
   spacing to metric-backed glyph or kern boxes. **Implemented.**
2. Classify adjacent atoms and insert compiled TeX-like inter-atom spacing.
   **Implemented.**
3. Lay out scripts and operator limits with metric constants, italic
   correction, and collision clearance. **Implemented.**
4. Lay out fractions, binomials, roots, over/under annotations, and rules.
   **Implemented.**
5. Select fixed or assembled delimiters and stretchable accents.
   **Implemented.**
6. Lay out matrices, arrays, cases, aligned and split forms, gathered rows,
   multline rows, and column separators. **Implemented.**
7. Apply scoped style, size, alphabet, and named-color semantics.
   **Implemented.**

Each algorithm receives normalized semantics plus immutable metrics and returns
boxes. It does not emit HTML and cannot query browser measurements.

`\text` remains a flat subset initially. Its first HTML implementation handles
the documented Unicode scalar sequence without shaping or bidirectional
reordering; unsupported shaping requirements must return a diagnostic rather
than silently using incorrect metrics.

## HTML output contract

The visual serializer emits a fixed HTML vocabulary such as:

```text
span
```

and compiled class names under one prefix:

```text
zig-math-html zig-math-list zig-math-glyph zig-math-rule
zig-math-shift zig-math-overlap zig-math-vlist
```

The exact list must be frozen in `html.zig` and mirrored by generated sanitizer
guidance. Source cannot select a tag or class.

Layout requires per-box numeric values. Inline style is therefore limited to a
small parser-independent property set:

```text
font-size height left margin-left margin-right top vertical-align width
```

Values are serializer-generated canonical signed `em` dimensions, `0`, or
compiled named colors. No URL, function, custom property, font name, keyword
outside the exact allowlist, or source byte may enter a style value. A host
sanitizer must parse the property/value grammar rather than merely check a
prefix or regular-expression fragment.

The static stylesheet owns positioning modes, display roles, font-family
selection, rule rendering, overflow behavior, and visually hidden accessible
content. The renderer never embeds stylesheet text in each expression.
Glyph font sizes and box positions are fixed-point output derived from the
normalized style and recorded box baselines. They cannot contain source text
or browser-measured values.

## Accessibility output

The default HTML result is composite:

```html
<span class="zig-math-composite">
  <span class="zig-math-html" aria-hidden="true">...</span>
  <math class="zig-math" display="inline">...</math>
</span>
```

The visual subtree is hidden from assistive technology. The existing safe
MathML backend remains the semantic representation and must be generated from
the same normalized document. Hosts may visually hide the MathML subtree only
with the supplied compiled CSS; they must not remove it.

An explicit low-level visual-only API may exist for controlled embedding, but
it must not be the convenience API or downstream viewer default.

## Public API and ownership

The staged API should parallel MathML ownership:

```zig
var layout = try math.html.layoutAlloc(allocator, &parsed, &normalized, metrics, options);
defer layout.deinit();

try math.html.render(&parsed, &normalized, &layout, options, writer);
```

An allocating convenience API returns caller-owned HTML and reports source
diagnostics separately from allocator, metric, layout-limit, and writer errors.
CSS and font asset bytes are not returned per expression. The package exposes
stable asset IDs and versions so a host can verify that HTML, metrics, CSS, and
fonts match.

## Security boundary

The threat model includes hostile expressions, hostile caller macros, forged
metric inputs, integer overflow, excessive box growth, CSS injection, markup
injection, and asset-version mismatch.

Required protections:

- compile-time tag, class, property, and keyword tables;
- XML/HTML escaping for all visible source text;
- checked fixed-point arithmetic;
- immutable validated metric tables;
- explicit layout and output limits;
- no URLs, event attributes, IDs, data attributes, embedded SVG, or HTML
  annotations;
- no runtime font, DOM, filesystem, or network access; and
- host sanitizer fixtures generated from the exact output contract.

Successful serialization occurs only after complete layout. Invalid input,
missing required metrics, allocation failure, or limit exhaustion cannot return
partial markup.

## CSS and font assets

Assets are versioned independently from expression output but share one
compatibility identifier. A release records:

- upstream font name and version;
- license and redistribution terms;
- original file hash;
- metric-generator revision and command;
- generated metric-table hash;
- WOFF2 asset hashes; and
- CSS asset hash.

The stylesheet may reference only packaged relative font assets selected by the
host. The core library emits no URL. Browser integrations bundle those assets;
native HTML exporters embed or copy them only through an explicit host policy.

## Size and performance targets

- A MathML-only build has no linked HTML layout code, metric tables, CSS, or
  fonts; downstream size checks must demonstrate zero retained bytes from the
  optional backend.
- Initial ReleaseSmall layout code plus one compressed metric table should add
  no more than 200 KiB to Wasm before font files.
- The initial WOFF2 font asset set should remain below 1.5 MiB.
- Layout remains linear in normalized nodes plus emitted glyph and delimiter
  parts, except for bounded table dimension passes.
- A representative conformance batch must not allocate more than four layout
  boxes per normalized node on average; documented exceptional structures keep
  explicit local bounds.

Size targets are release gates, not reasons to remove correctness or security
checks. A justified change updates the measured baseline and changelog.

## Testing strategy

### Structural tests

- Exact layout-tree fixtures for every semantic node kind.
- Exact HTML and canonical dimension output.
- Output-vocabulary and style-grammar conformance.
- Writer failure, allocation failure, missing glyph, arithmetic boundary, and
  every layout-limit path.
- Native and freestanding-Wasm compilation.
- Proof that MathML-only builds do not retain the optional backend.

### Metric tests

- Reproducible generation from pinned fonts.
- Expected OpenType MATH constants and representative glyph metrics.
- Delimiter variant and assembly coverage.
- Required Unicode and mathematical-alphanumeric coverage.
- Rejection of truncated, inconsistent, or overflowing font data.

### Visual tests

A browser harness outside the core package renders a licensed fixture corpus at
multiple font sizes, zoom levels, inline baselines, display widths, and light,
dark, high-contrast, and print modes. Chromium screenshots and geometry are the
current required baseline, and changes require human review. Firefox coverage
is explicitly deferred and is not a gate for ongoing development.

Fixtures cover scripts, nested fractions, roots, large-operator limits,
stretchable accents and delimiters, every table form, array separators, scoped
styles and sizes, named colors, text, malformed fallback, and accessible MathML
presence. Visual tests supplement rather than replace exact structural tests.

## Implementation slices

Each slice is committed independently and leaves all earlier gates passing:

1. Add fixed-point units, metric contracts, box ownership, debug rendering, and
   exhaustive allocation-failure tests.
2. Generate and validate one pinned metric set; add leaf, row, atom-spacing,
   and explicit-spacing layout.
3. Add scripts, limits, fractions, binomials, and roots. **Implemented.**
4. Add accents, annotations, fences, and delimiter assembly. **Implemented.**
5. Add tables, arrays, alignment and split forms, multline, and column
   separators. **Implemented.**
6. Add scoped alphabets, styles, sizes, colors, and flat text. **Implemented.**
7. Add the fixed HTML serializer, static CSS, composite MathML accessibility,
   sanitizer guidance, and native/Wasm conformance. **Implemented.**
8. Add packaged WOFF2 assets, browser visual regression, size baselines, and
   downstream viewer integration behind an explicit backend choice.
   **Implemented.**

Ongoing downstream work uses the viewer's `./build.sh math-dev <step>` sibling
override. The exact GitHub dependency is refreshed with `./build.sh pin-math`
only before pushing a viewer change that depends on a new typesetter revision.

## Entry criteria for implementation

Implementation begins only after:

- one font family and its redistribution terms are selected;
- metric generation can run reproducibly in the repository toolchain;
- the HTML style grammar and host sanitizer parser are reviewed together;
- fixture licensing and browser baseline storage are decided; and
- downstream Wasm and font-asset budgets are accepted.

Until then, `src/render/html.zig` remains reserved and the MathML backend stays
the production path.

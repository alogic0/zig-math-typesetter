# Changelog

All notable changes to Zig Math Typesetter are documented here. Releases use
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed

- The visual HTML backend now paints implicit script styles and explicit math
  sizes at their metric scale and positions child boxes from recorded
  baselines, preventing collapsed fractions, roots, limits, and table rows.

### Added

- OpenType MATH-driven visual layout for ruled display and text fractions,
  zero-rule binomial stacks, square roots, and positioned scriptscript root
  indices.
- Metric-driven side-script and under/over operator-limit layout with style
  scaling, italic correction, collision clearance, and deterministic vertical
  positioning.
- TeX-like visual atom classification, context-sensitive binary-operator
  demotion, and style-aware thin, medium, and thick inter-atom spacing.
- Metric-backed visual layout for normalized leaf rows, including identifiers,
  numbers, operators, punctuation, symbols, named operators, flat text, and
  explicit spacing, with exact missing-glyph spans and deterministic box tests.
- A checked fixed-point math unit, immutable STIX metric provider, bounded
  owned layout-box tree, deterministic layout debugger, and freestanding-Wasm
  compile probe for the optional visual backend.
- A reproducible, bounds-checked OpenType generator and pinned STIX Two Math
  2.13 metric table with recorded source and generated hashes.
- A bounded AMS `split` environment with exactly one fixed right/left alignment
  pair per row.
- A concrete HTML/CSS backend design covering fixed-point layout, font metrics,
  safe markup, accessibility, assets, size targets, and visual regression.
- Bounded interior `|` separators in `array` column specifications with
  compiled MathML column-line tokens.
- Triple- and quadruple-dot accents plus stretchable left and right harpoon
  accents.
- A bounded one-column `multline` environment with fixed first-, middle-, and
  last-row alignment.
- Scoped `\textcolor` and `\color` with twelve compiled named colors.
- Ten scoped size switches from `\tiny` through `\Huge` with fixed compiled
  MathML values.
- Five narrow diacritic accents and three stretchable over-arrow accents.
- Generic bounded `array` rows with validated `l`, `c`, and `r` column
  specifications.
- Bounded `alignedat` rows with a required positive alignment-pair count.
- A bounded one-column `gathered` environment for centered display rows.
- Scoped semantic support for `\mathrm`, `\mathbf`, `\mathit`, `\mathsf`,
  `\mathtt`, `\mathbb`, and `\mathcal`.
- MathML Core-safe Unicode mathematical alphabet rendering with a fixed
  `mathvariant="normal"` exception for roman identifiers.
- Bold and italic mathematical Greek mapping for ordinary letters, variants,
  nabla, and partial differential.
- `\dfrac`, `\tfrac`, and `\binom` with fixed MathML Core fraction attributes.
- Angle-bracket, floor, ceiling, and double-vertical delimiter commands for
  standalone symbols and `\left`/`\right` fences.
- Safe flat `\operatorname{name}` support for custom upright side-script
  operators.
- Semantic `\widehat` and `\widetilde` accents with fixed MathML stretching
  hints.
- Scoped `\displaystyle`, `\textstyle`, `\scriptstyle`, and
  `\scriptscriptstyle` commands with fixed MathML Core style pairs.
- Logic and quantifier symbols, including `\forall`, `\exists`, `\nexists`,
  proof relations, and implication aliases.
- Twelve ordering, congruence, divisibility, parallel, and perpendicular
  relation commands.
- Multiple and contour integrals plus six display-limit big operators.
- Vertical, diagonal, and hooked arrow commands.
- Ten additional binary operators covering composition, multiset and square
  operations, and triangle operators.
- Five mathematical constants and four horizontal, vertical, and diagonal dot
  commands.
- Semantic `\pmod{modulus}` with compiled parentheses, upright text, and fixed
  spacing.
- Stretchable semantic `\overbrace` and `\underbrace` structures.
- Bounded one-column `\substack` rows for multi-line scripts and limits.
- A compact, undecorated `smallmatrix` environment in the optional AMS profile.
- Scoped `\mathfrak` Latin letters through MathML Core-safe Unicode mapping.
- Explicit `\limits` and `\nolimits` overrides for large and named operators.
- Display-limit custom operators through `\operatorname*{name}` and grouped
  expression promotion through `\mathop{body}`.

### Fixed

- `aligned`, `alignedat`, and `split` tables whose rows all begin with `&` no
  longer render a wholly empty leading column or its visual padding.

## [0.4.0] - 2026-08-30

### Added

- Allocator-owned parsing for separate restricted
  `\newcommand{\name}[N]{replacement}` declaration buffers.
- Eight stable declaration diagnostic codes with byte spans for malformed
  syntax, UTF-8, source limits, and definition-count limits.
- Native conformance, allocation-failure, ownership, and freestanding-Wasm
  coverage for declaration parsing and session creation.

## [0.3.0] - 2026-08-30

### Added

- An opt-in cumulative `ams` profile with bounded `matrix`, `pmatrix`,
  `bmatrix`, `Bmatrix`, `vmatrix`, `Vmatrix`, `cases`, and `aligned`
  environments.
- Backend-neutral table and cell semantics with independent row and column
  limits and stable environment diagnostics.
- Safe `mtable`, `mtr`, and `mtd` output plus fixed right/left alignment values
  for aligned cells.

## [0.2.0] - 2026-08-30

### Added

- Fifteen Greek-letter commands, including `\xi`, `\varkappa`, `\varpi`, and
  the remaining reviewed uppercase variants.
- Six semantic accent commands: `\hat`, `\vec`, `\bar`, `\tilde`, `\dot`, and
  `\ddot`.
- Twenty-nine upright named operators with display-limit behavior for `\lim`,
  `\limsup`, `\liminf`, `\min`, `\max`, `\sup`, and `\inf`.
- Generic caller-provided token macros with up to nine positional arguments,
  reusable owned sessions, isolated one-shot APIs, original-source diagnostics,
  and independent expansion, recursion, token, and byte limits.
- `\relax` as a semantic no-op, single-token accent arguments, and ordinary
  literal parentheses needed by macro-generated function notation.

## [0.1.0] - 2026-08-30

### Added

- Bounded UTF-8 lexing and semantic parsing with allocator-owned documents and
  byte-spanned diagnostics.
- An exact 89-entry core command registry covering symbols, large operators,
  fractions, roots, flat text, over/under structures, paired fences, and
  explicit spacing.
- Backend-neutral normalization for styles, scripts, and large-operator limits.
- Safe Presentation MathML output through staged writer, staged allocating, and
  one-shot public APIs.
- Native and freestanding-Wasm build checks plus allocation and writer failure
  coverage.
- Registry-derived conformance, documentation, output-contract, resource-limit,
  hostile-input, and deterministic arbitrary-input tests.

### Fixed

- A trailing lone backslash now returns `unknown_command` instead of reaching a
  debug assertion.

[Unreleased]: https://github.com/alogic0/zig-math-typesetter/compare/v0.4.0...HEAD
[0.4.0]: https://github.com/alogic0/zig-math-typesetter/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/alogic0/zig-math-typesetter/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/alogic0/zig-math-typesetter/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/alogic0/zig-math-typesetter/releases/tag/v0.1.0

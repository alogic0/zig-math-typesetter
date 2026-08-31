# Zig Math Typesetter

A pure-Zig TeX-like math parser and typesetter for native and
`wasm32-freestanding` targets.

The primary output backend generates a safe Presentation MathML subset. The
package is intended to be reusable by projects such as Zig Markdown Viewer
without depending on Markdown syntax, JavaScript, browser DOM APIs, fonts, or
runtime network access.

The current package contains bounded lexical, macro-expansion, parsing,
normalization, and rendering stages with allocator-owned documents. Its exact
263-entry registry covers rows, groups, scripts, Greek, relations, arrows, set
notation, binary operators, structured commands, scoped presentation, and the
optional AMS table profile. The registry distinguishes display-limit operators
such as `\sum` from side-script operators such as `\int`, and includes upright
named operators such as `\sin`, `\log`, and `\lim`. `\frac` supports nested and
scripted fractions with two required brace-group arguments.
Square and indexed roots are available through `\sqrt`. A deterministic
debug-tree backend is available for parser review. Narrow diacritic and wide
arrow accents complement the hat, tilde, bar, dot, and vector set. `\text`
supports a deliberately flat, verbatim plain-text subset. Common accents,
overlines, underlines, and explicit over/under annotations are represented
semantically. `\left` and `\right` provide bounded, nested pairing for the
documented basic fence set. Seven explicit spacing commands carry exact
eighteenth-em widths. An owned normalization pass now
removes brace wrappers, propagates math styles, and resolves large-operator
limit placement. The internal MathML backend renders the complete implemented
syntax as a safe, escaped Presentation MathML subset. Public staged and one-shot
rendering APIs are available for native and freestanding-Wasm callers.
Caller-provided token macros are available through isolated one-shot helpers or
reusable, explicitly owned sessions. Expansion is bounded by independent
recursion, invocation, token, and byte limits.
Separate declaration buffers can be parsed through a restricted,
allocator-owned `\newcommand` API without enabling definition commands inside
expressions.
The optional pre-1.0 `layout` namespace provides pinned STIX Two Math metrics,
checked fixed-point units, and a bounded owned visual box tree for the complete
normalized command set: rows and spacing, scripts and limits, fractions and
roots, stretchy accents and delimiters, annotations, AMS tables, and scoped
presentation. `math.html` and `renderHtmlAlloc` serialize those boxes as fixed
visual HTML paired with the existing safe MathML for accessibility. Hosts must
bundle the matching stylesheet and apply the
[HTML sanitizer contract](docs/HTML_SANITIZER.md). Packaged browser fonts and
downstream backend selection remain a later slice.
Scoped `\mathrm`, `\mathbf`, `\mathit`, `\mathsf`, `\mathtt`, `\mathbb`,
`\mathcal`, and `\mathfrak` alphabets render Latin letters and available digits
through the MathML Core-compatible mathematical alphanumeric Unicode
repertoire.
Explicit display, text, script, and scriptscript commands apply fixed MathML
styles to one primary atom or brace-group body.
Ten scoped size commands from `\tiny` through `\Huge` apply fixed compiled
MathML sizes to one primary atom or brace-group body.
Scoped `\textcolor{name}{body}` and `\color{name}{body}` accept only twelve
compiled named colors and never copy arbitrary CSS values into output.
Explicit `\limits` and `\nolimits` modifiers can override script placement on
large and named operators without expanding the MathML attribute allowlist.
Custom operators can be written as flat upright `\operatorname{name}`,
display-limit `\operatorname*{name}`, or expression-based `\mathop{body}`
forms; the starred and promoted forms use limits in display math by default.

The optional `ams` profile adds bounded `array` columns and vertical separators,
`matrix`, `pmatrix`, `bmatrix`, `Bmatrix`, `vmatrix`, `Vmatrix`, `cases`,
`aligned`, `alignedat`, `split`, `gathered`, `multline`, and `smallmatrix`
environments.
These normalize to backend-neutral table nodes and render through a narrowly
extended MathML contract; the default `core` profile does not recognize
environment commands.

## Documents

- [Implementation plan](docs/IMPLEMENTATION_PLAN.md)
- [HTML/CSS backend design](docs/HTML_CSS_BACKEND_DESIGN.md)
- [Font metric assets](docs/FONT_METRICS.md)
- [Module layout](docs/MODULE_LAYOUT.md)
- [Supported commands](docs/SUPPORTED_COMMANDS.md)

## Build

```sh
./build.sh test
```

The build wrapper selects the Zig version pinned in `build.zig.zon`.

## Package API

```zig
const math = @import("math_typesetter");

var result = try math.renderMathMlAlloc(allocator, "\\frac{x}{2}", .{});
defer result.deinit(allocator);

switch (result) {
    .output => |mathml| use(mathml),
    .diagnostic => |failure| report(failure),
}
```

Use `math.parse` followed by `math.mathml.render` or
`math.mathml.renderAlloc` when one owned document must be rendered repeatedly.
Successful documents and allocating output have explicit `deinit` ownership;
source diagnostics remain distinct from allocator and writer errors.

### Experimental visual layout

```zig
var parsed = try math.parse(allocator, "x+1\\,\\alpha", .{});
defer parsed.deinit();
const document = switch (parsed) {
    .document => |*value| value,
    .diagnostic => |failure| return report(failure),
};

var visual = try math.layout.layoutAlloc(
    allocator,
    document,
    math.layout.metrics.stix_two_math,
    .{},
);
defer visual.deinit();
```

The result contains either an owned layout tree or a source-spanned layout
failure. Allocation, fixed-point, metric, and layout-limit errors remain Zig
errors. The visual backend covers the complete normalized presentation subset,
including scripts and limits, fractions and roots, stretchy constructions,
AMS tables, and scoped presentation.

`math.renderHtmlAlloc` produces fixed-vocabulary visual HTML paired with safe
MathML. Serve `math.html.stylesheet` and the packaged
`src/assets/fonts/ZigMathSTIX.woff2` at `math.html.font_asset_path`. Asset IDs
and SHA-256 constants are exposed under `math.html`; the font license is stored
beside the asset. A `MacroSession` provides the corresponding macro-aware
`renderHtmlAlloc` method.

Review the browser corpus and the ReleaseSmall layout-Wasm budget with:

```sh
ZIG_MATH_CHROMIUM=/path/to/chromium ./tools/browser_visual_regression.sh check
./build.sh -Doptimize=ReleaseSmall check-layout-wasm-size
```

Use the visual baseline's pinned Chromium 140.0.7339.16 (Playwright build 1187)
for reproducible screenshots. Baseline changes require visual review before
running the script with `update`.

## Macros

Macros are data supplied by the caller; they are not hard-coded commands and
cannot redefine built-ins. Positional arguments accept brace groups or single
tokens, matching forms such as `\f\hat\xi`.

```zig
const macros = [_]math.MacroDefinition{.{
    .name = "f",
    .replacement = "#1f(#2)",
    .argument_count = 2,
}};

var result = try math.renderMathMlWithMacrosAlloc(
    allocator,
    "\\f\\hat\\xi",
    &macros,
    .{},
);
defer result.deinit(allocator);
```

Use `MacroSession.init` when the same validated definitions should be reused
across expressions. Sessions own their definitions and must be deinitialized.

Hosts that store declarations as text can parse a separate restricted buffer:

```zig
var declaration_result = try math.parseMacroDeclarationsAlloc(
    allocator,
    "\\newcommand{\\f}[2]{#1f(#2)}",
    .{},
);
defer declaration_result.deinit();

const definitions = switch (declaration_result) {
    .declarations => |declarations| declarations.definitions,
    .diagnostic => |failure| return report(failure),
};
```

The returned declarations own a source copy and their definition slices remain
valid until `declaration_result.deinit()`. Pass them to `MacroSession.init`
before that point; the session copies and owns its validated definitions.
Expression commands such as `\def` and `\newcommand` remain unsupported.

## AMS environments

Select the profile explicitly when rendering table environments:

```zig
var result = try math.renderMathMlAlloc(
    allocator,
    "\\begin{pmatrix}a&b\\\\c&d\\end{pmatrix}",
    .{ .profile = .ams, .display_mode = .display_math },
);
defer result.deinit(allocator);
```

Rows, columns, nesting, nodes, source bytes, and tokens remain bounded by the
normal `Options.limits` contract.

## Compatibility contract

The package implements the commands in
[Supported commands](docs/SUPPORTED_COMMANDS.md); it is not a complete TeX,
LaTeX, AMS, or KaTeX implementation. Unknown and deferred commands return typed
source diagnostics. Hosts remain responsible for recognizing delimiters and
for applying the documented MathML allowlist before inserting renderer output
into a DOM.

See [Compatibility](docs/COMPATIBILITY.md) for the exact profile and stability
policy and [Releasing](docs/RELEASING.md) for the reproducible verification and
tagging checklist.

## Verification

```sh
./build.sh test
./build.sh conformance
./build.sh check-wasm
./build.sh -Doptimize=ReleaseSmall check-wasm
```

The conformance step derives command coverage from the compile-time registry,
checks that every entry is documented and renderable, validates every emitted
element and attribute against the MathML contract, exercises limits and stable
diagnostics, and runs a deterministic arbitrary-input regression corpus.

# Zig Math Typesetter Implementation Plan

## Status

The current main branch builds on the published 0.4.0 package. Milestones 0
through 8 and all eight optional visual-backend slices are complete. The visual
backend includes pinned STIX Two Math metrics and WOFF2 assets, fixed-point
layout, the complete supported normalized presentation set, safe
fixed-vocabulary HTML serialization, composite MathML accessibility, browser
visual regression, and reviewed Wasm size baselines. The library includes
bounded parsing, the documented 263-entry command registry, optional bounded
token macros, restricted declaration-buffer parsing, backend-neutral
normalization, safe Presentation MathML, staged
and one-shot public APIs, native and freestanding-Wasm checks, downstream viewer
integration, and an executable compatibility and hostile-input corpus.

## Objective

Build a reusable pure-Zig library that parses a documented TeX-like mathematics
subset and renders safe Presentation MathML. The library must work for native
targets and `wasm32-freestanding`, remain independent of Markdown and browser
APIs, and provide deterministic results for untrusted input.

The architectural model is similar to KaTeX at a high level: tokenize and
expand input, build a semantic parse tree, normalize it for mathematical style,
then select an output backend. This project does not claim KaTeX compatibility
unless and until its supported-function table and conformance corpus justify
that claim.

## Established product contract

The reusable MathML package:

- parse a well-defined TeX-like math subset;
- support inline and display style as caller options;
- emit only safe Presentation MathML Core elements;
- return typed diagnostics with byte source spans;
- preserve allocator and writer errors as Zig errors;
- enforce explicit complexity limits;
- have no runtime dependencies, global mutable state, I/O, or network access;
- compile as a Zig package for native and freestanding Wasm targets; and
- publish an exact supported-command table.

It does not recognize `$...$`, `$$...$$`, or other host-language delimiters.
Callers pass one delimiter-free expression at a time.

## Non-goals for the MathML phase

- Complete TeX or LaTeX compatibility.
- A browser DOM API.
- Markdown parsing.
- Definition commands inside expressions or globally mutable macros.
- URLs, images, arbitrary HTML, CSS, classes, IDs, or event attributes.
- Equation numbering and document cross-references.
- A custom HTML/CSS layout engine.
- Bundled fonts or font metrics.
- SVG or raster output.
- Chemistry, diagrams, or drawing packages.

## Package API direction

Expose a staged API for callers that want to reuse a parsed expression and a
one-shot API for simple rendering.

Implemented staged shape:

```zig
const math = @import("math_typesetter");

const options: math.Options = .{
    .display_mode = .display_math,
    .strict = true,
    .profile = .core,
    .limits = .{},
};

var result = try math.parse(allocator, source, options);
defer result.deinit();

switch (result) {
    .document => |*document| try math.mathml.render(document, writer),
    .diagnostic => |failure| handle(failure),
}
```

Implemented one-shot shape:

```zig
var result = try math.renderMathMlAlloc(allocator, source, options);
defer result.deinit(allocator);
```

Implemented optional macro shape:

```zig
const definitions = [_]math.MacroDefinition{.{
    .name = "f",
    .replacement = "#1f(#2)",
    .argument_count = 2,
}};

var result = try math.renderMathMlWithMacrosAlloc(
    allocator,
    source,
    &definitions,
    options,
);
defer result.deinit(allocator);
```

`MacroSession.init` provides an explicitly owned reusable definition set when
multiple expressions use the same macros.

Implemented declaration-buffer shape:

```zig
var declarations = try math.parseMacroDeclarationsAlloc(
    allocator,
    "\\newcommand{\\f}[2]{#1f(#2)}",
    .{},
);
defer declarations.deinit();
```

This parses configuration data separately from expression input and returns
owned definitions or a typed byte-spanned declaration diagnostic.

The result unions keep source diagnostics distinct from Zig allocation and
writer errors. These declarations remain pre-1.0 APIs rather than frozen
compatibility promises.

### Ownership

`Document` owns a duplicate of the source plus all tree storage. Macro-expanded
documents own both the caller's original source and the internal expanded
source used by tree spans, plus the expansion-origin map needed by later staged
diagnostics. `Document.source` always returns the original input.
`Document.deinit` releases all owned memory. The output variant returned by
`renderMathMlAlloc` belongs to the caller and is released by
`RenderResult.deinit` with the same allocator.

The one-shot API may use a borrowed source internally because parse,
normalization, and rendering complete before it returns, but that implementation
detail must not leak into public node lifetimes.

### Error model

Keep three failure classes distinct:

1. Allocation errors such as `error.OutOfMemory`.
2. Writer errors from an output backend.
3. Source diagnostics such as unknown commands, missing arguments, invalid
   grouping, or limit exhaustion.

A diagnostic should contain a stable code and byte span. Optional explanatory
text can be formatted separately so size-sensitive Wasm builds can omit it.

The library should not wrap invalid input in host-specific fallback HTML.
Callers decide whether to show source, an error marker, or no output.

## Expression pipeline

```text
UTF-8 expression source
        |
        v
lexer -------- source-spanned tokens
        |
        v
bounded macro expander (opt-in caller definitions)
        |
        v
parser ------- semantic AST
        |
        v
normalizer --- backend-neutral math tree
        |
        +-- MathML renderer
        +-- debug-tree renderer
        +-- fixed-point visual layout
                |
                +-- fixed-vocabulary HTML/CSS renderer + accessible MathML
```

Parse and normalize the complete expression before writing output. Invalid
input must never produce partial MathML.

## Core grammar

Start with a recursive grammar that handles math structure without attempting
to execute TeX:

```text
expression      := atom*
atom            := primary scripts?
primary         := group | command | number | identifier | operator
group           := "{" expression "}"
script-argument := group | primary
scripts         := ("_" script-argument)? ("^" script-argument)?
                 | ("^" script-argument)? ("_" script-argument)?
```

The parser must distinguish math and text modes where behavior differs. It must
attach scripts structurally rather than emit them during tokenization.

## Implemented feature baseline

### Core atoms

- ASCII and Unicode identifiers.
- Decimal numbers.
- Ordinary arithmetic and comparison operators.
- Punctuation and a documented fence set.
- Grouping with braces.
- Superscripts, subscripts, and combined scripts.

### Structured commands

- `\frac{numerator}{denominator}`.
- `\sqrt{radicand}`.
- `\sqrt[index]{radicand}`.
- `\text{plain text}`.
- `\overline`, `\underline`, `\overset`, and `\underset` after the base tree is
  stable.

### Symbols and operators

- Greek letters and common variants.
- Common relations, arrows, binary operators, and set symbols.
- `\sum`, `\prod`, `\coprod`, `\int`, and a small reviewed large-operator set.
- A small explicit spacing-command set.
- `\left` and `\right` for a documented fence set.

### Deferred features

- Array column forms beyond bounded `l`, `c`, `r`, and interior `|` separators.
- Additional AMS environments beyond the documented table set.
- Accent forms beyond the documented narrow and stretchable set.
- Style and size switches beyond the documented fixed set.
- Color forms beyond the documented fixed named palette.
- HTML/CSS output.

Every advertised command must exist in one command registry with unit tests and
an entry in the generated or checked support table. Unknown commands produce a
diagnostic; they are never copied into markup.

## MathML backend

The implemented backend may emit:

```text
math mrow mi mn mo mtext mspace
mfrac msqrt mroot
msub msup msubsup
munder mover munderover
mstyle
mtable mtr mtd
```

The AMS profile adds `mtable`, `mtr`, and `mtd`. Do not emit `semantics`,
`annotation`, `annotation-xml`, `maction`, embedded HTML, or embedded SVG.

Allow only these attributes:

- `class="zig-math"` on the root `<math>` element;
- `display="inline|block"` on the root `<math>` element;
- a renderer-selected `width` from the documented fixed allowlist on `mspace`;
- `columnalign="right|left"` on aligned and array `mtd` elements;
- a bounded space-separated `columnlines` list containing only `solid` and
  `none` on array `mtable` elements;
- `mathvariant="normal"` on `mi` within `\mathrm`;
- `displaystyle="true|false"` on explicit-style fractions; and
- `linethickness="0"` on binomial fractions;
- `accent="true"` and `stretchy="true"` on wide accents;
- `accentunder="true"` on underbraces;
- the four documented fixed `displaystyle` and `scriptlevel` pairs on `mstyle`;
- one of ten fixed `mathsize` values on `mstyle`; and
- one of twelve fixed `mathcolor` keywords on `mstyle`.

No other descendant attributes are emitted. If another attribute later becomes
necessary, add it to the package output contract and host sanitizer guidance in
the same change.

Escape all expression-derived text, including text produced after command
lookup. Element names and attribute names must always be fixed renderer code,
never source or configuration data.

## Compatibility profiles

Design options around profiles without promising all profiles immediately:

- `core`: the documented symbols, structures, scripts, styles, sizes, colors,
  and flat text subset;
- `ams`: validated arrays, matrices, cases, aligned and split structures,
  gathered rows, and multline rows over the core profile;
- caller-provided macros through isolated helpers or an owned session; and
- `full`: an eventual reviewed union, not an alias for complete LaTeX.

Build configuration may omit unused profiles from size-sensitive Wasm builds.
Prefer module boundaries and compile-time configuration over runtime registries
that retain unused code and tables.

## Resource and security limits

Safe defaults apply even when callers do not supply options. The validated
defaults are:

- maximum source length: 64 KiB;
- maximum tokens: 32,768;
- maximum expression nodes: 16,384;
- maximum group and expression depth: 64;
- maximum macro definitions per session: 256;
- maximum macro expansions: 1,024;
- maximum macro recursion depth: 32;
- maximum expanded tokens: 65,536;
- maximum expanded bytes: 262,144;
- bounded numeric dimensions; and
- maximum table rows and columns: 64 each.

Each layer checks the limit for resources it creates. Limit exhaustion returns
a source diagnostic and leaves no partially initialized owned state.

The MathML command set excludes behavior that can produce URLs, arbitrary
attributes, HTML, CSS, external resources, or persistent state. If trust-bearing
commands are ever proposed, they require a separate threat model and must
remain disabled by default.

## Macro expansion design constraints

The implemented token expander sits between lexing and parsing:

- expansion state lives in an explicit `Session`;
- a session is caller-owned and deinitialized explicitly;
- one-shot rendering uses an isolated session;
- persistence across expressions is opt-in;
- argument count, expansion count, output tokens, and recursion are limited;
- untrusted documents do not share sessions; and
- built-in commands cannot be redefined unless an explicit compatibility mode
  permits it.

Replacement templates support up to nine positional arguments, brace-group or
single-token arguments, and `##` for a literal hash. Serialization preserves
token boundaries, and an origin map translates expansion and parser failures
back to the caller's original byte spans. Source-level `\def`, `\newcommand`,
and mutation of a session remain deliberately unsupported.

## Native and Wasm compatibility

The core package must not import libc, threads, environment access, filesystem
APIs, clocks, randomness, or networking. Tests should compile the public module
for `wasm32-freestanding` in addition to running native behavior tests.

The package itself is a Zig module, not a mandatory standalone Wasm binary. A
host links it into its own Wasm module. A separate demonstration Wasm ABI may be
added later, but it must remain an adapter over the same public package API.

## Zig Markdown Viewer integration

The viewer will consume a revision-pinned package dependency and link it into
both its Wasm renderer and native renderer core.

Responsibilities remain separate:

- `zig-markdown-parser` recognizes `$...$` and `$$...$$` and creates math nodes.
- Zig Math Typesetter parses delimiter-free node content and emits MathML.
- Zig Markdown Viewer preserves literal delimiters on diagnostic fallback.
- The viewer sanitizer permits only the package's documented MathML subset.
- The viewer owns CSS, scrolling, print behavior, and standalone documents.

The viewer should not ship a second Wasm module. Static linking preserves its
current one-input/one-output renderer ABI and native/extension parity.

## Testing strategy

### Unit tests

- Token kinds, spans, control words, control symbols, whitespace, and UTF-8.
- Groups, arguments, modes, scripts, precedence, and command parsing.
- Every supported command and every missing-argument path.
- Normalized style and limits placement.
- Exact structural MathML with insignificant whitespace ignored.
- HTML escaping in identifiers, text, operators, and diagnostics.
- Limit boundaries and one-over-limit cases.
- Allocation failures at every owned initialization stage.
- Writer failures after successful parse and normalization.

### Integration tests

- Parse once and render repeatedly.
- One-shot rendering agrees with staged rendering.
- Inline and display styles differ where expected.
- Unknown and disabled commands produce stable diagnostics.
- No invalid expression writes partial output.
- Native and freestanding-Wasm compilation use the same core modules.

### Fuzzing and regression tests

- Fuzz arbitrary byte input through lex, parse, normalize, and MathML output.
- Seed nested groups, script chains, optional arguments, malformed UTF-8,
  repeated commands, large numbers, and macro recursion.
- Convert every crash, excessive allocation, or hang into a small permanent
  regression fixture.
- Assert that successful output contains only the documented tags and
  attributes.

### Conformance and provenance

Maintain an input-level support corpus rather than comparing KaTeX's HTML
byte-for-byte. If third-party TeX or KaTeX fixtures are reused, retain license
and attribution notices and record their exact upstream revision.

A command is supported only when parsing, normalized semantics, MathML output,
failure behavior, and documentation agree.

## Implementation milestones

### Milestone 0: Repository and contracts

- Establish the package build, pinned Zig version, module layout, and CI.
- Finalize ownership, error, diagnostic-span, and limits types.
- Add native tests and a freestanding-Wasm compile check.
- Decide the project license before importing third-party fixtures.

Exit criteria: the empty public package imports and tests successfully for
native and Wasm targets, and ownership is documented.

### Milestone 1: Lexer and owned document

Progress: complete. Source-spanned tokens, the bounded UTF-8 lexer, owned source
and token storage, limit checks, and exhaustive allocation-failure coverage are
implemented. Native and freestanding-Wasm builds exercise the owned document
path.

- Implement byte spans, tokens, source ownership, and diagnostics.
- Tokenize the initial punctuation, control sequence, grouping, script, number,
  identifier, and whitespace forms.
- Add checked token and source limits.
- Add allocation-failure coverage.

Exit criteria: arbitrary input tokenizes or returns a stable diagnostic without
leaks, invalid slices, panics, or unbounded work.

### Milestone 2: Core parser and debug backend

Progress: semantic AST storage and parsing for rows, nested groups, identifiers,
numbers, operators, punctuation, superscripts, subscripts, and combined scripts
are implemented. Fractions require two brace-group arguments, may nest, and may
take scripts. Square roots require a brace-group radicand; indexed roots add an
optional bracketed expression. Roots may also nest and take scripts. The parsed
document owns the source, tokens, nodes, and child-index storage as one lifetime.
The compile-time registry currently maps 263 control-sequence spellings to
typed parser actions: 160 spellings for 150 semantic symbols, 29 named operators,
seven spacing commands, one no-op, and 66 structured commands. The structured
set includes fractions, roots, flat text, accents, annotations, paired fences,
`\substack`, scoped alphabets, styles, sizes, named colors, and AMS environments.
Custom display-limit operators are available through starred
`\operatorname*{name}` and grouped `\mathop{body}` forms. The symbol set
includes lowercase and uppercase Greek, common variants,
arrows, set notation, relations, binary operators, and ordinary mathematical
symbols. `\sum`, `\prod`, and `\coprod` carry display-limit metadata, while
`\int` retains side scripts unless explicitly overridden by `\limits` or
`\nolimits`. The text action preserves a flat UTF-8 content span while
rejecting nested groups and embedded commands. Accents and explicit over/under
annotations use typed semantic children and accept scripts. Paired fences support
parentheses, brackets, escaped braces, angle brackets, floors, ceilings,
vertical bars, and invisible sides with
dedicated delimiter and pairing diagnostics. Seven explicit spacing commands
store signed eighteenth-em units and reject scripts. Deterministic
debug-tree output now covers every implemented AST node through writer and
allocating APIs.

- Implement rows, atoms, groups, scripts, fractions, roots, text, symbols, and
  operators.
- Establish the compile-time command registry.
- Render deterministic debug trees.
- Test complete parse before output behavior.

Exit criteria: all core expressions produce reviewed semantic trees and invalid
expressions return source-spanned diagnostics.

### Milestone 3: Normalization and MathML vertical slice

Progress: the owned normalized tree, parser-group removal, display/text/script
style propagation, fraction and root child styles, annotation styles, and
large-operator limit placement are implemented. The deterministic MathML
backend renders the complete normalized node set, escapes all source-derived
content, propagates writer failures, and has exhaustive allocating-renderer
failure coverage. Public staged parsing and repeated rendering are implemented,
as is a one-shot allocating convenience API. Native tests and both debug and
release-small freestanding-Wasm builds exercise the public path.

- Resolve inline/display style, scripts, operator classes, and large-operator
  limits.
- Implement the initial MathML element subset.
- Add structural output, escaping, and writer-failure tests.
- Add the one-shot rendering API.

Exit criteria: fractions, roots, combined scripts, symbols, text, and large
operators render as safe MathML through staged and one-shot APIs.

### Milestone 4: Viewer integration

Progress: implemented in Zig Markdown Viewer. Inline and fenced display math
use the existing native/Wasm renderer, malformed expressions preserve escaped
source, the DOM boundary applies an exact MathML allowlist, and the reviewed
release-small renderer baseline records the feature's size contribution.

- Add the package as a pinned Zig Markdown Viewer dependency.
- Link it into the existing native and Wasm renderer modules.
- Integrate parser math nodes, literal fallback, strict sanitizer handling, and
  viewer CSS.
- Measure and review marginal release-small Wasm size.

Exit criteria: the viewer renders inline and display math locally through its
existing Wasm ABI and both standalone paths agree.

### Milestone 5: Core compatibility release

Progress: complete. The command registry drives executable
rendering and documentation coverage; the corpus checks both display modes,
output allowlisting, hostile inputs, resource limits, and deterministic
arbitrary inputs. Compatibility, unsupported syntax, and release procedures are
documented. Published releases through 0.4.0 and exact downstream revision pins
exercise the release and dependency workflow.

- Complete and publish the core command support table.
- Run conformance, fuzzing, sanitizer-contract, browser, accessibility, and
  layout QA.
- Document unsupported commands and compatibility policy.
- Tag the first revision suitable for a pinned downstream dependency.

Exit criteria: every advertised command is tested and documented, resource
limits hold under hostile input, and downstream integration is reproducible.

### Milestone 6: Optional AMS profile

Progress: the library profile, bounded semantic table model, validated arrays
with interior vertical separators, matrix variants, cases, aligned, aligned-at,
split, gathered, and multline rows, compact `smallmatrix`, MathML table
vocabulary, fixed alignment attributes, and executable conformance coverage are
implemented. Other advanced array column forms remain deferred. Downstream
sanitizer and renderer integration are complete; the release-small Wasm
baseline is reviewed after each profile addition.

- Add arrays, matrices, cases, aligned structures, and the required MathML table
  elements.
- Define row, column, and alignment limits.
- Extend sanitizer guidance and downstream tests with the exact new subset.

Exit criteria: AMS-profile additions do not alter core-profile output or pull
unused features into core-only Wasm builds.

### Milestone 7: Optional bounded macros

Progress: complete. Caller-provided definitions are compiled into immutable,
owned sessions. One-shot APIs create isolated sessions; reusable sessions keep
definitions across expressions while resetting counters. Expansion supports up
to nine positional token arguments, preserves token boundaries, maps failures
to original source spans, and enforces independent recursion, expansion, token,
and byte limits. Built-ins cannot be redefined, and source-level definition
commands remain unsupported.

- Implement explicit sessions and bounded expansion.
- Add isolated and persistent-session tests.
- Fuzz recursion, arguments, redefinition, and expansion limits.

Exit criteria: macros remain opt-in, bounded, isolated by default, and removable
from builds that do not enable them.

### Milestone 8: Restricted macro declaration input

Progress: complete. A separate allocator-owned parser accepts only comments,
whitespace, and `\newcommand{\name}[N]{replacement}` declarations. It reports
stable syntax, UTF-8, source-size, and definition-count diagnostics with byte
spans. Successful definitions flow through the existing immutable session
validation, so duplicates, built-in collisions, replacements, arguments, and
expansion remain bounded by one implementation.

- Add an owned declaration result with explicit source lifetime.
- Keep declaration parsing independent of Markdown and expression parsing.
- Compile and exercise the public API on native and freestanding Wasm targets.
- Replace downstream duplicate declaration parsers with this package API.

Exit criteria: hosts can load portable declaration text without enabling
mutable expression commands or adding filesystem, browser, or global state.

### Milestone 9: HTML/CSS layout backend

Progress: complete. The backend has pinned metrics and font assets, bounded
fixed-point layout, fixed-vocabulary HTML paired with accessible MathML,
sanitizer guidance, Chromium visual regression, reviewed size baselines, and
an explicit document-local integration in Zig Markdown Viewer. Its concrete
contract remains documented in
[HTML/CSS Backend Design](HTML_CSS_BACKEND_DESIGN.md).

### Active development workflow

Continue typesetter and viewer development together through the sibling
checkout. Viewer validation uses `./build.sh math-dev <step>` so ongoing work
does not repeatedly rewrite the committed remote dependency. Push the
typesetter and run `./build.sh pin-math` only at the pre-push integration
boundary for a viewer change that depends on the new revision.

Chromium is the current browser compatibility and visual-regression target.
Firefox coverage is deferred and is not a development or release gate for this
phase. Chromium end-to-end Wasm, sanitizer, font-loading, basic geometry, and
standalone-export coverage is implemented in Zig Markdown Viewer. The next
hardening work should expand geometry checks across representative widths and
zoom levels, print behavior, and overflow handling.

## Required project checks

Use the pinned compiler through the repository wrapper:

```sh
./build.sh test
./build.sh conformance
./build.sh check-wasm
./build.sh -Doptimize=ReleaseSmall check-wasm
```

Add focused build steps for fuzzing, conformance, Wasm size, and support-table
generation only when their implementations exist. Do not keep placeholder build
steps that pass without exercising behavior.

## Maintained release criteria

Every reusable release must preserve these conditions:

- the public package API has explicit source and output ownership;
- the core grammar and command table are documented and fully tested;
- valid input produces only the documented escaped MathML or fixed-vocabulary
  composite HTML subset;
- invalid, unsupported, and over-limit input returns stable diagnostics without
  partial output;
- allocation and writer failures clean up correctly;
- native and `wasm32-freestanding` builds pass;
- arbitrary-input fuzzing has no known crash, hang, or unbounded-allocation
  case;
- the downstream viewer can link the sibling checkout through `math-dev` during
  development and accept an exact remote pin before push; and
- the project makes no claim of complete TeX, LaTeX, or KaTeX compatibility.

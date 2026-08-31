# Module Layout

## Design rule

The package converts one TeX-like mathematical expression into a typed
expression tree and one or more safe output formats. It does not recognize
Markdown delimiters, inspect a browser DOM, access files or networks, or decide
how a host application presents an invalid expression.

## Dependency direction

```text
root.zig
  |
  +-- options.zig
  +-- limits.zig
  +-- diagnostic.zig
  |
  +-- lexer.zig -------- token.zig
  |       |
  +-- document.zig
  |
  +-- macro_expander.zig
  +-- macro_declarations.zig
  |
  +-- parser.zig ------- ast.zig
  |       |                 |
  |       +---------- command_registry.zig
  |
  +-- normalize.zig
  |
  +-- layout/root.zig
  |       +-- unit.zig
  |       +-- metrics.zig ---- assets/metrics/*.zig
  |       +-- box.zig
  |       +-- debug.zig
  |
  +-- render/mathml.zig
  +-- render/debug.zig
  +-- render/html.zig
```

Lower-level modules must not import output backends. Output backends may depend
on normalized tree types but must not reinterpret TeX source or mutate parser
state.

## Public package root

### `src/root.zig`

Owns the supported public API. It re-exports stable option and diagnostic types
while keeping lexer tokens and internal tree details private.

Implemented public operations:

- parse an owned document;
- parse an owned restricted macro declaration buffer;
- render a parsed document to a writer;
- render MathML into an owned slice;
- lay out the supported normalized visual subset into an owned box tree; and
- format stable diagnostics.

`Document` owns the parsed and normalized trees plus the copied source. `parse`
returns either that document or a source diagnostic. `mathml.render` and
`mathml.renderAlloc` borrow a document for repeatable staged output.
`renderMathMlAlloc` is the one-shot convenience operation and returns either
owned output or a diagnostic. Allocator and writer failures remain Zig errors.

Macro-expanded documents also retain a byte-origin table. Visual-layout
failures are mapped back to the caller's original macro invocation, while
glyph lookup reads the internal expanded source used by normalized spans.

The package root remains orchestration only; parsing, normalization, and output
behavior stay in their internal modules.

The optional `layout` namespace exposes the pre-1.0 fixed-point metric and box
foundation plus normalized leaf/row layout. It does not yet expose structural
formula layout or HTML rendering.

### `src/internal.zig`

Aggregates the parser, normalizer, debug backend, and MathML backend for native
test discovery and the freestanding-Wasm internal pipeline check. It is not part
of the public package contract and contains no parsing or rendering behavior of
its own.

## Configuration and diagnostics

### `src/options.zig`

Defines public behavior choices such as:

- inline or display math mode;
- strictness policy;
- enabled compatibility profile;
- macro policy;
- diagnostic detail; and
- resource limits.

Options must be plain data usable by native and freestanding Wasm callers.

### `src/limits.zig`

Defines named limits and checked counters for:

- source bytes;
- tokens;
- expression nodes;
- parser nesting;
- macro definitions per session;
- macro expansions;
- macro recursion depth;
- expanded token output;
- expanded byte output;
- dimensions; and
- matrix rows and columns.

Limit checks belong at the layer that creates the limited resource. Reaching a
limit returns a stable diagnostic rather than relying on call-stack exhaustion
or allocator failure.

### `src/diagnostic.zig`

Defines stable error codes and byte-based source spans. Diagnostics should be
compact by default so release-small Wasm builds do not retain large explanatory
strings. Human-readable formatting can be optional.

Diagnostics report invalid input, unsupported behavior, and resource limits.
Allocator and writer errors remain Zig errors rather than source diagnostics.

## Front end

### `src/token.zig`

Defines internal token kinds and source spans. Tokens should refer to offsets in
the document's owned source rather than store unstable slices.

The implemented token representation stores only a kind and half-open byte
span. Its checked `lexeme` helper borrows from source supplied by the caller;
tokens themselves own and borrow no source memory.

### `src/lexer.zig`

Converts source bytes into TeX-like tokens. It owns:

- control words and control symbols;
- braces and optional-argument brackets;
- superscript and subscript markers;
- alignment and row separators;
- comments when supported;
- whitespace normalization; and
- invalid UTF-8 policy.

The lexer must not decide command semantics.

The implemented allocating lexer validates the complete source as UTF-8,
collapses whitespace runs, retains comments as single tokens, distinguishes
control words and control symbols, and always appends an end-of-input token.
Its result owns the successful token slice and provides `deinit`; diagnostic
results own no memory. Source and token limits are checked before unbounded work
or allocation.

### `src/document.zig`

Owns a duplicate of one expression source and adopts the lexer's token slice.
Token spans therefore remain valid even if the caller changes or releases its
input after creation. Read-only accessors expose the source, token sequence,
token count, and checked token lexemes until `deinit` releases both allocations.

Document creation preserves the three-part failure model: allocation failure is
a Zig error, invalid source is a non-owning diagnostic result, and success is an
owned document. Every allocation stage has failure-injection coverage. This
lexical document remains internal until parser storage completes the intended
public `Document` contract.

### `src/macro_expander.zig`

Provides optional bounded token expansion between lexing and parsing. It
compiles caller-provided control-word definitions into immutable, allocator-owned
sessions with no process-global state. Definitions support zero through nine
positional arguments, brace-group and single-token arguments, recursive
expansion, and a literal-hash escape.

Each expression receives fresh expansion counters. Definition count, expansion
count, recursion depth, output token count, and output byte count are limited
independently.
Serialized output retains token boundaries, and a per-byte origin map translates
expansion and parser diagnostics back to the original input span. Built-in
commands cannot be redefined. Source-level definition and mutation commands are
outside the implemented surface.

### `src/macro_declarations.zig`

Parses a separate configuration buffer containing only comments, whitespace,
and restricted `\newcommand{\name}[N]{replacement}` declarations. Successful
results own one source copy and a definition slice borrowing from it. Syntax,
UTF-8, source-size, and definition-count failures use a declaration-specific
stable diagnostic code and byte span; allocation remains a Zig error.

This module does not recognize Markdown, execute definitions, or mutate a macro
session. Its output flows through `macro_expander.zig` validation before use.

### `src/command_registry.zig`

Maps supported control sequences to parser actions, semantic symbols, operator
classes, and mode restrictions. The table should be compile-time data and the
single source of truth for the published support matrix.

Commands that can emit URLs, arbitrary HTML, CSS, classes, IDs, or external
resources are outside the trusted MathML surface.

The implemented registry contains 263 exact control-sequence spellings
dispatched through typed parser actions. One hundred sixty spellings map to 150
semantic symbols:
Greek letters and variants, arrows, set notation, relations, binary operators,
ordinary mathematical symbols, and large operators. Large operators declare
whether scripts move to limits in display style. Twenty-nine named operators
carry compiled upright text and limit-placement metadata. Symbol metadata is
stored once per semantic ID, independently of command aliases. The remaining
entries select structured alphabet, explicit style, size, color, and limit
placement, custom operator promotion, fraction, root, text, accent, annotation,
paired-fence, AMS environment, no-op, or spacing parsing. Every entry declares
the minimum cumulative profile that enables it. Tests
enforce unique, lexer-compatible names, complete symbol metadata, and action
lookup. The exact current surface is listed in
[Supported Commands](SUPPORTED_COMMANDS.md).

### `src/parser.zig`

Builds an expression tree from expanded tokens. It owns grouping, arguments,
scripts, modes, environments, and command-specific grammar. It reports source
diagnostics without emitting output markup.

Parsing must complete successfully before an output backend writes anything.

The implemented parser accepts rows, nested brace groups, ASCII and Unicode
identifiers, decimal numbers, operators, punctuation, superscripts, subscripts,
and combined scripts in either source order. Script arguments may be one
primary or a brace group. Whitespace and comments remain in the owned source
but do not become semantic nodes, including around script markers. Commands
in the compile-time symbol registry become semantic symbol nodes and may take
scripts. The `\frac` action consumes exactly two brace-group arguments and
produces a semantic fraction node; fractions may nest and take scripts.
Whitespace and comments may precede each required group, but ungrouped or
missing arguments produce `missing_argument` at the token found in their place.
The `\sqrt` action optionally consumes a bracket-delimited index expression,
then requires one brace-group radicand. Root indices participate in the nesting
limit, and missing closers remain source-spanned structural diagnostics. Square
and indexed roots may nest and take scripts. Unregistered commands produce
`unknown_command`; other deferred syntax produces `unexpected_token` until its
dedicated increment lands.

With the `ams` profile, `\begin` and `\end` delimit bounded table environments.
The parser recognizes validated `array` column specifications with bounded
interior vertical separators, the documented matrix variants, cases, aligned,
aligned-at, split, gathered, and multline forms; constructs semantic row and
cell ranges; enforces independent matrix row and column limits; and reports
stable unknown, unclosed, and mismatched environment diagnostics. The default
core profile reports the environment commands as unknown.
When every `aligned`, `alignedat`, or `split` row starts with `&`, normalization
retains the empty semantic cells while both render backends omit the wholly
empty leading column and its visual padding. Mixed empty and nonempty leading
cells preserve the ordinary right/left alignment pair.

The `\relax` action creates a semantic no-op that cannot take scripts. Common
accent actions accept either a brace group or one primary atom, which supports
token substitutions such as `\f\hat\xi` without weakening the required-group
contracts of fractions, roots, annotations, overlines, or underlines.

The `\text` action requires one brace group and stores its flat interior
as a source span, preserving UTF-8 bytes and whitespace verbatim. Nested braces
return `unexpected_token`; embedded control sequences return
`unsupported_command`. Scripts may attach to the complete text node.

`\overline` and `\underline` each require one brace-group body. `\overset` and
`\underset` require an annotation group followed by a base group, but store
named base and annotation indices so every backend sees semantic child order.
All four structures may nest and take scripts.

`\left` begins a delimiter-bounded row terminated only by the matching
structural `\right`. Nested fence rows participate in the parser nesting limit.
Delimiter orientation, missing closers, and unmatched `\right` commands return
dedicated stable diagnostics before a tree can escape.

Spacing control words and control symbols use the same registry dispatch path.
Each spacing action stores an enum with an exact signed width in eighteenth-em
units. Spacing nodes cannot take scripts.

Missing script arguments point to the marker that requires the argument.
Repeated superscript or subscript markers return the stable `duplicate_script`
diagnostic at the repeated marker.

`ParsedDocument` keeps the lexical document and semantic tree under one
lifetime. Structural failures discard all partially built storage and return a
non-owning diagnostic. Node and nesting limits are checked at the point each
resource would be created, and allocation-failure testing covers the complete
lex-copy-parse path.

### `src/ast.zig`

Defines the owned semantic expression tree. The document owns its source and
tree allocation so stored spans remain valid until `deinit`.

Nodes should represent mathematical meaning rather than MathML tags. Expected
families include rows, identifiers, numbers, operators, text, fractions,
radicals, scripts, under/over constructions, fences, style changes, spacing,
and arrays.

The implemented tree uses stable `u32` node indices and a flattened child-index
array. Rows refer to checked ranges in that array, groups refer to a body node,
script nodes refer to their base and arguments by index, and fraction nodes use
named numerator and denominator indices. Root nodes use a radicand index and an
optional degree index. Combined scripts use named subscript and superscript
fields independent of source order. Annotation nodes also use named base and
annotation fields independent of source order. Text nodes carry a separate
content span so their node span can still cover the complete `\text{...}` syntax. Other leaf
nodes carry only their semantic kind and source span; registered symbol commands
store a semantic symbol ID rather than a borrowed command-name slice. The tree
owns no source slices and exposes checked node and row-child lookup helpers.
Fence nodes store explicit left and right delimiter kinds plus a semantic body
row; the delimiter source is never reinterpreted by output backends.
Spacing nodes store a semantic width enum rather than their command spelling.
Table nodes store a semantic presentation kind and a checked range of table-row
nodes; each table row stores a checked range of expression-row cells. No
environment-name slices or output attributes are retained in the tree.

## Normalization

### `src/normalize.zig`

Resolves input constructs into a backend-neutral math tree. It owns:

- inline versus display style;
- script style propagation;
- operator limits placement;
- fence pairing;
- normalized spacing classes;
- array shape validation; and
- removal of parser-only wrapper nodes.

Keeping this stage separate allows the MathML and HTML layout backends to share
the same semantics.

The implemented normalizer allocates an owned node and child-index tree while
borrowing only source spans from the parsed document. Parser-only brace-group
nodes are removed. Rows and ordinary structures preserve semantic child order.
Every normalized node records display, text, script, or script-script style.

Fraction children step down according to TeX math styles, root indices use
script-script style, and over/under annotations use script style. The three
parser script shapes collapse to one normalized script node with optional named
subscript and superscript children. In display style, sum-like operator metadata
selects limit placement; integrals and inline formulas retain side scripts.

Table cells normalize independently in text style for display and inline table
contexts, while nested script contexts remain script-sized. Table presentation
kinds pass through normalization without becoming backend-specific elements.

Normalization creates no more nodes than parsing, so the parser node limit also
bounds normalized storage. The normalized document owns its allocations and has
exhaustive allocation-failure coverage. Its source spans remain valid while the
corresponding parsed document is alive.

## Visual layout foundation

### `src/layout/`

`unit.zig` defines signed checked fixed-point math units with 65,536 units per
em. `metrics.zig` provides immutable binary-search lookup over the generated
STIX Two Math table and converts design units without runtime allocation.

`box.zig` owns bounded node, child-index, and glyph arrays for glyph runs,
lists, kerns, rules, overlaps, shifts, delimiters, and accessibility
boundaries. Builders accept only existing child indices, making every finished
tree acyclic. Each tree records checked dimensions and subtree depth;
allocation and limit failures clean up transactional appends.

`debug.zig` emits a deterministic integer-unit tree for layout tests. Font
parsing remains in `tools/`; runtime modules import only the reviewed generated
data under `src/assets/metrics/`. See [Font Metric Assets](FONT_METRICS.md).

`spacing.zig` defines the eight visual atom classes, contextual binary-operator
demotion, and the compiled normal and tight-style spacing tables. Spacing widths
use exact eighteenth-em units and explicit kern nodes remain additive without
breaking atom adjacency.

`layout.zig` traverses normalized rows and maps source-backed identifiers,
numbers, operators, punctuation, flat text, registered symbols, named
operators, and explicit spacing into metric-backed runs and kerns. It classifies
row atoms, normalizes unary uses of binary operators, inserts automatic spacing,
and lays out side scripts and operator limits with the pinned OpenType MATH
constants. Script placement applies normalized styles, italic correction,
baseline-drop bounds, minimum vertical gaps, collision clearance, and fixed
space after side scripts. Ruled fractions center their children around a
metric-driven rule and axis; binomials use the separate stack shifts and gap.
Roots combine a fixed radical delimiter part with a metric-driven overbar,
clearance, extra ascender, and optional scriptscript index. Fixed radical and
parenthesis parts remain ready for the later delimiter-variant selection slice.
The engine aggregates checked dimensions and wraps the visual root in a
source-spanned accessibility boundary. Missing glyphs and unsupported
normalized structures are distinct typed failures; allocator, metric,
arithmetic, and layout-limit failures remain Zig errors.

## Output backends

### `src/render/mathml.zig`

The primary production backend. It emits a deliberately small Presentation
MathML subset to `std.Io.Writer` and escapes every text token.

It must never emit scriptable attributes, URLs, embedded HTML, embedded SVG,
`annotation-xml`, or caller-controlled tag and attribute names.

The implemented backend writes one compact `<math class="zig-math"
display="inline|block">` tree to `std.Io.Writer`. Rows, token roles, scripts,
display limits, fractions, square and indexed roots, text, line accents,
annotations, fences, spacing, tables, scoped mathematical alphabets, explicit
styles, fixed sizes, and named colors all map
from normalized semantics without reinterpreting TeX commands.

Every source-derived identifier, number, operator, punctuation, and text byte
is XML-escaped. Symbol scalars and fence characters come only from compile-time
tables. `mspace` widths come from a fixed mapping of semantic spacing enums.
AMS tables add only `mtable`, `mtr`, and `mtd`; aligned cells select only fixed
`right` or `left` values for `columnalign`. Roman identifiers use the fixed
`mathvariant="normal"` value; other alphabets use compiled Unicode mappings.
Array separators select a bounded `columnlines` list containing only compiled
`solid` and `none` tokens.
Size and color wrappers select only compiled `mathsize` and `mathcolor` values.

`render` preserves `WriteFailed`; `renderAlloc` returns caller-owned bytes and
maps allocation-backed writer failure to `OutOfMemory`. Exact-output, escaping,
writer-failure, allocation-failure, and freestanding-Wasm tests cover the
backend.

### `src/render/debug.zig`

Emits a deterministic textual tree for unit tests, parser debugging, and review
of normalization changes. It is not a user-facing serialization format.

The implemented backend writes an indented S-expression with a source span on
every node. Source-backed leaves and semantic Unicode scalars use Zig-escaped
byte strings, making output stable and ASCII-only. Symbol nodes also include
their semantic ID, role, and atom class. Combined scripts always render in
base/subscript/superscript order, independent of their source marker order.
Fractions render their numerator before their denominator.
Square roots render their radicand; indexed roots render the radicand before the
index, matching semantic and future MathML child order rather than source order.
Text output shows the full syntax span and escapes the verbatim content span.
Over/under annotation nodes render the base before the annotation.
Fence output includes both semantic delimiter kinds before its body row.
Spacing output includes both its semantic name and signed eighteenth-em width.

`render` writes to `std.Io.Writer` without allocating and propagates
`WriteFailed`. `renderAlloc` returns caller-owned bytes and reports allocation
failure as `OutOfMemory`. Exact-output, fixed-writer failure, exhaustive
allocation-failure, and freestanding-Wasm tests cover the backend.

### `src/render/html.zig`

Implements the fixed-vocabulary KaTeX-style HTML serializer for bounded visual
box trees. It emits only reviewed `span` classes and canonical `em` dimensions,
then pairs the visual subtree with the existing MathML output for
accessibility. The versioned stylesheet and browser font remain separate host
assets, so MathML-only consumers do not retain them.

Glyph runs carry the fixed font scale used to compute their metrics. Horizontal
and overlay containers serialize explicit position wrappers from each child's
height and depth, preventing CSS flex/grid baseline synthesis from collapsing
scripts, fractions, roots, limits, and table rows.

Its implemented contract is
[HTML/CSS Backend Design](HTML_CSS_BACKEND_DESIGN.md).

## Tests

Unit tests remain beside their implementation modules. Cross-module tests and
fixtures live under `tests/`:

```text
tests/
├── README.md
├── fixtures/
├── conformance.zig
├── integration.zig
├── allocation_failures.zig
└── wasm_compatibility.zig
```

Only create test files when they contain executable coverage. Third-party
fixtures require recorded provenance and licensing.

## Host integration

A host such as Zig Markdown Viewer should:

1. recognize Markdown math delimiters in its Markdown parser;
2. pass delimiter-free expression source to this package;
3. choose inline or display mode;
4. render returned MathML inside its existing HTML output;
5. preserve original delimited source when this package reports a diagnostic;
6. sanitize MathML according to the exact emitted subset; and
7. supply CSS and document-level layout.

The host should link this package into its existing renderer Wasm module. A
second Wasm binary is not required for library use.

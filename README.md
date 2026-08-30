# Zig Math Typesetter

A planned pure-Zig TeX-like math parser and typesetter for native and
`wasm32-freestanding` targets.

The first output backend will generate a safe Presentation MathML subset. The
package is intended to be reusable by projects such as Zig Markdown Viewer
without depending on Markdown syntax, JavaScript, browser DOM APIs, fonts, or
runtime network access.

The repository currently contains the foundational public contracts, bounded
UTF-8 lexer, allocator-owned documents, and the first semantic parser slice for
rows, groups, leaf atoms, scripts, and an initial registry of Greek, binary, and
relation symbol commands, including variants, arrows, and set notation. The
registry also distinguishes display-limit operators such as `\sum` from
side-script operators such as `\int`. The first structured command, `\frac`,
supports nested and scripted fractions with two required brace-group arguments.
Square and indexed roots are available through `\sqrt`. A deterministic
debug-tree backend is available for parser review. `\text` supports an initial flat,
verbatim plain-text subset. Overlines, underlines, and explicit over/under
annotations are represented semantically. `\left` and `\right` provide bounded,
nested pairing for the documented basic fence set. Seven explicit spacing
commands carry exact eighteenth-em widths. An owned normalization pass now
removes brace wrappers, propagates math styles, and resolves large-operator
limit placement. The internal MathML backend renders the complete implemented
syntax as a safe, escaped Presentation MathML subset. Public staged and one-shot
rendering APIs are available for native and freestanding-Wasm callers.

## Documents

- [Implementation plan](docs/IMPLEMENTATION_PLAN.md)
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

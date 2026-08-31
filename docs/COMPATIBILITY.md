# Compatibility

## Profile

The current main branch builds on version 0.4.0 and extends the default `core`
profile with the documented scoped presentation commands. The optional
cumulative `ams` profile additionally enables the documented array, matrix,
cases, aligned, `alignedat`, `split`, `gathered`, `multline`, and `smallmatrix`
environments. The
complete, case-sensitive surface is
[Supported commands](SUPPORTED_COMMANDS.md). A construct is supported only when
the registry, parser semantics, normalization, MathML output, diagnostics,
executable conformance corpus, and documentation agree.

This profile is TeX-like input, not a claim of complete TeX, LaTeX, AMS, or
KaTeX compatibility. The package does not recognize `$...$`, `$$...$$`, or any
other host-language delimiter. It has no browser, Markdown, filesystem,
network, font, or DOM behavior.

## Deliberately unsupported

- definition commands inside expressions, mutable definitions, and
  process-global macro state;
- array column forms beyond `l`, `c`, `r`, and bounded interior `|`
  separators, and other unlisted environments;
- equation numbering and cross-references;
- unlisted style commands, size commands, color commands, and class commands;
- URLs, images, arbitrary HTML, SVG, CSS, and event attributes;
- chemistry, diagrams, and drawing packages; and
- HTML/CSS, SVG, canvas, or raster layout backends.

Unknown command spellings return `unknown_command`. Syntax that is tokenized but
outside the current grammar returns a stable typed diagnostic. Invalid and
over-limit input never returns partial MathML.

Caller-provided token macros are an opt-in extension over the command profile.
Definitions are validated and copied into an isolated one-shot or reusable
caller-owned session. Built-ins cannot be redefined, and expansion is bounded
independently by invocation count, recursion depth, token count, and byte count.
Hosts may obtain the same definition data from a separate restricted
`\newcommand{\name}[N]{replacement}` buffer. Declaration parsing owns its input
copy, reports stable byte-spanned diagnostics, and does not execute definitions
or alter expression-parser state.

## Output and host boundary

The only output vocabulary is documented in
[Supported commands](SUPPORTED_COMMANDS.md#mathml-output-contract). All
source-derived text is XML-escaped. The library neither trusts nor inserts DOM
nodes; a browser host must independently allowlist the exact namespace,
elements, root attributes, fixed `mspace` widths, fixed `mtd` alignment values,
bounded `mtable` column-line tokens, and fixed `mathvariant="normal"` values on
`mi`.
Explicit math styles additionally admit only the four documented fixed
`displaystyle` and `scriptlevel` pairs on `mstyle`. Scoped sizes and colors
admit only the documented fixed `mathsize` values and `mathcolor` keywords.

Native MathML presentation and accessibility depend on the consuming browser,
platform, fonts, and assistive technology. Hosts should test representative
inline and display expressions, zoom and narrow layouts, copy/selection,
printing, high-contrast themes, and screen-reader exposure in their supported
browser matrix.

## Stability

Diagnostic numeric values, explicit ownership rules, and the documented
command/output contract are intentional compatibility surfaces. Before 1.0,
Zig API names and tree internals may change between minor versions. Removing
syntax or changing the meaning of an accepted expression requires a changelog
entry and a minor version bump; compatible command additions require
conformance and sanitizer contract updates.

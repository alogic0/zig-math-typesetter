# Supported Commands

## Contract

Command names are exact and case-sensitive. The parser accepts only the control
sequences listed below; an unlisted control sequence returns `unknown_command`. Registry
entries dispatch a semantic symbol, named operator, or structured parser action.
Aliases map to one semantic symbol before any output backend runs.

The Unicode column records the registry's semantic scalar. The MathML backend
uses this scalar rather than copying command spellings into output.

## MathML output contract

The public renderer emits only `math`, `mrow`, `mi`, `mn`, `mo`, `mtext`,
`mspace`, `mfrac`, `msqrt`, `mroot`, `msub`, `msup`, `msubsup`, `munder`,
`mover`, `munderover`, `mstyle`, `mtable`, `mtr`, and `mtd`. Root attributes are fixed to
`class="zig-math"` and `display="inline|block"`. Descendant attributes are a
renderer-selected `width` on `mspace`, drawn from `-0.1667em`, `0.1667em`,
`0.2222em`, `0.2778em`, `0.3333em`, `1em`, or `2em`, and
`columnalign="right|left"` on `mtd` within `aligned`. Other fixed descendant
attributes are `mathvariant="normal"` on `mi`, `displaystyle="true|false"` on
`mfrac`, `linethickness="0"` on binomial `mfrac` elements,
`accent="true"` on wide-accent `mover`, `stretchy="true"` on their `mo`, and
`accentunder="true"` on underbrace `munder`, plus four compiled
`displaystyle`/`scriptlevel` combinations and ten compiled `mathsize` values
on `mstyle`. The same element may carry one of twelve compiled `mathcolor`
keywords.

All source-derived text is escaped for `&`, `<`, `>`, double quotes, and single
quotes. Element names, attribute names, symbol scalars, fence characters, and
spacing widths are selected exclusively by compiled renderer code.

## Core symbol commands

| Command | Unicode | Role | Atom class |
| --- | --- | --- | --- |
| `\alpha` | α | identifier | ordinary |
| `\beta` | β | identifier | ordinary |
| `\gamma` | γ | identifier | ordinary |
| `\delta` | δ | identifier | ordinary |
| `\epsilon` | ε | identifier | ordinary |
| `\zeta` | ζ | identifier | ordinary |
| `\eta` | η | identifier | ordinary |
| `\theta` | θ | identifier | ordinary |
| `\iota` | ι | identifier | ordinary |
| `\kappa` | κ | identifier | ordinary |
| `\lambda` | λ | identifier | ordinary |
| `\mu` | μ | identifier | ordinary |
| `\nu` | ν | identifier | ordinary |
| `\xi` | ξ | identifier | ordinary |
| `\pi` | π | identifier | ordinary |
| `\rho` | ρ | identifier | ordinary |
| `\sigma` | σ | identifier | ordinary |
| `\tau` | τ | identifier | ordinary |
| `\upsilon` | υ | identifier | ordinary |
| `\phi` | φ | identifier | ordinary |
| `\chi` | χ | identifier | ordinary |
| `\psi` | ψ | identifier | ordinary |
| `\omega` | ω | identifier | ordinary |
| `\pm` | ± | operator | binary |
| `\times` | × | operator | binary |
| `\cdot` | ⋅ | operator | binary |
| `\le` | ≤ | operator | relation |
| `\leq` | ≤ | operator | relation |
| `\ge` | ≥ | operator | relation |
| `\geq` | ≥ | operator | relation |
| `\ne` | ≠ | operator | relation |
| `\neq` | ≠ | operator | relation |
| `\varepsilon` | ϵ | identifier | ordinary |
| `\vartheta` | ϑ | identifier | ordinary |
| `\varkappa` | ϰ | identifier | ordinary |
| `\varpi` | ϖ | identifier | ordinary |
| `\varphi` | ϕ | identifier | ordinary |
| `\varrho` | ϱ | identifier | ordinary |
| `\varsigma` | ς | identifier | ordinary |
| `\Gamma` | Γ | identifier | ordinary |
| `\Delta` | Δ | identifier | ordinary |
| `\Theta` | Θ | identifier | ordinary |
| `\Lambda` | Λ | identifier | ordinary |
| `\Pi` | Π | identifier | ordinary |
| `\Sigma` | Σ | identifier | ordinary |
| `\Xi` | Ξ | identifier | ordinary |
| `\Upsilon` | Υ | identifier | ordinary |
| `\Phi` | Φ | identifier | ordinary |
| `\Psi` | Ψ | identifier | ordinary |
| `\Omega` | Ω | identifier | ordinary |
| `\leftarrow` | ← | operator | relation |
| `\gets` | ← | operator | relation |
| `\rightarrow` | → | operator | relation |
| `\to` | → | operator | relation |
| `\leftrightarrow` | ↔ | operator | relation |
| `\Leftarrow` | ⇐ | operator | relation |
| `\Rightarrow` | ⇒ | operator | relation |
| `\Leftrightarrow` | ⇔ | operator | relation |
| `\mapsto` | ↦ | operator | relation |
| `\in` | ∈ | operator | relation |
| `\notin` | ∉ | operator | relation |
| `\ni` | ∋ | operator | relation |
| `\subset` | ⊂ | operator | relation |
| `\subseteq` | ⊆ | operator | relation |
| `\supset` | ⊃ | operator | relation |
| `\supseteq` | ⊇ | operator | relation |
| `\cup` | ∪ | operator | binary |
| `\cap` | ∩ | operator | binary |
| `\emptyset` | ∅ | identifier | ordinary |
| `\approx` | ≈ | operator | relation |
| `\equiv` | ≡ | operator | relation |
| `\sim` | ∼ | operator | relation |
| `\propto` | ∝ | operator | relation |
| `\div` | ÷ | operator | binary |
| `\ast` | ∗ | operator | binary |
| `\oplus` | ⊕ | operator | binary |
| `\otimes` | ⊗ | operator | binary |
| `\wedge` | ∧ | operator | binary |
| `\land` | ∧ | operator | binary |
| `\vee` | ∨ | operator | binary |
| `\lor` | ∨ | operator | binary |
| `\infty` | ∞ | identifier | ordinary |
| `\partial` | ∂ | identifier | ordinary |
| `\nabla` | ∇ | identifier | ordinary |
| `\sum` | ∑ | operator | large operator |
| `\prod` | ∏ | operator | large operator |
| `\coprod` | ∐ | operator | large operator |
| `\int` | ∫ | operator | large operator |
| `\langle` | ⟨ | operator | ordinary |
| `\rangle` | ⟩ | operator | ordinary |
| `\lfloor` | ⌊ | operator | ordinary |
| `\rfloor` | ⌋ | operator | ordinary |
| `\lceil` | ⌈ | operator | ordinary |
| `\rceil` | ⌉ | operator | ordinary |
| `\Vert` | ‖ | operator | ordinary |
| `\forall` | ∀ | operator | ordinary |
| `\exists` | ∃ | operator | ordinary |
| `\nexists` | ∄ | operator | ordinary |
| `\neg`, `\lnot` | ¬ | operator | ordinary |
| `\top` | ⊤ | operator | ordinary |
| `\bot` | ⊥ | operator | ordinary |
| `\vdash` | ⊢ | operator | relation |
| `\models` | ⊨ | operator | relation |
| `\therefore` | ∴ | operator | relation |
| `\because` | ∵ | operator | relation |
| `\implies` | ⇒ | operator | relation |
| `\iff` | ⇔ | operator | relation |
| `\ll` | ≪ | operator | relation |
| `\gg` | ≫ | operator | relation |
| `\prec` | ≺ | operator | relation |
| `\preceq` | ≼ | operator | relation |
| `\succ` | ≻ | operator | relation |
| `\succeq` | ≽ | operator | relation |
| `\cong` | ≅ | operator | relation |
| `\simeq` | ≃ | operator | relation |
| `\mid` | ∣ | operator | relation |
| `\nmid` | ∤ | operator | relation |
| `\parallel` | ∥ | operator | relation |
| `\perp` | ⟂ | operator | relation |
| `\iint` | ∬ | operator | large operator |
| `\iiint` | ∭ | operator | large operator |
| `\oint` | ∮ | operator | large operator |
| `\bigcup` | ⋃ | operator | large operator |
| `\bigcap` | ⋂ | operator | large operator |
| `\bigvee` | ⋁ | operator | large operator |
| `\bigwedge` | ⋀ | operator | large operator |
| `\bigoplus` | ⨁ | operator | large operator |
| `\bigotimes` | ⨂ | operator | large operator |
| `\uparrow` | ↑ | operator | relation |
| `\downarrow` | ↓ | operator | relation |
| `\updownarrow` | ↕ | operator | relation |
| `\Uparrow` | ⇑ | operator | relation |
| `\Downarrow` | ⇓ | operator | relation |
| `\Updownarrow` | ⇕ | operator | relation |
| `\nearrow` | ↗ | operator | relation |
| `\searrow` | ↘ | operator | relation |
| `\swarrow` | ↙ | operator | relation |
| `\nwarrow` | ↖ | operator | relation |
| `\hookleftarrow` | ↩ | operator | relation |
| `\hookrightarrow` | ↪ | operator | relation |
| `\mp` | ∓ | operator | binary |
| `\circ` | ∘ | operator | binary |
| `\bullet` | ∙ | operator | binary |
| `\star` | ⋆ | operator | binary |
| `\diamond` | ⋄ | operator | binary |
| `\uplus` | ⊎ | operator | binary |
| `\sqcap` | ⊓ | operator | binary |
| `\sqcup` | ⊔ | operator | binary |
| `\triangleleft` | ◁ | operator | binary |
| `\triangleright` | ▷ | operator | binary |
| `\aleph` | ℵ | identifier | ordinary |
| `\hbar` | ℏ | identifier | ordinary |
| `\ell` | ℓ | identifier | ordinary |
| `\Re` | ℜ | identifier | ordinary |
| `\Im` | ℑ | identifier | ordinary |
| `\ldots` | … | operator | ordinary |
| `\cdots` | ⋯ | operator | ordinary |
| `\vdots` | ⋮ | operator | ordinary |
| `\ddots` | ⋱ | operator | ordinary |

The `le`/`leq`, `ge`/`geq`, `ne`/`neq`, `leftarrow`/`gets`,
`rightarrow`/`to`, `wedge`/`land`, and `vee`/`lor` pairs are aliases. Each pair
stores the same semantic symbol ID in the AST.
`\neg`/`\lnot`, `\Rightarrow`/`\implies`, and
`\Leftrightarrow`/`\iff` are aliases in the same way.

The large operators carry an additional limit-placement contract: `\sum`,
`\prod`, and `\coprod` use under/over limits in display style and side scripts
otherwise. `\int` keeps side scripts in both styles.
The multiple and contour integrals also keep side scripts. The six `\big...`
operators use display limits like `\sum`.

### Limit placement modifiers

`\limits` and `\nolimits` may follow a large operator, named operator,
`\operatorname`, `\operatorname*`, or `\mathop` and must appear before `_` and
`^` scripts. `\limits` forces
under/over placement in both inline and display styles; `\nolimits` forces side
scripts in both styles. For example, `\int\limits_0^1` uses `munderover`, while
`\sum\nolimits_{i=0}^n` uses `msubsup` even in display math. Misplaced,
repeated, or post-script modifiers return `unexpected_token`.

## Named operators

| Commands | Rendered text | Script placement |
| --- | --- | --- |
| `\sin`, `\cos`, `\tan`, `\cot`, `\sec`, `\csc` | command name | side scripts |
| `\arcsin`, `\arccos`, `\arctan` | command name | side scripts |
| `\sinh`, `\cosh`, `\tanh`, `\coth` | command name | side scripts |
| `\log`, `\ln`, `\exp` | command name | side scripts |
| `\lim` | lim | display limits |
| `\limsup` | lim sup | display limits |
| `\liminf` | lim inf | display limits |
| `\min`, `\max`, `\sup`, `\inf` | command name | display limits |
| `\det`, `\gcd`, `\deg`, `\dim`, `\ker` | command name | side scripts |
| `\Pr` | Pr | side scripts |

Named operators are semantic atoms rendered as compiled upright text rather
than as a sequence of source identifiers. Display-limit operators use
under/over placement in display math and side scripts in inline math. All other
named operators keep side scripts in both styles.

## Structured commands

### Mathematical alphabets

| Command | Semantic alphabet | Rendered repertoire |
| --- | --- | --- |
| `\mathrm{body}` | roman | original characters; `mathvariant="normal"` on `mi` |
| `\mathbf{body}` | bold | mathematical bold Latin letters, Greek symbols, and digits |
| `\mathit{body}` | italic | mathematical italic Latin letters and Greek symbols |
| `\mathsf{body}` | sans serif | mathematical sans-serif Latin letters and digits |
| `\mathtt{body}` | monospace | mathematical monospace Latin letters and digits |
| `\mathbb{body}` | double struck | mathematical double-struck Latin letters and digits |
| `\mathcal{body}` | script | mathematical script Latin letters |
| `\mathfrak{body}` | Fraktur | mathematical Fraktur Latin letters |

Each command requires one brace-group body and creates a scoped semantic
alphabet node. Alphabet nodes may nest; an inner selection overrides its outer
selection only for the inner body. Ordinary operators, punctuation, spacing,
text, and named operators are unchanged. Unsupported characters are preserved
rather than approximated.

Except for `\mathrm`, the renderer emits Unicode Mathematical Alphanumeric
Symbols instead of legacy `mathvariant` values. This follows MathML Core's
portable rendering model while keeping the output contract free of
source-controlled attributes. Script and Fraktur have no digit repertoire, so
digits inside `\mathcal` and `\mathfrak` are preserved.

Bold and italic mapping covers ordinary uppercase and lowercase Greek letters,
final sigma, nabla, partial differential, and the supported epsilon, theta,
kappa, phi, rho, and pi variants. Greek scalars are preserved in alphabets that
do not define a corresponding Unicode repertoire.

### Explicit math styles

| Command | Fixed MathML style |
| --- | --- |
| `\displaystyle body` | `displaystyle="true" scriptlevel="0"` |
| `\textstyle body` | `displaystyle="false" scriptlevel="0"` |
| `\scriptstyle body` | `displaystyle="false" scriptlevel="1"` |
| `\scriptscriptstyle body` | `displaystyle="false" scriptlevel="2"` |

Each style command consumes one following primary atom. A brace group can scope
the style over a complete row, as in `\displaystyle{\sum_i^n}`. Scripts may
attach to an ungrouped styled atom; their normalization and large-operator limit
placement use the selected style. The renderer emits one `mstyle` with only the
fixed attribute pair shown above.

### Scoped math sizes

| Commands | Fixed `mathsize` |
| --- | --- |
| `\tiny`, `\scriptsize`, `\footnotesize`, `\small`, `\normalsize` | `0.5em`, `0.7em`, `0.8em`, `0.85em`, `1em` |
| `\large`, `\Large`, `\LARGE`, `\huge`, `\Huge` | `1.2em`, `1.44em`, `1.73em`, `2.07em`, `2.49em` |

Each size command consumes one primary atom. Use a brace group to scope the
size over a row, as in `\large{x+y}`. Values are selected by compiled metadata;
arbitrary dimensions are not accepted or copied to MathML.

### Fixed named colors

`\textcolor{name}{body}` and `\color{name}{body}` require two brace groups and
accept only `black`, `white`, `red`, `green`, `blue`, `cyan`, `magenta`,
`yellow`, `gray`/`grey`, `orange`, `purple`, or `brown`. The alias `grey`
normalizes to the compiled `gray` value. Hex values, CSS functions, arbitrary
keywords, opacity, and ungrouped bodies are rejected.

### `\relax`

`\relax` is a semantic no-op. It emits no MathML and cannot take scripts. It is
primarily useful as a harmless token argument during macro expansion.

Literal `(` and `)` are accepted as ordinary delimiter punctuation and render
as `mo` elements. Scalable paired delimiters remain the responsibility of
`\left` and `\right`.

### `\frac{numerator}{denominator}`

`\frac` creates a semantic fraction node whose children are the numerator and
denominator groups. Both arguments must be enclosed in braces. Whitespace and
comments may appear before either group, and empty groups are accepted.

Fractions may nest, and superscripts or subscripts may attach to the complete
fraction. A missing or ungrouped numerator or denominator returns
`missing_argument` at the token found where the required group should begin, or
at the end-of-input point when no token remains.

### `\dfrac`, `\tfrac`, and `\binom`

`\dfrac{numerator}{denominator}` and `\tfrac{numerator}{denominator}` use the
same required-group grammar as `\frac` while selecting fixed display and text
fraction styles. They emit `displaystyle="true"` and `displaystyle="false"`
respectively on `mfrac`.

`\binom{upper}{lower}` emits a parenthesized fraction with the fixed
`linethickness="0"` value. Its parentheses and attribute are renderer-selected;
source input cannot alter either. All three constructions may nest and take
scripts like ordinary fractions.

### `\sqrt{radicand}` and `\sqrt[index]{radicand}`

`\sqrt` creates a semantic root node. A bracket-delimited index is optional,
but the radicand must always be enclosed in braces. Whitespace and comments may
appear before the optional index and before the radicand. Empty index and
radicand expressions are accepted.

Roots may nest, and superscripts or subscripts may attach to the complete root.
The index is parsed as a normal expression and participates in the configured
nesting and node limits. An ungrouped or missing radicand returns
`missing_argument` at the token found where the brace group should begin, or at
the end-of-input point. An index without a closing `]` returns `unclosed_group`
at its opening bracket; a mismatched closer returns `unexpected_token` at that
closer.

### `\text{plain text}`

`\text` creates one semantic text node and preserves the bytes between its
braces verbatim, including whitespace, `%`, brackets, script markers, alignment
characters, and ordinary punctuation. Empty text is accepted, and scripts may
attach to the complete text node.

This subset is deliberately flat: nested braces return
`unexpected_token`, and embedded control words, control symbols, or row
separators return `unsupported_command`. A missing or ungrouped argument returns
`missing_argument`; a missing closing brace returns `unclosed_group` at the
opening brace. MathML rendering XML-escapes all preserved content.

### `\operatorname{name}`

`\operatorname` accepts the same flat UTF-8 content grammar as `\text`, but
creates one semantic operator atom and renders it as an upright `mi` with the
fixed `mathvariant="normal"` value. Scripts attach to the complete operator and
remain side scripts. Nested groups and embedded commands are rejected, and all
preserved content is XML-escaped.

The immediate starred form `\operatorname*{name}` uses the same flat content
grammar and upright rendering, but places scripts under and over the operator in
display math. Inline math keeps side scripts. Both forms accept explicit
`\limits` and `\nolimits` overrides before scripts.

### `\mathop{body}`

`\mathop` promotes one required brace-group expression to an operator with the
same default placement as `\operatorname*`: under/over limits in display math
and side scripts inline. Unlike `\operatorname`, its body is a normal parsed
math expression and may contain nested structures and supported commands.
Explicit `\limits` and `\nolimits` overrides must follow the closing brace and
precede any `_` or `^` scripts.

### `\pmod{modulus}`

`\pmod` requires one brace-group argument and creates a semantic
parenthesized-modulo node. It renders compiled parentheses, upright `mod`, and
the fixed interword spacing before the normalized argument. The complete node
may take scripts; missing or ungrouped arguments return `missing_argument`.

### `\substack{row\\row}`

`\substack` requires one brace-group body and parses `\\` as a row separator.
It creates a one-column table normalized in script style, making it suitable for
multi-line limits such as `\sum_{\substack{i=0\\i<n}}`. An `&` cell separator
is rejected because every row has exactly one cell. Rows are bounded by
`max_matrix_rows`; missing or ungrouped bodies return `missing_argument`.

### `\overline{body}` and `\underline{body}`

These commands require one brace-group body and create semantic line-accent
nodes. They may nest and may take scripts. Missing or ungrouped bodies return
`missing_argument` at the token found where the group should begin.

### `\hat{body}`, `\vec{body}`, `\bar{body}`, `\tilde{body}`, `\dot{body}`, and `\ddot{body}`

These commands accept either one brace-group body or one ungrouped primary atom
and create a semantic accent node with a compiled accent kind. They render with
`^`, `→`, `¯`, `~`, `˙`, and `¨` respectively. Accents may nest and may take
scripts. A missing body returns `missing_argument` at end of input.

### `\widehat{body}` and `\widetilde{body}`

Wide accents accept the same grouped or single-primary grammar as the narrow
accent commands, but carry a distinct semantic kind. They emit fixed
`accent="true"` and `stretchy="true"` hints so MathML layout can stretch the
compiled `^` or `~` character over a multi-atom body.

The narrow `\acute`, `\grave`, `\check`, `\breve`, `\mathring`, `\dddot`, and
`\ddddot` commands use the same single-primary or grouped-body grammar and emit
compiled accent characters. The wide `\overrightarrow`, `\overleftarrow`,
`\overleftrightarrow`, `\overleftharpoon`, and `\overrightharpoon` commands emit
compiled stretchable arrow or harpoon accents.

### `\overbrace{body}` and `\underbrace{body}`

These commands require one brace-group body and emit compiled stretchable `⏞`
and `⏟` accents. The fixed `accent="true"` or `accentunder="true"` hint keeps
attached superscript or subscript annotations at the expected level. Missing or
ungrouped bodies return `missing_argument`.

### `\overset{annotation}{base}` and `\underset{annotation}{base}`

These commands require two brace groups in source order: annotation, then base.
The semantic node stores named base and annotation children so renderers do not
depend on source argument order. The complete construction may take scripts.
Missing or ungrouped arguments return `missing_argument` at the corresponding
position.

### `\left delimiter ... \right delimiter`

Paired fences accept `(` and `)`; `[` and `]`; escaped braces `\{` and `\}`;
angle brackets `\langle` and `\rangle`; floors `\lfloor` and `\rfloor`;
ceilings `\lceil` and `\rceil`; the symmetric vertical bars `|` and `\Vert`;
and `.` for an invisible side. Opening sides
accept only opening delimiters, closing sides accept only closing delimiters,
and the two visible shapes need not match. Whitespace and comments may precede
either delimiter.

Fence bodies are normal math expressions, may contain nested fences, and may
take scripts as a complete unit. Fences participate in the nesting limit.
Unsupported or wrongly oriented delimiters return `invalid_fence_delimiter`.
Missing `\right` returns `unclosed_fence` at `\left`; a standalone `\right`
returns `unmatched_right`.

## Spacing commands

| Command | Semantic width |
| --- | ---: |
| `\!` | −3/18 em |
| `\,` | 3/18 em |
| `\:` | 4/18 em |
| `\;` | 5/18 em |
| `\ ` | 6/18 em |
| `\quad` | 18/18 em |
| `\qquad` | 36/18 em |

Spacing commands create semantic spacing nodes and cannot take scripts. Their
signed widths are exact input to normalization and output backends; source
spellings are not retained in the AST.

## AMS matrix environments

`array` requires a non-empty column specification containing `l`, `c`, and `r`,
with an optional single `|` between adjacent columns, as in
`\begin{array}{l|cr}...`. Leading, trailing, and repeated separators are
rejected. Every row must have exactly the declared number of cells. Column
specifications and actual rows share the `max_matrix_columns` bound. Left and
right columns use compiled `columnalign` values; centered columns use MathML's
fixed default behavior. Vertical separators render as a bounded `columnlines`
list containing only compiled `solid` and `none` tokens.

With `profile = .ams`, `\begin{matrix} ... \end{matrix}` parses `&` as a cell
separator and `\\` as a row separator. Cells contain normal expressions and
may be empty. Matrix rows and columns are bounded independently by
`max_matrix_rows` and `max_matrix_columns`. The environment renders as `mtable`
with one `mtr` per row and one `mtd` per cell. The `\begin` and `\end` commands
remain unknown in the default `core` profile.

`pmatrix`, `bmatrix`, `Bmatrix`, `vmatrix`, and `Vmatrix` use the same table
grammar and add compiled parentheses, brackets, braces, single vertical bars,
or double vertical bars around the `mtable`. Environment names are exact and
case-sensitive.

`cases` uses the same bounded row and cell grammar and renders a compiled left
brace followed by the table, with no closing delimiter. It is intended for
piecewise definitions such as
`\begin{cases}x & x > 0 \\ -x & x \le 0\end{cases}`.

`aligned` also uses the bounded table grammar. Its cells alternate fixed
`columnalign="right"` and `columnalign="left"` values so relation markers can
form aligned pairs without admitting source-controlled attributes.

`alignedat` requires a positive alignment-pair count immediately after its
opening environment name, as in `\begin{alignedat}{2}...`. Every row must
contain exactly twice that many cells. The declared and actual column counts
remain bounded by `max_matrix_columns`, and rendering uses the same fixed
alternating alignment as `aligned`.

`split` requires exactly one `&` alignment marker in every row, producing one
fixed right/left column pair. Empty cells are allowed, so continuation rows may
begin with `&`. Rows and columns use the existing matrix bounds; missing or
additional alignment markers return a structural diagnostic.

`smallmatrix` uses the bounded table grammar without compiled delimiters and
normalizes every cell in script style. Delimiters can be added explicitly with
`\left` and `\right` when needed.

`gathered` accepts one expression per row and centers the rows in an
undelimited table. Rows are separated by `\\`; alignment markers are rejected
because the environment has exactly one column.

`multline` also accepts exactly one expression per row and rejects alignment
markers. For two or more rows, it applies fixed left alignment to the first
row, fixed right alignment to the last row, and MathML's centered default to
intermediate rows. A single row remains centered.

## Deferred commands

Unlisted accents, definition commands such as `\def` and
`\newcommand` inside expressions, and macro mutation commands remain
unsupported. They return `unknown_command` until their registry entries and
parser behavior are implemented and documented.

## Caller-provided macro expansion

Macros are registered through `MacroDefinition` and used through
`parseWithMacros`, `renderMathMlWithMacrosAlloc`, or a reusable `MacroSession`.
Names may include or omit the leading backslash. Definitions are exact,
case-sensitive control words and cannot collide with built-in commands.

Replacement templates support `#1` through `#9`, up to the definition's
explicit `argument_count`; `##` emits a literal `#`. Arguments may be brace
groups or single tokens. Outer argument braces are removed during substitution,
and nested macros expand recursively. For example:

```zig
.{ .name = "f", .replacement = "#1f(#2)", .argument_count = 2 }
```

expands both `\f\relax{x}` and `\f\hat\xi`. `\relax` is a built-in no-op, while
the accent commands accept the single-token form needed by the second example.

Macro expansion is opt-in and has no global state. Sessions own immutable
copies of their definitions; expansion counters reset for every expression.
`max_macro_definitions`, `max_macro_expansions`, `max_macro_depth`,
`max_expanded_tokens`, and `max_expanded_bytes` bound independent resources.
Expansion and downstream parse diagnostics are mapped to byte spans in the
caller's original source.

## Separate macro declaration buffers

`parseMacroDeclarationsAlloc` accepts a separate buffer containing comments,
whitespace, and restricted `\newcommand{\name}[N]{replacement}` declarations.
The optional argument count is one digit from zero through nine. Replacement
groups may contain nested groups, escaped braces, and comments.

The successful result owns one source copy plus a definition slice whose names
and replacements borrow from that copy. `MacroDeclarationResult.deinit`
releases both. Malformed UTF-8, syntax, source size, and definition count return
stable `MacroDeclarationDiagnosticCode` values with byte spans; allocation
failures remain Zig errors. Macro names, replacements, duplicates, built-in
collisions, and expansion limits are still validated by `MacroSession.init`.

This API parses configuration data only. It does not recognize Markdown fences,
execute definitions, mutate sessions, or enable `\newcommand` inside a math
expression.

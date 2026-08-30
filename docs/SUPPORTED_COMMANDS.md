# Supported Commands

## Contract

Command names are exact and case-sensitive. The parser accepts only the control
words listed below; an unlisted control word returns `unknown_command`. Registry
entries dispatch either a semantic symbol or a structured parser action.
Aliases map to one semantic symbol before any output backend runs.

The Unicode column records the registry's semantic scalar for future output
backends. MathML rendering is not implemented yet.

## Core symbol commands

| Command | Unicode | Role | Atom class |
| --- | --- | --- | --- |
| `\alpha` | α | identifier | ordinary |
| `\beta` | β | identifier | ordinary |
| `\gamma` | γ | identifier | ordinary |
| `\delta` | δ | identifier | ordinary |
| `\epsilon` | ε | identifier | ordinary |
| `\theta` | θ | identifier | ordinary |
| `\lambda` | λ | identifier | ordinary |
| `\mu` | μ | identifier | ordinary |
| `\pi` | π | identifier | ordinary |
| `\rho` | ρ | identifier | ordinary |
| `\sigma` | σ | identifier | ordinary |
| `\phi` | φ | identifier | ordinary |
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

The `le`/`leq`, `ge`/`geq`, and `ne`/`neq` pairs are aliases. Each pair stores
the same semantic symbol ID in the AST.

## Structured commands

### `\frac{numerator}{denominator}`

`\frac` creates a semantic fraction node whose children are the numerator and
denominator groups. Both arguments must be enclosed in braces. Whitespace and
comments may appear before either group, and empty groups are accepted.

Fractions may nest, and superscripts or subscripts may attach to the complete
fraction. A missing or ungrouped numerator or denominator returns
`missing_argument` at the token found where the required group should begin, or
at the end-of-input point when no token remains.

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

This initial subset is deliberately flat: nested braces return
`unexpected_token`, and embedded control words, control symbols, or row
separators return `unsupported_command`. A missing or ungrouped argument returns
`missing_argument`; a missing closing brace returns `unclosed_group` at the
opening brace. Future MathML rendering will XML-escape all preserved content.

## Deferred commands

Fences, large operators, spacing, accents, arrays, and macro-related commands
remain unsupported. They return `unknown_command` until their registry entries
and parser behavior are implemented and documented.

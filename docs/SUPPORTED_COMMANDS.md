# Supported Commands

## Contract

Command names are exact and case-sensitive. The parser accepts only the
control words listed below; an unlisted control word returns `unknown_command`.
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

## Deferred commands

Fractions, roots, text, fences, large operators, spacing, accents, arrays, and
macro-related commands remain unsupported. They return `unknown_command` until
their registry entries and parser behavior are implemented and documented.

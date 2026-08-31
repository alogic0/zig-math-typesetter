# HTML backend sanitizer contract

The accessible HTML backend emits one fixed composite `<span>` tree followed
by the existing safe Presentation MathML tree. A host must parse the fragment
as markup and enforce this contract; prefix checks and regular expressions over
the complete fragment are not sufficient.

## Visual subtree

Allow only `span`. Allow only `class`, `style`, and `aria-hidden` attributes.
`aria-hidden` is permitted only as the exact value `true` on the direct
`zig-math-html` child. Reject `id`, every `data-*` or `on*` attribute, URLs,
embedded style sheets, SVG, and arbitrary HTML.

Class tokens are compile-time constants exposed as `math.html.classes`, plus
the outer `zig-math-composite` token. Reject unknown class tokens.

The only inline style properties are:

- `width`
- `height`
- `font-size`
- `left`
- `vertical-align`
- `top`

Every value is a canonical signed decimal `em` dimension generated from a
fixed-point integer. The grammar is `-?(0|[1-9][0-9]*)(\.[0-9]{1,6})?em`.
Reject duplicate or unknown properties, empty declarations, keywords,
functions, custom properties, and trailing tokens. Named colors are expressed
only through fixed class tokens and never through source-controlled styles.

Visual glyph text uses the reviewed Unicode ranges compiled into the metric
set. HTML-sensitive characters are entity-escaped. OpenType MATH variants and
assembly parts without distinct Unicode mappings use Plane 15 private-use
scalars derived from their validated font glyph IDs. The generated `font-size`
matches the fixed style and size scale already used for that glyph's layout
metrics. Generated position wrappers place child boxes from their recorded
height, depth, and fixed shifts rather than browser font baseline heuristics.
The visual subtree is hidden from assistive technology; copying and speech use
the adjacent MathML subtree.

## Accessible subtree

Apply the MathML allowlist in `IMPLEMENTATION_PLAN.md`: the fixed `math`,
`mrow`, token, script, fraction, root, over/under, style, and table elements,
with only their documented fixed attributes. The MathML root remains visible
to accessibility APIs but is visually clipped by the packaged stylesheet.

Do not remove the MathML subtree when using the composite convenience API. A
host that deliberately uses `math.html.renderVisual` assumes responsibility
for supplying an equivalent semantic representation.

## Assets

The renderer emits no URL. Hosts serve the packaged stylesheet and matching
font assets under their own asset policy. The stylesheet, metrics, HTML
serializer, and font files must share the package compatibility identifier.

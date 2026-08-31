//! Compile-time supported-command registry.

const std = @import("std");
const Profile = @import("options.zig").Profile;

pub const Symbol = enum {
    alpha,
    beta,
    gamma,
    delta,
    epsilon,
    zeta,
    eta,
    theta,
    iota,
    kappa,
    lambda,
    mu,
    nu,
    xi,
    pi,
    rho,
    sigma,
    tau,
    upsilon,
    phi,
    chi,
    psi,
    omega,
    plus_minus,
    multiplication,
    centered_dot,
    less_than_or_equal,
    greater_than_or_equal,
    not_equal,
    variant_epsilon,
    variant_theta,
    variant_kappa,
    variant_pi,
    variant_phi,
    variant_rho,
    variant_sigma,
    capital_gamma,
    capital_delta,
    capital_theta,
    capital_lambda,
    capital_pi,
    capital_sigma,
    capital_xi,
    capital_upsilon,
    capital_phi,
    capital_psi,
    capital_omega,
    left_arrow,
    right_arrow,
    left_right_arrow,
    double_left_arrow,
    double_right_arrow,
    double_left_right_arrow,
    maps_to,
    element_of,
    not_element_of,
    contains,
    subset,
    subset_or_equal,
    superset,
    superset_or_equal,
    set_union,
    intersection,
    empty_set,
    approximately_equal,
    equivalent,
    similar,
    proportional_to,
    division,
    asterisk_operator,
    circled_plus,
    circled_times,
    logical_and,
    logical_or,
    infinity,
    partial_derivative,
    nabla,
    summation,
    product,
    coproduct,
    integral,
    left_angle,
    right_angle,
    left_floor,
    right_floor,
    left_ceiling,
    right_ceiling,
    double_vertical,
    universal_quantifier,
    existential_quantifier,
    not_exists,
    logical_not,
    top,
    bottom,
    proves,
    models,
    therefore,
    because,
    much_less_than,
    much_greater_than,
    precedes,
    precedes_or_equal,
    succeeds,
    succeeds_or_equal,
    congruent,
    asymptotically_equal,
    divides,
    does_not_divide,
    parallel,
    perpendicular,
    double_integral,
    triple_integral,
    contour_integral,
    big_union,
    big_intersection,
    big_logical_or,
    big_logical_and,
    big_circled_plus,
    big_circled_times,
    up_arrow,
    down_arrow,
    up_down_arrow,
    double_up_arrow,
    double_down_arrow,
    double_up_down_arrow,
    north_east_arrow,
    south_east_arrow,
    south_west_arrow,
    north_west_arrow,
    hook_left_arrow,
    hook_right_arrow,
    minus_plus,
    composition,
    bullet_operator,
    star_operator,
    diamond_operator,
    multiset_union,
    square_intersection,
    square_union,
    triangle_left,
    triangle_right,
    aleph,
    h_bar,
    script_ell,
    real_part,
    imaginary_part,
    low_dots,
    centered_dots,
    vertical_dots,
    diagonal_dots,
};

pub const Role = enum {
    identifier,
    operator,
};

pub const AtomClass = enum {
    ordinary,
    binary,
    relation,
    large_operator,
};

pub const LimitBehavior = enum {
    scripts,
    display_limits,
};

pub const LimitModifier = enum {
    limits,
    no_limits,
};

pub const Accent = enum {
    hat,
    vector,
    bar,
    tilde,
    dot,
    double_dot,
    triple_dot,
    quadruple_dot,
    acute,
    grave,
    check,
    breve,
    math_ring,
    wide_hat,
    wide_tilde,
    over_right_arrow,
    over_left_arrow,
    over_left_right_arrow,
    over_left_harpoon,
    over_right_harpoon,
};

/// A scoped mathematical alphabet selection. Rendering backends decide how to
/// express these semantic variants without exposing arbitrary style input.
pub const MathAlphabet = enum {
    roman,
    bold,
    italic,
    sans_serif,
    monospace,
    double_struck,
    script,
    fraktur,
};

pub const FractionKind = enum {
    standard,
    display,
    text,
    binomial,
};

pub const MathStyle = enum {
    display,
    text,
    script,
    script_script,
};

pub const MathSize = enum {
    tiny,
    script,
    footnote,
    small,
    normal,
    large,
    large_2,
    large_3,
    huge,
    huge_2,

    pub fn mathMlValue(size: MathSize) []const u8 {
        return switch (size) {
            .tiny => "0.5em",
            .script => "0.7em",
            .footnote => "0.8em",
            .small => "0.85em",
            .normal => "1em",
            .large => "1.2em",
            .large_2 => "1.44em",
            .large_3 => "1.73em",
            .huge => "2.07em",
            .huge_2 => "2.49em",
        };
    }
};

pub const MathColor = enum {
    black,
    white,
    red,
    green,
    blue,
    cyan,
    magenta,
    yellow,
    gray,
    orange,
    purple,
    brown,

    pub fn mathMlValue(color: MathColor) []const u8 {
        return @tagName(color);
    }
};

pub fn lookupMathColor(name: []const u8) ?MathColor {
    inline for (std.enums.values(MathColor)) |color| {
        if (std.mem.eql(u8, name, @tagName(color))) return color;
    }
    if (std.mem.eql(u8, name, "grey")) return .gray;
    return null;
}

pub const AccentInfo = struct {
    scalar: u21,
    wide: bool = false,
};

pub const NamedOperator = enum {
    sin,
    cos,
    tan,
    cot,
    sec,
    csc,
    arcsin,
    arccos,
    arctan,
    sinh,
    cosh,
    tanh,
    coth,
    log,
    ln,
    exp,
    lim,
    limsup,
    liminf,
    min,
    max,
    sup,
    inf,
    det,
    gcd,
    deg,
    dim,
    ker,
    probability,
};

pub const NamedOperatorInfo = struct {
    text: []const u8,
    limit_behavior: LimitBehavior = .scripts,
};

/// Explicit spacing measured in eighteenth-em units.
pub const Spacing = enum {
    negative_thin,
    thin,
    medium,
    thick,
    interword,
    quad,
    double_quad,

    pub fn units(spacing: Spacing) i8 {
        return switch (spacing) {
            .negative_thin => -3,
            .thin => 3,
            .medium => 4,
            .thick => 5,
            .interword => 6,
            .quad => 18,
            .double_quad => 36,
        };
    }
};

pub const SymbolInfo = struct {
    scalar: u21,
    role: Role,
    atom_class: AtomClass,
    limit_behavior: LimitBehavior = .scripts,
};

pub const Action = union(enum) {
    symbol: Symbol,
    named_operator: NamedOperator,
    accent: Accent,
    math_alphabet: MathAlphabet,
    math_style: MathStyle,
    math_size: MathSize,
    math_color,
    limit_modifier: LimitModifier,
    fraction: FractionKind,
    square_root,
    text,
    operator_name,
    math_operator,
    parenthesized_modulo,
    substack,
    overline,
    underline,
    overbrace,
    underbrace,
    overset,
    underset,
    left_fence,
    right_fence,
    begin_environment,
    end_environment,
    relax,
    spacing: Spacing,
};

pub const Entry = struct {
    /// ASCII command spelling without the leading backslash.
    name: []const u8,
    action: Action,
    required_profile: Profile = .core,
};

/// One metadata record per semantic symbol, in `Symbol` declaration order.
pub const symbol_infos = [_]SymbolInfo{
    symbolInfo('α', .identifier, .ordinary),
    symbolInfo('β', .identifier, .ordinary),
    symbolInfo('γ', .identifier, .ordinary),
    symbolInfo('δ', .identifier, .ordinary),
    symbolInfo('ε', .identifier, .ordinary),
    symbolInfo('ζ', .identifier, .ordinary),
    symbolInfo('η', .identifier, .ordinary),
    symbolInfo('θ', .identifier, .ordinary),
    symbolInfo('ι', .identifier, .ordinary),
    symbolInfo('κ', .identifier, .ordinary),
    symbolInfo('λ', .identifier, .ordinary),
    symbolInfo('μ', .identifier, .ordinary),
    symbolInfo('ν', .identifier, .ordinary),
    symbolInfo('ξ', .identifier, .ordinary),
    symbolInfo('π', .identifier, .ordinary),
    symbolInfo('ρ', .identifier, .ordinary),
    symbolInfo('σ', .identifier, .ordinary),
    symbolInfo('τ', .identifier, .ordinary),
    symbolInfo('υ', .identifier, .ordinary),
    symbolInfo('φ', .identifier, .ordinary),
    symbolInfo('χ', .identifier, .ordinary),
    symbolInfo('ψ', .identifier, .ordinary),
    symbolInfo('ω', .identifier, .ordinary),
    symbolInfo('±', .operator, .binary),
    symbolInfo('×', .operator, .binary),
    symbolInfo('⋅', .operator, .binary),
    symbolInfo('≤', .operator, .relation),
    symbolInfo('≥', .operator, .relation),
    symbolInfo('≠', .operator, .relation),
    symbolInfo('ϵ', .identifier, .ordinary),
    symbolInfo('ϑ', .identifier, .ordinary),
    symbolInfo('ϰ', .identifier, .ordinary),
    symbolInfo('ϖ', .identifier, .ordinary),
    symbolInfo('ϕ', .identifier, .ordinary),
    symbolInfo('ϱ', .identifier, .ordinary),
    symbolInfo('ς', .identifier, .ordinary),
    symbolInfo('Γ', .identifier, .ordinary),
    symbolInfo('Δ', .identifier, .ordinary),
    symbolInfo('Θ', .identifier, .ordinary),
    symbolInfo('Λ', .identifier, .ordinary),
    symbolInfo('Π', .identifier, .ordinary),
    symbolInfo('Σ', .identifier, .ordinary),
    symbolInfo('Ξ', .identifier, .ordinary),
    symbolInfo('Υ', .identifier, .ordinary),
    symbolInfo('Φ', .identifier, .ordinary),
    symbolInfo('Ψ', .identifier, .ordinary),
    symbolInfo('Ω', .identifier, .ordinary),
    symbolInfo('←', .operator, .relation),
    symbolInfo('→', .operator, .relation),
    symbolInfo('↔', .operator, .relation),
    symbolInfo('⇐', .operator, .relation),
    symbolInfo('⇒', .operator, .relation),
    symbolInfo('⇔', .operator, .relation),
    symbolInfo('↦', .operator, .relation),
    symbolInfo('∈', .operator, .relation),
    symbolInfo('∉', .operator, .relation),
    symbolInfo('∋', .operator, .relation),
    symbolInfo('⊂', .operator, .relation),
    symbolInfo('⊆', .operator, .relation),
    symbolInfo('⊃', .operator, .relation),
    symbolInfo('⊇', .operator, .relation),
    symbolInfo('∪', .operator, .binary),
    symbolInfo('∩', .operator, .binary),
    symbolInfo('∅', .identifier, .ordinary),
    symbolInfo('≈', .operator, .relation),
    symbolInfo('≡', .operator, .relation),
    symbolInfo('∼', .operator, .relation),
    symbolInfo('∝', .operator, .relation),
    symbolInfo('÷', .operator, .binary),
    symbolInfo('∗', .operator, .binary),
    symbolInfo('⊕', .operator, .binary),
    symbolInfo('⊗', .operator, .binary),
    symbolInfo('∧', .operator, .binary),
    symbolInfo('∨', .operator, .binary),
    symbolInfo('∞', .identifier, .ordinary),
    symbolInfo('∂', .identifier, .ordinary),
    symbolInfo('∇', .identifier, .ordinary),
    largeOperatorInfo('∑', .display_limits),
    largeOperatorInfo('∏', .display_limits),
    largeOperatorInfo('∐', .display_limits),
    largeOperatorInfo('∫', .scripts),
    symbolInfo('⟨', .operator, .ordinary),
    symbolInfo('⟩', .operator, .ordinary),
    symbolInfo('⌊', .operator, .ordinary),
    symbolInfo('⌋', .operator, .ordinary),
    symbolInfo('⌈', .operator, .ordinary),
    symbolInfo('⌉', .operator, .ordinary),
    symbolInfo('‖', .operator, .ordinary),
    symbolInfo('∀', .operator, .ordinary),
    symbolInfo('∃', .operator, .ordinary),
    symbolInfo('∄', .operator, .ordinary),
    symbolInfo('¬', .operator, .ordinary),
    symbolInfo('⊤', .operator, .ordinary),
    symbolInfo('⊥', .operator, .ordinary),
    symbolInfo('⊢', .operator, .relation),
    symbolInfo('⊨', .operator, .relation),
    symbolInfo('∴', .operator, .relation),
    symbolInfo('∵', .operator, .relation),
    symbolInfo('≪', .operator, .relation),
    symbolInfo('≫', .operator, .relation),
    symbolInfo('≺', .operator, .relation),
    symbolInfo('≼', .operator, .relation),
    symbolInfo('≻', .operator, .relation),
    symbolInfo('≽', .operator, .relation),
    symbolInfo('≅', .operator, .relation),
    symbolInfo('≃', .operator, .relation),
    symbolInfo('∣', .operator, .relation),
    symbolInfo('∤', .operator, .relation),
    symbolInfo('∥', .operator, .relation),
    symbolInfo('⟂', .operator, .relation),
    largeOperatorInfo('∬', .scripts),
    largeOperatorInfo('∭', .scripts),
    largeOperatorInfo('∮', .scripts),
    largeOperatorInfo('⋃', .display_limits),
    largeOperatorInfo('⋂', .display_limits),
    largeOperatorInfo('⋁', .display_limits),
    largeOperatorInfo('⋀', .display_limits),
    largeOperatorInfo('⨁', .display_limits),
    largeOperatorInfo('⨂', .display_limits),
    symbolInfo('↑', .operator, .relation),
    symbolInfo('↓', .operator, .relation),
    symbolInfo('↕', .operator, .relation),
    symbolInfo('⇑', .operator, .relation),
    symbolInfo('⇓', .operator, .relation),
    symbolInfo('⇕', .operator, .relation),
    symbolInfo('↗', .operator, .relation),
    symbolInfo('↘', .operator, .relation),
    symbolInfo('↙', .operator, .relation),
    symbolInfo('↖', .operator, .relation),
    symbolInfo('↩', .operator, .relation),
    symbolInfo('↪', .operator, .relation),
    symbolInfo('∓', .operator, .binary),
    symbolInfo('∘', .operator, .binary),
    symbolInfo('∙', .operator, .binary),
    symbolInfo('⋆', .operator, .binary),
    symbolInfo('⋄', .operator, .binary),
    symbolInfo('⊎', .operator, .binary),
    symbolInfo('⊓', .operator, .binary),
    symbolInfo('⊔', .operator, .binary),
    symbolInfo('◁', .operator, .binary),
    symbolInfo('▷', .operator, .binary),
    symbolInfo('ℵ', .identifier, .ordinary),
    symbolInfo('ℏ', .identifier, .ordinary),
    symbolInfo('ℓ', .identifier, .ordinary),
    symbolInfo('ℜ', .identifier, .ordinary),
    symbolInfo('ℑ', .identifier, .ordinary),
    symbolInfo('…', .operator, .ordinary),
    symbolInfo('⋯', .operator, .ordinary),
    symbolInfo('⋮', .operator, .ordinary),
    symbolInfo('⋱', .operator, .ordinary),
};

pub const accent_infos = [_]AccentInfo{
    .{ .scalar = '^' },
    .{ .scalar = '→' },
    .{ .scalar = '¯' },
    .{ .scalar = '~' },
    .{ .scalar = '˙' },
    .{ .scalar = '¨' },
    .{ .scalar = '⃛' },
    .{ .scalar = '⃜' },
    .{ .scalar = '´' },
    .{ .scalar = '`' },
    .{ .scalar = 'ˇ' },
    .{ .scalar = '˘' },
    .{ .scalar = '˚' },
    .{ .scalar = '^', .wide = true },
    .{ .scalar = '~', .wide = true },
    .{ .scalar = '→', .wide = true },
    .{ .scalar = '←', .wide = true },
    .{ .scalar = '↔', .wide = true },
    .{ .scalar = '↼', .wide = true },
    .{ .scalar = '⇀', .wide = true },
};

pub const named_operator_infos = [_]NamedOperatorInfo{
    namedOperatorInfo("sin", .scripts),
    namedOperatorInfo("cos", .scripts),
    namedOperatorInfo("tan", .scripts),
    namedOperatorInfo("cot", .scripts),
    namedOperatorInfo("sec", .scripts),
    namedOperatorInfo("csc", .scripts),
    namedOperatorInfo("arcsin", .scripts),
    namedOperatorInfo("arccos", .scripts),
    namedOperatorInfo("arctan", .scripts),
    namedOperatorInfo("sinh", .scripts),
    namedOperatorInfo("cosh", .scripts),
    namedOperatorInfo("tanh", .scripts),
    namedOperatorInfo("coth", .scripts),
    namedOperatorInfo("log", .scripts),
    namedOperatorInfo("ln", .scripts),
    namedOperatorInfo("exp", .scripts),
    namedOperatorInfo("lim", .display_limits),
    namedOperatorInfo("lim sup", .display_limits),
    namedOperatorInfo("lim inf", .display_limits),
    namedOperatorInfo("min", .display_limits),
    namedOperatorInfo("max", .display_limits),
    namedOperatorInfo("sup", .display_limits),
    namedOperatorInfo("inf", .display_limits),
    namedOperatorInfo("det", .scripts),
    namedOperatorInfo("gcd", .scripts),
    namedOperatorInfo("deg", .scripts),
    namedOperatorInfo("dim", .scripts),
    namedOperatorInfo("ker", .scripts),
    namedOperatorInfo("Pr", .scripts),
};

/// The authoritative initial command set. Aliases are separate entries that
/// resolve to the same semantic action.
pub const entries = [_]Entry{
    symbolCommand("alpha", .alpha),
    symbolCommand("beta", .beta),
    symbolCommand("gamma", .gamma),
    symbolCommand("delta", .delta),
    symbolCommand("epsilon", .epsilon),
    symbolCommand("zeta", .zeta),
    symbolCommand("eta", .eta),
    symbolCommand("theta", .theta),
    symbolCommand("iota", .iota),
    symbolCommand("kappa", .kappa),
    symbolCommand("lambda", .lambda),
    symbolCommand("mu", .mu),
    symbolCommand("nu", .nu),
    symbolCommand("xi", .xi),
    symbolCommand("pi", .pi),
    symbolCommand("rho", .rho),
    symbolCommand("sigma", .sigma),
    symbolCommand("tau", .tau),
    symbolCommand("upsilon", .upsilon),
    symbolCommand("phi", .phi),
    symbolCommand("chi", .chi),
    symbolCommand("psi", .psi),
    symbolCommand("omega", .omega),
    symbolCommand("pm", .plus_minus),
    symbolCommand("times", .multiplication),
    symbolCommand("cdot", .centered_dot),
    symbolCommand("le", .less_than_or_equal),
    symbolCommand("leq", .less_than_or_equal),
    symbolCommand("ge", .greater_than_or_equal),
    symbolCommand("geq", .greater_than_or_equal),
    symbolCommand("ne", .not_equal),
    symbolCommand("neq", .not_equal),
    symbolCommand("varepsilon", .variant_epsilon),
    symbolCommand("vartheta", .variant_theta),
    symbolCommand("varkappa", .variant_kappa),
    symbolCommand("varpi", .variant_pi),
    symbolCommand("varphi", .variant_phi),
    symbolCommand("varrho", .variant_rho),
    symbolCommand("varsigma", .variant_sigma),
    symbolCommand("Gamma", .capital_gamma),
    symbolCommand("Delta", .capital_delta),
    symbolCommand("Theta", .capital_theta),
    symbolCommand("Lambda", .capital_lambda),
    symbolCommand("Pi", .capital_pi),
    symbolCommand("Sigma", .capital_sigma),
    symbolCommand("Xi", .capital_xi),
    symbolCommand("Upsilon", .capital_upsilon),
    symbolCommand("Phi", .capital_phi),
    symbolCommand("Psi", .capital_psi),
    symbolCommand("Omega", .capital_omega),
    symbolCommand("leftarrow", .left_arrow),
    symbolCommand("gets", .left_arrow),
    symbolCommand("rightarrow", .right_arrow),
    symbolCommand("to", .right_arrow),
    symbolCommand("leftrightarrow", .left_right_arrow),
    symbolCommand("Leftarrow", .double_left_arrow),
    symbolCommand("Rightarrow", .double_right_arrow),
    symbolCommand("Leftrightarrow", .double_left_right_arrow),
    symbolCommand("mapsto", .maps_to),
    symbolCommand("in", .element_of),
    symbolCommand("notin", .not_element_of),
    symbolCommand("ni", .contains),
    symbolCommand("subset", .subset),
    symbolCommand("subseteq", .subset_or_equal),
    symbolCommand("supset", .superset),
    symbolCommand("supseteq", .superset_or_equal),
    symbolCommand("cup", .set_union),
    symbolCommand("cap", .intersection),
    symbolCommand("emptyset", .empty_set),
    symbolCommand("approx", .approximately_equal),
    symbolCommand("equiv", .equivalent),
    symbolCommand("sim", .similar),
    symbolCommand("propto", .proportional_to),
    symbolCommand("div", .division),
    symbolCommand("ast", .asterisk_operator),
    symbolCommand("oplus", .circled_plus),
    symbolCommand("otimes", .circled_times),
    symbolCommand("wedge", .logical_and),
    symbolCommand("land", .logical_and),
    symbolCommand("vee", .logical_or),
    symbolCommand("lor", .logical_or),
    symbolCommand("infty", .infinity),
    symbolCommand("partial", .partial_derivative),
    symbolCommand("nabla", .nabla),
    symbolCommand("sum", .summation),
    symbolCommand("prod", .product),
    symbolCommand("coprod", .coproduct),
    symbolCommand("int", .integral),
    symbolCommand("langle", .left_angle),
    symbolCommand("rangle", .right_angle),
    symbolCommand("lfloor", .left_floor),
    symbolCommand("rfloor", .right_floor),
    symbolCommand("lceil", .left_ceiling),
    symbolCommand("rceil", .right_ceiling),
    symbolCommand("Vert", .double_vertical),
    symbolCommand("forall", .universal_quantifier),
    symbolCommand("exists", .existential_quantifier),
    symbolCommand("nexists", .not_exists),
    symbolCommand("neg", .logical_not),
    symbolCommand("lnot", .logical_not),
    symbolCommand("top", .top),
    symbolCommand("bot", .bottom),
    symbolCommand("vdash", .proves),
    symbolCommand("models", .models),
    symbolCommand("therefore", .therefore),
    symbolCommand("because", .because),
    symbolCommand("implies", .double_right_arrow),
    symbolCommand("iff", .double_left_right_arrow),
    symbolCommand("ll", .much_less_than),
    symbolCommand("gg", .much_greater_than),
    symbolCommand("prec", .precedes),
    symbolCommand("preceq", .precedes_or_equal),
    symbolCommand("succ", .succeeds),
    symbolCommand("succeq", .succeeds_or_equal),
    symbolCommand("cong", .congruent),
    symbolCommand("simeq", .asymptotically_equal),
    symbolCommand("mid", .divides),
    symbolCommand("nmid", .does_not_divide),
    symbolCommand("parallel", .parallel),
    symbolCommand("perp", .perpendicular),
    symbolCommand("iint", .double_integral),
    symbolCommand("iiint", .triple_integral),
    symbolCommand("oint", .contour_integral),
    symbolCommand("bigcup", .big_union),
    symbolCommand("bigcap", .big_intersection),
    symbolCommand("bigvee", .big_logical_or),
    symbolCommand("bigwedge", .big_logical_and),
    symbolCommand("bigoplus", .big_circled_plus),
    symbolCommand("bigotimes", .big_circled_times),
    symbolCommand("uparrow", .up_arrow),
    symbolCommand("downarrow", .down_arrow),
    symbolCommand("updownarrow", .up_down_arrow),
    symbolCommand("Uparrow", .double_up_arrow),
    symbolCommand("Downarrow", .double_down_arrow),
    symbolCommand("Updownarrow", .double_up_down_arrow),
    symbolCommand("nearrow", .north_east_arrow),
    symbolCommand("searrow", .south_east_arrow),
    symbolCommand("swarrow", .south_west_arrow),
    symbolCommand("nwarrow", .north_west_arrow),
    symbolCommand("hookleftarrow", .hook_left_arrow),
    symbolCommand("hookrightarrow", .hook_right_arrow),
    symbolCommand("mp", .minus_plus),
    symbolCommand("circ", .composition),
    symbolCommand("bullet", .bullet_operator),
    symbolCommand("star", .star_operator),
    symbolCommand("diamond", .diamond_operator),
    symbolCommand("uplus", .multiset_union),
    symbolCommand("sqcap", .square_intersection),
    symbolCommand("sqcup", .square_union),
    symbolCommand("triangleleft", .triangle_left),
    symbolCommand("triangleright", .triangle_right),
    symbolCommand("aleph", .aleph),
    symbolCommand("hbar", .h_bar),
    symbolCommand("ell", .script_ell),
    symbolCommand("Re", .real_part),
    symbolCommand("Im", .imaginary_part),
    symbolCommand("ldots", .low_dots),
    symbolCommand("cdots", .centered_dots),
    symbolCommand("vdots", .vertical_dots),
    symbolCommand("ddots", .diagonal_dots),
    namedOperatorCommand("sin", .sin),
    namedOperatorCommand("cos", .cos),
    namedOperatorCommand("tan", .tan),
    namedOperatorCommand("cot", .cot),
    namedOperatorCommand("sec", .sec),
    namedOperatorCommand("csc", .csc),
    namedOperatorCommand("arcsin", .arcsin),
    namedOperatorCommand("arccos", .arccos),
    namedOperatorCommand("arctan", .arctan),
    namedOperatorCommand("sinh", .sinh),
    namedOperatorCommand("cosh", .cosh),
    namedOperatorCommand("tanh", .tanh),
    namedOperatorCommand("coth", .coth),
    namedOperatorCommand("log", .log),
    namedOperatorCommand("ln", .ln),
    namedOperatorCommand("exp", .exp),
    namedOperatorCommand("lim", .lim),
    namedOperatorCommand("limsup", .limsup),
    namedOperatorCommand("liminf", .liminf),
    namedOperatorCommand("min", .min),
    namedOperatorCommand("max", .max),
    namedOperatorCommand("sup", .sup),
    namedOperatorCommand("inf", .inf),
    namedOperatorCommand("det", .det),
    namedOperatorCommand("gcd", .gcd),
    namedOperatorCommand("deg", .deg),
    namedOperatorCommand("dim", .dim),
    namedOperatorCommand("ker", .ker),
    namedOperatorCommand("Pr", .probability),
    .{ .name = "frac", .action = .{ .fraction = .standard } },
    .{ .name = "dfrac", .action = .{ .fraction = .display } },
    .{ .name = "tfrac", .action = .{ .fraction = .text } },
    .{ .name = "binom", .action = .{ .fraction = .binomial } },
    .{ .name = "sqrt", .action = .square_root },
    .{ .name = "text", .action = .text },
    .{ .name = "operatorname", .action = .operator_name },
    .{ .name = "mathop", .action = .math_operator },
    .{ .name = "pmod", .action = .parenthesized_modulo },
    .{ .name = "substack", .action = .substack },
    .{ .name = "mathrm", .action = .{ .math_alphabet = .roman } },
    .{ .name = "mathbf", .action = .{ .math_alphabet = .bold } },
    .{ .name = "mathit", .action = .{ .math_alphabet = .italic } },
    .{ .name = "mathsf", .action = .{ .math_alphabet = .sans_serif } },
    .{ .name = "mathtt", .action = .{ .math_alphabet = .monospace } },
    .{ .name = "mathbb", .action = .{ .math_alphabet = .double_struck } },
    .{ .name = "mathcal", .action = .{ .math_alphabet = .script } },
    .{ .name = "mathfrak", .action = .{ .math_alphabet = .fraktur } },
    .{ .name = "displaystyle", .action = .{ .math_style = .display } },
    .{ .name = "textstyle", .action = .{ .math_style = .text } },
    .{ .name = "scriptstyle", .action = .{ .math_style = .script } },
    .{ .name = "scriptscriptstyle", .action = .{ .math_style = .script_script } },
    .{ .name = "tiny", .action = .{ .math_size = .tiny } },
    .{ .name = "scriptsize", .action = .{ .math_size = .script } },
    .{ .name = "footnotesize", .action = .{ .math_size = .footnote } },
    .{ .name = "small", .action = .{ .math_size = .small } },
    .{ .name = "normalsize", .action = .{ .math_size = .normal } },
    .{ .name = "large", .action = .{ .math_size = .large } },
    .{ .name = "Large", .action = .{ .math_size = .large_2 } },
    .{ .name = "LARGE", .action = .{ .math_size = .large_3 } },
    .{ .name = "huge", .action = .{ .math_size = .huge } },
    .{ .name = "Huge", .action = .{ .math_size = .huge_2 } },
    .{ .name = "color", .action = .math_color },
    .{ .name = "textcolor", .action = .math_color },
    .{ .name = "limits", .action = .{ .limit_modifier = .limits } },
    .{ .name = "nolimits", .action = .{ .limit_modifier = .no_limits } },
    .{ .name = "overline", .action = .overline },
    .{ .name = "underline", .action = .underline },
    .{ .name = "overbrace", .action = .overbrace },
    .{ .name = "underbrace", .action = .underbrace },
    .{ .name = "hat", .action = .{ .accent = .hat } },
    .{ .name = "vec", .action = .{ .accent = .vector } },
    .{ .name = "bar", .action = .{ .accent = .bar } },
    .{ .name = "tilde", .action = .{ .accent = .tilde } },
    .{ .name = "dot", .action = .{ .accent = .dot } },
    .{ .name = "ddot", .action = .{ .accent = .double_dot } },
    .{ .name = "dddot", .action = .{ .accent = .triple_dot } },
    .{ .name = "ddddot", .action = .{ .accent = .quadruple_dot } },
    .{ .name = "acute", .action = .{ .accent = .acute } },
    .{ .name = "grave", .action = .{ .accent = .grave } },
    .{ .name = "check", .action = .{ .accent = .check } },
    .{ .name = "breve", .action = .{ .accent = .breve } },
    .{ .name = "mathring", .action = .{ .accent = .math_ring } },
    .{ .name = "widehat", .action = .{ .accent = .wide_hat } },
    .{ .name = "widetilde", .action = .{ .accent = .wide_tilde } },
    .{ .name = "overrightarrow", .action = .{ .accent = .over_right_arrow } },
    .{ .name = "overleftarrow", .action = .{ .accent = .over_left_arrow } },
    .{ .name = "overleftrightarrow", .action = .{ .accent = .over_left_right_arrow } },
    .{ .name = "overleftharpoon", .action = .{ .accent = .over_left_harpoon } },
    .{ .name = "overrightharpoon", .action = .{ .accent = .over_right_harpoon } },
    .{ .name = "overset", .action = .overset },
    .{ .name = "underset", .action = .underset },
    .{ .name = "left", .action = .left_fence },
    .{ .name = "right", .action = .right_fence },
    .{ .name = "begin", .action = .begin_environment, .required_profile = .ams },
    .{ .name = "end", .action = .end_environment, .required_profile = .ams },
    .{ .name = "relax", .action = .relax },
    .{ .name = ",", .action = .{ .spacing = .thin } },
    .{ .name = ":", .action = .{ .spacing = .medium } },
    .{ .name = ";", .action = .{ .spacing = .thick } },
    .{ .name = "!", .action = .{ .spacing = .negative_thin } },
    .{ .name = " ", .action = .{ .spacing = .interword } },
    .{ .name = "quad", .action = .{ .spacing = .quad } },
    .{ .name = "qquad", .action = .{ .spacing = .double_quad } },
};

pub fn lookup(name: []const u8) ?*const Entry {
    for (&entries) |*entry| {
        if (std.mem.eql(u8, name, entry.name)) return entry;
    }
    return null;
}

pub fn lookupSymbol(symbol: Symbol) *const SymbolInfo {
    return &symbol_infos[@backingInt(symbol)];
}

pub fn lookupAccent(accent: Accent) *const AccentInfo {
    return &accent_infos[@backingInt(accent)];
}

pub fn lookupNamedOperator(operator: NamedOperator) *const NamedOperatorInfo {
    return &named_operator_infos[@backingInt(operator)];
}

fn symbolInfo(scalar: u21, role: Role, atom_class: AtomClass) SymbolInfo {
    return .{ .scalar = scalar, .role = role, .atom_class = atom_class };
}

fn largeOperatorInfo(scalar: u21, limit_behavior: LimitBehavior) SymbolInfo {
    return .{
        .scalar = scalar,
        .role = .operator,
        .atom_class = .large_operator,
        .limit_behavior = limit_behavior,
    };
}

fn namedOperatorInfo(text: []const u8, limit_behavior: LimitBehavior) NamedOperatorInfo {
    return .{ .text = text, .limit_behavior = limit_behavior };
}

fn symbolCommand(name: []const u8, semantic_symbol: Symbol) Entry {
    return .{ .name = name, .action = .{ .symbol = semantic_symbol } };
}

fn namedOperatorCommand(name: []const u8, operator: NamedOperator) Entry {
    return .{ .name = name, .action = .{ .named_operator = operator } };
}

fn actionSymbol(action: Action) ?Symbol {
    return switch (action) {
        .symbol => |semantic_symbol| semantic_symbol,
        .named_operator, .accent, .math_alphabet, .math_style, .math_size, .math_color, .limit_modifier, .fraction, .square_root, .text, .operator_name, .math_operator, .parenthesized_modulo, .substack, .overline, .underline, .overbrace, .underbrace, .overset, .underset, .left_fence, .right_fence, .begin_environment, .end_environment, .relax, .spacing => null,
    };
}

test "registry resolves symbols, aliases, and structured actions" {
    const alpha_symbol = actionSymbol(lookup("alpha").?.action).?;
    try std.testing.expectEqual(Symbol.alpha, alpha_symbol);
    const alpha = lookupSymbol(alpha_symbol);
    try std.testing.expectEqual(@as(u21, 'α'), alpha.scalar);
    try std.testing.expectEqual(Role.identifier, alpha.role);
    try std.testing.expectEqual(AtomClass.ordinary, alpha.atom_class);

    try std.testing.expectEqual(
        Symbol.less_than_or_equal,
        actionSymbol(lookup("le").?.action).?,
    );
    try std.testing.expectEqual(
        Symbol.less_than_or_equal,
        actionSymbol(lookup("leq").?.action).?,
    );
    try std.testing.expectEqual(Symbol.left_arrow, actionSymbol(lookup("gets").?.action).?);
    try std.testing.expectEqual(Symbol.right_arrow, actionSymbol(lookup("to").?.action).?);
    try std.testing.expectEqual(Symbol.logical_and, actionSymbol(lookup("land").?.action).?);
    try std.testing.expectEqual(Symbol.logical_or, actionSymbol(lookup("lor").?.action).?);
    try std.testing.expectEqual(Symbol.xi, actionSymbol(lookup("xi").?.action).?);
    try std.testing.expectEqual(Symbol.variant_pi, actionSymbol(lookup("varpi").?.action).?);
    try std.testing.expectEqual(
        std.meta.Tag(Action).fraction,
        std.meta.activeTag(lookup("frac").?.action),
    );
    try std.testing.expectEqual(
        std.meta.Tag(Action).square_root,
        std.meta.activeTag(lookup("sqrt").?.action),
    );
    try std.testing.expectEqual(
        std.meta.Tag(Action).text,
        std.meta.activeTag(lookup("text").?.action),
    );
    try std.testing.expectEqual(
        std.meta.Tag(Action).math_operator,
        std.meta.activeTag(lookup("mathop").?.action),
    );
    try std.testing.expectEqual(
        std.meta.Tag(Action).overset,
        std.meta.activeTag(lookup("overset").?.action),
    );
    try std.testing.expectEqual(
        MathAlphabet.double_struck,
        switch (lookup("mathbb").?.action) {
            .math_alphabet => |value| value,
            else => return error.ExpectedMathAlphabet,
        },
    );
    try std.testing.expectEqual(
        MathAlphabet.fraktur,
        switch (lookup("mathfrak").?.action) {
            .math_alphabet => |value| value,
            else => return error.ExpectedMathAlphabet,
        },
    );
    try std.testing.expectEqual(
        LimitModifier.limits,
        switch (lookup("limits").?.action) {
            .limit_modifier => |value| value,
            else => return error.ExpectedLimitModifier,
        },
    );
    try std.testing.expectEqual(
        NamedOperator.lim,
        switch (lookup("lim").?.action) {
            .named_operator => |value| value,
            else => return error.ExpectedNamedOperator,
        },
    );
    try std.testing.expectEqual(
        Accent.vector,
        switch (lookup("vec").?.action) {
            .accent => |value| value,
            else => return error.ExpectedAccent,
        },
    );
    try std.testing.expectEqual(@as(?*const Entry, null), lookup("Alpha"));
    try std.testing.expectEqual(@as(?*const Entry, null), lookup("unknown"));
}

test "registry names and symbol metadata are complete" {
    try std.testing.expectEqual(@as(usize, 263), entries.len);
    for (entries, 0..) |entry, index| {
        try std.testing.expect(entry.name.len > 0);
        const control_word = std.ascii.isAlphabetic(entry.name[0]);
        if (control_word) {
            for (entry.name) |byte| try std.testing.expect(std.ascii.isAlphabetic(byte));
        } else {
            try std.testing.expectEqual(@as(usize, 1), entry.name.len);
        }
        for (entries[index + 1 ..]) |other| {
            try std.testing.expect(!std.mem.eql(u8, entry.name, other.name));
        }
        if (actionSymbol(entry.action)) |semantic_symbol| _ = lookupSymbol(semantic_symbol);
    }

    try std.testing.expectEqual(Profile.ams, lookup("begin").?.required_profile);
    try std.testing.expectEqual(Profile.ams, lookup("end").?.required_profile);

    const symbols = std.enums.values(Symbol);
    try std.testing.expectEqual(symbols.len, symbol_infos.len);
    for (symbols) |semantic_symbol| {
        var scalar_bytes: [4]u8 = undefined;
        _ = try std.unicode.utf8Encode(lookupSymbol(semantic_symbol).scalar, &scalar_bytes);
    }

    const accents = std.enums.values(Accent);
    try std.testing.expectEqual(accents.len, accent_infos.len);
    for (accents) |accent| {
        var scalar_bytes: [4]u8 = undefined;
        _ = try std.unicode.utf8Encode(lookupAccent(accent).scalar, &scalar_bytes);
    }

    const operators = std.enums.values(NamedOperator);
    try std.testing.expectEqual(operators.len, named_operator_infos.len);
    for (operators) |operator| try std.testing.expect(lookupNamedOperator(operator).text.len > 0);
}

test "spacing commands map to exact eighteenth-em units" {
    const expected = [_]struct { name: []const u8, spacing: Spacing, units: i8 }{
        .{ .name = ",", .spacing = .thin, .units = 3 },
        .{ .name = ":", .spacing = .medium, .units = 4 },
        .{ .name = ";", .spacing = .thick, .units = 5 },
        .{ .name = "!", .spacing = .negative_thin, .units = -3 },
        .{ .name = " ", .spacing = .interword, .units = 6 },
        .{ .name = "quad", .spacing = .quad, .units = 18 },
        .{ .name = "qquad", .spacing = .double_quad, .units = 36 },
    };
    for (expected) |item| {
        const spacing = switch (lookup(item.name).?.action) {
            .spacing => |value| value,
            else => return error.ExpectedSpacing,
        };
        try std.testing.expectEqual(item.spacing, spacing);
        try std.testing.expectEqual(item.units, spacing.units());
    }
}

test "large operators declare limit placement behavior" {
    try std.testing.expectEqual(AtomClass.large_operator, lookupSymbol(.summation).atom_class);
    try std.testing.expectEqual(LimitBehavior.display_limits, lookupSymbol(.summation).limit_behavior);
    try std.testing.expectEqual(LimitBehavior.display_limits, lookupSymbol(.product).limit_behavior);
    try std.testing.expectEqual(LimitBehavior.display_limits, lookupSymbol(.coproduct).limit_behavior);
    try std.testing.expectEqual(LimitBehavior.scripts, lookupSymbol(.integral).limit_behavior);
    try std.testing.expectEqual(LimitBehavior.display_limits, lookupNamedOperator(.lim).limit_behavior);
    try std.testing.expectEqual(LimitBehavior.scripts, lookupNamedOperator(.sin).limit_behavior);
}

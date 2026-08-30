//! Compile-time supported-command registry.

const std = @import("std");

pub const Symbol = enum {
    alpha,
    beta,
    gamma,
    delta,
    epsilon,
    theta,
    lambda,
    mu,
    pi,
    rho,
    sigma,
    phi,
    omega,
    plus_minus,
    multiplication,
    centered_dot,
    less_than_or_equal,
    greater_than_or_equal,
    not_equal,
    variant_epsilon,
    variant_theta,
    variant_phi,
    variant_rho,
    variant_sigma,
    capital_gamma,
    capital_delta,
    capital_theta,
    capital_lambda,
    capital_pi,
    capital_sigma,
    capital_phi,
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
    fraction,
    square_root,
    text,
    overline,
    underline,
    overset,
    underset,
    left_fence,
    right_fence,
    spacing: Spacing,
};

pub const Entry = struct {
    /// ASCII command spelling without the leading backslash.
    name: []const u8,
    action: Action,
};

/// One metadata record per semantic symbol, in `Symbol` declaration order.
pub const symbol_infos = [_]SymbolInfo{
    symbolInfo('α', .identifier, .ordinary),
    symbolInfo('β', .identifier, .ordinary),
    symbolInfo('γ', .identifier, .ordinary),
    symbolInfo('δ', .identifier, .ordinary),
    symbolInfo('ε', .identifier, .ordinary),
    symbolInfo('θ', .identifier, .ordinary),
    symbolInfo('λ', .identifier, .ordinary),
    symbolInfo('μ', .identifier, .ordinary),
    symbolInfo('π', .identifier, .ordinary),
    symbolInfo('ρ', .identifier, .ordinary),
    symbolInfo('σ', .identifier, .ordinary),
    symbolInfo('φ', .identifier, .ordinary),
    symbolInfo('ω', .identifier, .ordinary),
    symbolInfo('±', .operator, .binary),
    symbolInfo('×', .operator, .binary),
    symbolInfo('⋅', .operator, .binary),
    symbolInfo('≤', .operator, .relation),
    symbolInfo('≥', .operator, .relation),
    symbolInfo('≠', .operator, .relation),
    symbolInfo('ϵ', .identifier, .ordinary),
    symbolInfo('ϑ', .identifier, .ordinary),
    symbolInfo('ϕ', .identifier, .ordinary),
    symbolInfo('ϱ', .identifier, .ordinary),
    symbolInfo('ς', .identifier, .ordinary),
    symbolInfo('Γ', .identifier, .ordinary),
    symbolInfo('Δ', .identifier, .ordinary),
    symbolInfo('Θ', .identifier, .ordinary),
    symbolInfo('Λ', .identifier, .ordinary),
    symbolInfo('Π', .identifier, .ordinary),
    symbolInfo('Σ', .identifier, .ordinary),
    symbolInfo('Φ', .identifier, .ordinary),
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
};

/// The authoritative initial command set. Aliases are separate entries that
/// resolve to the same semantic action.
pub const entries = [_]Entry{
    symbolCommand("alpha", .alpha),
    symbolCommand("beta", .beta),
    symbolCommand("gamma", .gamma),
    symbolCommand("delta", .delta),
    symbolCommand("epsilon", .epsilon),
    symbolCommand("theta", .theta),
    symbolCommand("lambda", .lambda),
    symbolCommand("mu", .mu),
    symbolCommand("pi", .pi),
    symbolCommand("rho", .rho),
    symbolCommand("sigma", .sigma),
    symbolCommand("phi", .phi),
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
    symbolCommand("varphi", .variant_phi),
    symbolCommand("varrho", .variant_rho),
    symbolCommand("varsigma", .variant_sigma),
    symbolCommand("Gamma", .capital_gamma),
    symbolCommand("Delta", .capital_delta),
    symbolCommand("Theta", .capital_theta),
    symbolCommand("Lambda", .capital_lambda),
    symbolCommand("Pi", .capital_pi),
    symbolCommand("Sigma", .capital_sigma),
    symbolCommand("Phi", .capital_phi),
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
    .{ .name = "frac", .action = .fraction },
    .{ .name = "sqrt", .action = .square_root },
    .{ .name = "text", .action = .text },
    .{ .name = "overline", .action = .overline },
    .{ .name = "underline", .action = .underline },
    .{ .name = "overset", .action = .overset },
    .{ .name = "underset", .action = .underset },
    .{ .name = "left", .action = .left_fence },
    .{ .name = "right", .action = .right_fence },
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

fn symbolCommand(name: []const u8, semantic_symbol: Symbol) Entry {
    return .{ .name = name, .action = .{ .symbol = semantic_symbol } };
}

fn actionSymbol(action: Action) ?Symbol {
    return switch (action) {
        .symbol => |semantic_symbol| semantic_symbol,
        .fraction, .square_root, .text, .overline, .underline, .overset, .underset, .left_fence, .right_fence, .spacing => null,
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
        std.meta.Tag(Action).overset,
        std.meta.activeTag(lookup("overset").?.action),
    );
    try std.testing.expectEqual(@as(?*const Entry, null), lookup("Alpha"));
    try std.testing.expectEqual(@as(?*const Entry, null), lookup("unknown"));
}

test "registry names and symbol metadata are complete" {
    try std.testing.expectEqual(@as(usize, 89), entries.len);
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

    const symbols = std.enums.values(Symbol);
    try std.testing.expectEqual(symbols.len, symbol_infos.len);
    for (symbols) |semantic_symbol| {
        var scalar_bytes: [4]u8 = undefined;
        _ = try std.unicode.utf8Encode(lookupSymbol(semantic_symbol).scalar, &scalar_bytes);
    }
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
}

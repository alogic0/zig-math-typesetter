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
};

pub const Role = enum {
    identifier,
    operator,
};

pub const AtomClass = enum {
    ordinary,
    binary,
    relation,
};

pub const SymbolInfo = struct {
    scalar: u21,
    role: Role,
    atom_class: AtomClass,
};

pub const Action = union(enum) {
    symbol: Symbol,
    fraction,
    square_root,
    text,
};

pub const Entry = struct {
    /// ASCII control-word name without the leading backslash.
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
    .{ .name = "frac", .action = .fraction },
    .{ .name = "sqrt", .action = .square_root },
    .{ .name = "text", .action = .text },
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

fn symbolCommand(name: []const u8, semantic_symbol: Symbol) Entry {
    return .{ .name = name, .action = .{ .symbol = semantic_symbol } };
}

fn actionSymbol(action: Action) ?Symbol {
    return switch (action) {
        .symbol => |semantic_symbol| semantic_symbol,
        .fraction, .square_root, .text => null,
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
    try std.testing.expectEqual(@as(?*const Entry, null), lookup("Alpha"));
    try std.testing.expectEqual(@as(?*const Entry, null), lookup("unknown"));
}

test "registry names and symbol metadata are complete" {
    try std.testing.expectEqual(@as(usize, 25), entries.len);
    for (entries, 0..) |entry, index| {
        try std.testing.expect(entry.name.len > 0);
        for (entry.name) |byte| try std.testing.expect(std.ascii.isAlphabetic(byte));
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

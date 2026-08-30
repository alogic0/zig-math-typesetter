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

pub const Entry = struct {
    /// ASCII control-word name without the leading backslash.
    name: []const u8,
    symbol: Symbol,
    scalar: u21,
    role: Role,
    atom_class: AtomClass,
};

/// The authoritative initial command set. Aliases are separate entries that
/// resolve to the same semantic symbol.
pub const entries = [_]Entry{
    symbol("alpha", .alpha, 'α', .identifier, .ordinary),
    symbol("beta", .beta, 'β', .identifier, .ordinary),
    symbol("gamma", .gamma, 'γ', .identifier, .ordinary),
    symbol("delta", .delta, 'δ', .identifier, .ordinary),
    symbol("epsilon", .epsilon, 'ε', .identifier, .ordinary),
    symbol("theta", .theta, 'θ', .identifier, .ordinary),
    symbol("lambda", .lambda, 'λ', .identifier, .ordinary),
    symbol("mu", .mu, 'μ', .identifier, .ordinary),
    symbol("pi", .pi, 'π', .identifier, .ordinary),
    symbol("rho", .rho, 'ρ', .identifier, .ordinary),
    symbol("sigma", .sigma, 'σ', .identifier, .ordinary),
    symbol("phi", .phi, 'φ', .identifier, .ordinary),
    symbol("omega", .omega, 'ω', .identifier, .ordinary),
    symbol("pm", .plus_minus, '±', .operator, .binary),
    symbol("times", .multiplication, '×', .operator, .binary),
    symbol("cdot", .centered_dot, '⋅', .operator, .binary),
    symbol("le", .less_than_or_equal, '≤', .operator, .relation),
    symbol("leq", .less_than_or_equal, '≤', .operator, .relation),
    symbol("ge", .greater_than_or_equal, '≥', .operator, .relation),
    symbol("geq", .greater_than_or_equal, '≥', .operator, .relation),
    symbol("ne", .not_equal, '≠', .operator, .relation),
    symbol("neq", .not_equal, '≠', .operator, .relation),
};

pub fn lookup(name: []const u8) ?*const Entry {
    for (&entries) |*entry| {
        if (std.mem.eql(u8, name, entry.name)) return entry;
    }
    return null;
}

pub fn lookupSymbol(symbol_value: Symbol) *const Entry {
    for (&entries) |*entry| {
        if (entry.symbol == symbol_value) return entry;
    }
    unreachable;
}

fn symbol(
    name: []const u8,
    semantic_symbol: Symbol,
    scalar: u21,
    role: Role,
    atom_class: AtomClass,
) Entry {
    return .{
        .name = name,
        .symbol = semantic_symbol,
        .scalar = scalar,
        .role = role,
        .atom_class = atom_class,
    };
}

test "registry resolves commands and aliases" {
    const alpha = lookup("alpha").?;
    try std.testing.expectEqual(Symbol.alpha, alpha.symbol);
    try std.testing.expectEqual(@as(u21, 'α'), alpha.scalar);
    try std.testing.expectEqual(Role.identifier, alpha.role);
    try std.testing.expectEqual(AtomClass.ordinary, alpha.atom_class);

    try std.testing.expectEqual(Symbol.less_than_or_equal, lookup("le").?.symbol);
    try std.testing.expectEqual(Symbol.less_than_or_equal, lookup("leq").?.symbol);
    try std.testing.expectEqual(@as(?*const Entry, null), lookup("Alpha"));
    try std.testing.expectEqual(@as(?*const Entry, null), lookup("unknown"));
}

test "registry names are unique lexer control words" {
    try std.testing.expectEqual(@as(usize, 22), entries.len);
    for (entries, 0..) |entry, index| {
        try std.testing.expect(entry.name.len > 0);
        for (entry.name) |byte| try std.testing.expect(std.ascii.isAlphabetic(byte));
        for (entries[index + 1 ..]) |other| {
            try std.testing.expect(!std.mem.eql(u8, entry.name, other.name));
            if (entry.symbol == other.symbol) {
                try std.testing.expectEqual(entry.scalar, other.scalar);
                try std.testing.expectEqual(entry.role, other.role);
                try std.testing.expectEqual(entry.atom_class, other.atom_class);
            }
        }
        try std.testing.expectEqual(entry.symbol, lookupSymbol(entry.symbol).symbol);
    }
    for (std.enums.values(Symbol)) |semantic_symbol| {
        try std.testing.expectEqual(semantic_symbol, lookupSymbol(semantic_symbol).symbol);
    }
}

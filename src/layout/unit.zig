//! Checked fixed-point dimensions used by every visual layout primitive.

const std = @import("std");

pub const MathUnit = struct {
    raw: i32,

    pub const per_em: i32 = 65_536;
    pub const zero: MathUnit = .{ .raw = 0 };
    pub const one_em: MathUnit = .{ .raw = per_em };

    pub fn fromRaw(raw: i32) MathUnit {
        return .{ .raw = raw };
    }

    pub fn fromFontUnits(value: i32, units_per_em: u16) Error!MathUnit {
        if (units_per_em == 0) return error.InvalidScale;
        return fromRatio(value, per_em, units_per_em);
    }

    pub fn fromRatio(value: i32, numerator: i32, denominator: i32) Error!MathUnit {
        if (denominator == 0) return error.InvalidScale;
        const product = try std.math.mul(i64, value, numerator);
        const quotient = @divTrunc(product, denominator);
        return .{ .raw = std.math.cast(i32, quotient) orelse return error.Overflow };
    }

    pub fn add(lhs: MathUnit, rhs: MathUnit) Error!MathUnit {
        return .{ .raw = std.math.add(i32, lhs.raw, rhs.raw) catch return error.Overflow };
    }

    pub fn sub(lhs: MathUnit, rhs: MathUnit) Error!MathUnit {
        return .{ .raw = std.math.sub(i32, lhs.raw, rhs.raw) catch return error.Overflow };
    }

    pub fn negate(value: MathUnit) Error!MathUnit {
        if (value.raw == std.math.minInt(i32)) return error.Overflow;
        return .{ .raw = -value.raw };
    }

    pub fn scale(value: MathUnit, numerator: i32, denominator: i32) Error!MathUnit {
        return fromRatio(value.raw, numerator, denominator);
    }

    pub fn max(lhs: MathUnit, rhs: MathUnit) MathUnit {
        return if (lhs.raw >= rhs.raw) lhs else rhs;
    }
};

pub const Error = error{ InvalidScale, Overflow };

test "font units convert deterministically" {
    try std.testing.expectEqual(MathUnit.one_em, try MathUnit.fromFontUnits(1000, 1000));
    try std.testing.expectEqual(MathUnit.fromRaw(32_768), try MathUnit.fromFontUnits(500, 1000));
    try std.testing.expectEqual(MathUnit.fromRaw(-21_954), try MathUnit.fromFontUnits(-335, 1000));
}

test "fixed point operations report invalid scales and overflow" {
    try std.testing.expectError(error.InvalidScale, MathUnit.fromFontUnits(1, 0));
    try std.testing.expectError(
        error.Overflow,
        MathUnit.add(MathUnit.fromRaw(std.math.maxInt(i32)), MathUnit.fromRaw(1)),
    );
    try std.testing.expectError(
        error.Overflow,
        MathUnit.negate(MathUnit.fromRaw(std.math.minInt(i32))),
    );
}

//! TeX-like atom classification and deterministic inter-atom spacing.

const std = @import("std");

pub const AtomClass = enum {
    ordinary,
    operator,
    binary,
    relation,
    opening,
    closing,
    punctuation,
    inner,
};

pub const Space = enum(i8) {
    none = 0,
    thin = 3,
    medium = 4,
    thick = 5,

    pub fn units(space: Space) i32 {
        return @intFromEnum(space);
    }
};

/// Changes binary atoms to ordinary atoms where a binary operation cannot
/// occur. Null entries are non-atom nodes such as explicit kerns and do not
/// interrupt atom adjacency.
pub fn normalizeBinary(classes: []?AtomClass) void {
    var previous: ?AtomClass = null;
    for (classes) |*slot| {
        const atom = slot.* orelse continue;
        if (atom == .binary and cannotFollow(previous)) slot.* = .ordinary;
        previous = slot.*;
    }

    var next: ?AtomClass = null;
    var index = classes.len;
    while (index > 0) {
        index -= 1;
        const slot = &classes[index];
        const atom = slot.* orelse continue;
        if (atom == .binary and cannotPrecede(next)) slot.* = .ordinary;
        next = slot.*;
    }
}

/// Returns compiled eighteenth-em spacing for two effective atom classes.
/// Tight script styles retain only TeX's narrow operator spacing.
pub fn between(left: AtomClass, right: AtomClass, tight: bool) Space {
    if (tight) return tightBetween(left, right);
    return normalBetween(left, right);
}

fn cannotFollow(previous: ?AtomClass) bool {
    const atom = previous orelse return true;
    return switch (atom) {
        .operator, .binary, .relation, .opening, .punctuation => true,
        .ordinary, .closing, .inner => false,
    };
}

fn cannotPrecede(next: ?AtomClass) bool {
    const atom = next orelse return true;
    return switch (atom) {
        .relation, .closing, .punctuation => true,
        .ordinary, .operator, .binary, .opening, .inner => false,
    };
}

fn normalBetween(left: AtomClass, right: AtomClass) Space {
    return switch (left) {
        .ordinary => switch (right) {
            .operator, .inner => .thin,
            .binary => .medium,
            .relation => .thick,
            else => .none,
        },
        .operator => switch (right) {
            .ordinary, .operator, .inner => .thin,
            .relation => .thick,
            else => .none,
        },
        .binary => switch (right) {
            .ordinary, .operator, .opening, .inner => .medium,
            else => .none,
        },
        .relation => switch (right) {
            .ordinary, .operator, .opening, .inner => .thick,
            else => .none,
        },
        .opening => .none,
        .closing => switch (right) {
            .operator, .inner => .thin,
            .binary => .medium,
            .relation => .thick,
            else => .none,
        },
        .punctuation => switch (right) {
            .binary => .none,
            else => .thin,
        },
        .inner => switch (right) {
            .ordinary, .operator, .opening, .punctuation, .inner => .thin,
            .binary => .medium,
            .relation => .thick,
            .closing => .none,
        },
    };
}

fn tightBetween(left: AtomClass, right: AtomClass) Space {
    return switch (left) {
        .ordinary => if (right == .operator) .thin else .none,
        .operator => if (right == .ordinary or right == .operator) .thin else .none,
        .closing, .inner => if (right == .operator) .thin else .none,
        else => .none,
    };
}

test "normal atom spacing follows the compiled TeX table" {
    const classes = [_]AtomClass{
        .ordinary,
        .operator,
        .binary,
        .relation,
        .opening,
        .closing,
        .punctuation,
        .inner,
    };
    const expected = [classes.len][classes.len]Space{
        .{ .none, .thin, .medium, .thick, .none, .none, .none, .thin },
        .{ .thin, .thin, .none, .thick, .none, .none, .none, .thin },
        .{ .medium, .medium, .none, .none, .medium, .none, .none, .medium },
        .{ .thick, .thick, .none, .none, .thick, .none, .none, .thick },
        .{ .none, .none, .none, .none, .none, .none, .none, .none },
        .{ .none, .thin, .medium, .thick, .none, .none, .none, .thin },
        .{ .thin, .thin, .none, .thin, .thin, .thin, .thin, .thin },
        .{ .thin, .thin, .medium, .thick, .thin, .none, .thin, .thin },
    };
    for (classes, 0..) |left, left_index| {
        for (classes, 0..) |right, right_index| {
            try std.testing.expectEqual(expected[left_index][right_index], between(left, right, false));
        }
    }
    try std.testing.expectEqual(@as(i32, 5), Space.thick.units());
}

test "tight styles retain only narrow operator spacing" {
    try std.testing.expectEqual(Space.thin, between(.ordinary, .operator, true));
    try std.testing.expectEqual(Space.thin, between(.operator, .ordinary, true));
    try std.testing.expectEqual(Space.none, between(.ordinary, .binary, true));
    try std.testing.expectEqual(Space.none, between(.ordinary, .relation, true));
}

test "binary atoms become ordinary at unary and invalid boundaries" {
    var classes = [_]?AtomClass{
        .binary,
        .ordinary,
        null,
        .binary,
        .binary,
        .ordinary,
        .binary,
        .relation,
        .ordinary,
        .binary,
    };
    normalizeBinary(&classes);
    try std.testing.expectEqualSlices(?AtomClass, &.{
        .ordinary,
        .ordinary,
        null,
        .binary,
        .ordinary,
        .ordinary,
        .ordinary,
        .relation,
        .ordinary,
        .ordinary,
    }, &classes);
}

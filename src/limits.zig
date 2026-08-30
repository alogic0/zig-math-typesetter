//! Resource-limit types and checked counters.

const std = @import("std");

pub const Limits = struct {
    max_source_bytes: u32 = 64 * 1024,
    /// Includes the lexer's final end-of-input token.
    max_tokens: u32 = 32 * 1024,
    max_nodes: u32 = 16 * 1024,
    max_nesting_depth: u16 = 64,
    max_macro_definitions: u16 = 256,
    max_macro_expansions: u32 = 1024,
    max_macro_depth: u16 = 32,
    max_expanded_tokens: u32 = 64 * 1024,
    max_expanded_bytes: u32 = 256 * 1024,
    max_matrix_rows: u16 = 64,
    max_matrix_columns: u16 = 64,
};

pub const Counter = struct {
    used: u32 = 0,
    maximum: u32,

    pub const Error = error{LimitExceeded};

    pub fn init(maximum: u32) Counter {
        return .{ .maximum = maximum };
    }

    pub fn remaining(counter: Counter) u32 {
        if (counter.used >= counter.maximum) return 0;
        return counter.maximum - counter.used;
    }

    /// Consumes capacity atomically. A failed call does not change `used`.
    pub fn consume(counter: *Counter, amount: u32) Error!void {
        if (counter.used > counter.maximum) return error.LimitExceeded;
        if (amount > counter.remaining()) return error.LimitExceeded;
        counter.used += amount;
    }
};

test "limits have conservative defaults" {
    const limits: Limits = .{};

    try std.testing.expectEqual(@as(u32, 64 * 1024), limits.max_source_bytes);
    try std.testing.expectEqual(@as(u32, 32 * 1024), limits.max_tokens);
    try std.testing.expectEqual(@as(u32, 16 * 1024), limits.max_nodes);
    try std.testing.expectEqual(@as(u16, 64), limits.max_nesting_depth);
    try std.testing.expectEqual(@as(u16, 256), limits.max_macro_definitions);
    try std.testing.expectEqual(@as(u32, 1024), limits.max_macro_expansions);
    try std.testing.expectEqual(@as(u16, 32), limits.max_macro_depth);
    try std.testing.expectEqual(@as(u32, 64 * 1024), limits.max_expanded_tokens);
    try std.testing.expectEqual(@as(u32, 256 * 1024), limits.max_expanded_bytes);
    try std.testing.expectEqual(@as(u16, 64), limits.max_matrix_rows);
    try std.testing.expectEqual(@as(u16, 64), limits.max_matrix_columns);
}

test "counter accepts the exact limit" {
    var counter = Counter.init(5);

    try counter.consume(2);
    try counter.consume(3);
    try std.testing.expectEqual(@as(u32, 5), counter.used);
    try std.testing.expectEqual(@as(u32, 0), counter.remaining());
}

test "counter rejects excess without mutation" {
    var counter = Counter.init(4);

    try counter.consume(3);
    try std.testing.expectError(error.LimitExceeded, counter.consume(2));
    try std.testing.expectEqual(@as(u32, 3), counter.used);
    try std.testing.expectEqual(@as(u32, 1), counter.remaining());
}

test "zero limit accepts only zero consumption" {
    var counter = Counter.init(0);

    try counter.consume(0);
    try std.testing.expectError(error.LimitExceeded, counter.consume(1));
}

test "counter rejects an invalid externally constructed state" {
    var counter: Counter = .{ .used = 5, .maximum = 4 };

    try std.testing.expectEqual(@as(u32, 0), counter.remaining());
    try std.testing.expectError(error.LimitExceeded, counter.consume(0));
    try std.testing.expectEqual(@as(u32, 5), counter.used);
}

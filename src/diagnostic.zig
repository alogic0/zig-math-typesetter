//! Stable diagnostic codes and byte-based source spans.

const std = @import("std");

/// A half-open byte range in the owned expression source.
pub const Span = struct {
    start: u32,
    end: u32,

    pub const InitError = error{InvalidSpan};

    pub fn init(start: u32, end: u32) InitError!Span {
        if (end < start) return error.InvalidSpan;
        return .{ .start = start, .end = end };
    }

    pub fn point(offset: u32) Span {
        return .{ .start = offset, .end = offset };
    }

    pub fn len(span: Span) u32 {
        if (span.end < span.start) return 0;
        return span.end - span.start;
    }

    pub fn isEmpty(span: Span) bool {
        return span.start == span.end;
    }

    pub fn contains(span: Span, offset: u32) bool {
        return offset >= span.start and offset < span.end;
    }
};

/// Stable machine-readable source diagnostic codes.
///
/// Explicit values are part of the package contract. Add new codes without
/// renumbering existing ones.
pub const Code = enum(u16) {
    invalid_utf8 = 1,
    unexpected_token = 2,
    missing_argument = 3,
    unclosed_group = 4,
    unknown_command = 5,
    unsupported_command = 6,
    source_too_long = 7,
    too_many_tokens = 8,
    too_many_nodes = 9,
    nesting_too_deep = 10,
    too_many_expansions = 11,
    too_many_expanded_tokens = 12,
    dimension_too_large = 13,
    too_many_matrix_rows = 14,
    too_many_matrix_columns = 15,
    duplicate_script = 16,
    invalid_fence_delimiter = 17,
    unclosed_fence = 18,
    unmatched_right = 19,
    too_many_expanded_bytes = 20,
    macro_recursion_too_deep = 21,
    unknown_environment = 22,
    unclosed_environment = 23,
    mismatched_environment = 24,
};

/// A compact source failure. Allocator and writer failures remain Zig errors
/// and are not represented by this type.
pub const Diagnostic = struct {
    code: Code,
    span: Span,
};

test "span validates and measures half-open byte ranges" {
    const span = try Span.init(3, 8);

    try std.testing.expectEqual(@as(u32, 5), span.len());
    try std.testing.expect(!span.isEmpty());
    try std.testing.expect(span.contains(3));
    try std.testing.expect(span.contains(7));
    try std.testing.expect(!span.contains(8));
    try std.testing.expectError(error.InvalidSpan, Span.init(8, 3));
}

test "point spans are empty" {
    const span = Span.point(12);

    try std.testing.expectEqual(@as(u32, 0), span.len());
    try std.testing.expect(span.isEmpty());
    try std.testing.expect(!span.contains(12));
}

test "diagnostic code values remain stable" {
    try std.testing.expectEqual(@as(u16, 1), @backingInt(Code.invalid_utf8));
    try std.testing.expectEqual(@as(u16, 7), @backingInt(Code.source_too_long));
    try std.testing.expectEqual(@as(u16, 15), @backingInt(Code.too_many_matrix_columns));
    try std.testing.expectEqual(@as(u16, 16), @backingInt(Code.duplicate_script));
    try std.testing.expectEqual(@as(u16, 19), @backingInt(Code.unmatched_right));
    try std.testing.expectEqual(@as(u16, 21), @backingInt(Code.macro_recursion_too_deep));
    try std.testing.expectEqual(@as(u16, 24), @backingInt(Code.mismatched_environment));
}

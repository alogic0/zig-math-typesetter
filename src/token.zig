//! TeX token kinds and source-span representation.

const std = @import("std");
const Span = @import("diagnostic.zig").Span;

pub const Kind = enum {
    end_of_input,
    whitespace,
    comment,
    control_word,
    control_symbol,
    identifier,
    number,
    unicode_scalar,
    operator,
    punctuation,
    open_group,
    close_group,
    open_optional,
    close_optional,
    superscript,
    subscript,
    alignment,
    row_separator,
    character,
};

/// A token borrows no source memory. Its span indexes the expression source
/// supplied to the lexer.
pub const Token = struct {
    kind: Kind,
    span: Span,

    pub fn lexeme(token: Token, source: []const u8) ?[]const u8 {
        if (token.span.end < token.span.start) return null;
        const start: usize = @intCast(token.span.start);
        const end: usize = @intCast(token.span.end);
        if (end > source.len) return null;
        return source[start..end];
    }
};

test "token lexeme uses byte offsets" {
    const source = "x + α";
    const token: Token = .{
        .kind = .unicode_scalar,
        .span = try Span.init(4, 6),
    };

    try std.testing.expectEqualStrings("α", token.lexeme(source).?);
}

test "token lexeme rejects invalid spans" {
    const reversed: Token = .{
        .kind = .character,
        .span = .{ .start = 2, .end = 1 },
    };
    const past_end: Token = .{
        .kind = .character,
        .span = .{ .start = 0, .end = 4 },
    };

    try std.testing.expectEqual(@as(?[]const u8, null), reversed.lexeme("abc"));
    try std.testing.expectEqual(@as(?[]const u8, null), past_end.lexeme("abc"));
}

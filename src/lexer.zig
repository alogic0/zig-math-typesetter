//! TeX-like input tokenization.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const diagnostic = @import("diagnostic.zig");
const limits_module = @import("limits.zig");
const token = @import("token.zig");

const Counter = limits_module.Counter;
const Diagnostic = diagnostic.Diagnostic;
const DiagnosticCode = diagnostic.Code;
const Limits = limits_module.Limits;
const Span = diagnostic.Span;
const Token = token.Token;
const TokenKind = token.Kind;

pub const Result = union(enum) {
    tokens: []Token,
    diagnostic: Diagnostic,

    /// Frees a successful token slice. Diagnostic results own no memory.
    pub fn deinit(result: *Result, allocator: Allocator) void {
        switch (result.*) {
            .tokens => |tokens| allocator.free(tokens),
            .diagnostic => {},
        }
        result.* = undefined;
    }
};

/// Tokenizes one delimiter-free TeX-like expression. Successful tokens are
/// owned by the caller and include a final `end_of_input` token.
pub fn lexAlloc(
    allocator: Allocator,
    source: []const u8,
    limits: Limits,
) Allocator.Error!Result {
    if (source.len > @as(usize, limits.max_source_bytes)) {
        return .{ .diagnostic = .{
            .code = .source_too_long,
            .span = Span.point(limits.max_source_bytes),
        } };
    }
    if (firstInvalidUtf8Span(source)) |span| {
        return .{ .diagnostic = .{ .code = .invalid_utf8, .span = span } };
    }

    var tokens: ArrayList(Token) = .empty;
    defer tokens.deinit(allocator);
    var token_count = Counter.init(limits.max_tokens);
    var index: usize = 0;

    while (index < source.len) {
        const start = index;
        const byte = source[index];
        const kind: TokenKind = switch (byte) {
            ' ', '\t', '\r', '\n', 0x0b, 0x0c => whitespace: {
                index += 1;
                while (index < source.len and std.ascii.isWhitespace(source[index])) {
                    index += 1;
                }
                break :whitespace .whitespace;
            },
            '%' => comment: {
                index += 1;
                while (index < source.len and source[index] != '\n') index += 1;
                if (index < source.len) index += 1;
                break :comment .comment;
            },
            '\\' => control: {
                index += 1;
                if (index == source.len) break :control .control_symbol;

                if (std.ascii.isAlphabetic(source[index])) {
                    index += 1;
                    while (index < source.len and std.ascii.isAlphabetic(source[index])) {
                        index += 1;
                    }
                    break :control .control_word;
                }

                if (source[index] == '\\') {
                    index += 1;
                    break :control .row_separator;
                }

                index += scalarLengthAt(source, index);
                break :control .control_symbol;
            },
            '0'...'9' => number: {
                index += 1;
                while (index < source.len and std.ascii.isDigit(source[index])) index += 1;
                if (index + 1 < source.len and source[index] == '.' and
                    std.ascii.isDigit(source[index + 1]))
                {
                    index += 2;
                    while (index < source.len and std.ascii.isDigit(source[index])) index += 1;
                }
                break :number .number;
            },
            'A'...'Z', 'a'...'z' => identifier: {
                index += 1;
                break :identifier .identifier;
            },
            '+', '-', '*', '/', '=', '<', '>', '|' => single: {
                index += 1;
                break :single .operator;
            },
            ',', '.', ':', ';', '!', '?', '(', ')' => single: {
                index += 1;
                break :single .punctuation;
            },
            '{' => single: {
                index += 1;
                break :single .open_group;
            },
            '}' => single: {
                index += 1;
                break :single .close_group;
            },
            '[' => single: {
                index += 1;
                break :single .open_optional;
            },
            ']' => single: {
                index += 1;
                break :single .close_optional;
            },
            '^' => single: {
                index += 1;
                break :single .superscript;
            },
            '_' => single: {
                index += 1;
                break :single .subscript;
            },
            '&' => single: {
                index += 1;
                break :single .alignment;
            },
            0x80...0xff => unicode: {
                index += scalarLengthAt(source, index);
                break :unicode .unicode_scalar;
            },
            else => single: {
                index += 1;
                break :single .character;
            },
        };

        const span: Span = .{ .start = @intCast(start), .end = @intCast(index) };
        if (try appendToken(allocator, &tokens, &token_count, kind, span)) |failure| {
            return .{ .diagnostic = failure };
        }
    }

    const end = Span.point(@intCast(source.len));
    if (try appendToken(allocator, &tokens, &token_count, .end_of_input, end)) |failure| {
        return .{ .diagnostic = failure };
    }
    return .{ .tokens = try tokens.toOwnedSlice(allocator) };
}

fn appendToken(
    allocator: Allocator,
    tokens: *ArrayList(Token),
    token_count: *Counter,
    kind: TokenKind,
    span: Span,
) Allocator.Error!?Diagnostic {
    token_count.consume(1) catch return .{
        .code = .too_many_tokens,
        .span = span,
    };
    try tokens.append(allocator, .{ .kind = kind, .span = span });
    return null;
}

fn firstInvalidUtf8Span(source: []const u8) ?Span {
    var index: usize = 0;
    while (index < source.len) {
        const sequence_length = std.unicode.utf8ByteSequenceLength(source[index]) catch {
            return byteSpan(index, index + 1);
        };
        const end = @min(source.len, index + sequence_length);
        if (end - index != sequence_length) return byteSpan(index, end);
        _ = std.unicode.utf8Decode(source[index..end]) catch {
            return byteSpan(index, end);
        };
        index = end;
    }
    return null;
}

fn scalarLengthAt(source: []const u8, index: usize) usize {
    return std.unicode.utf8ByteSequenceLength(source[index]) catch unreachable;
}

fn byteSpan(start: usize, end: usize) Span {
    return .{ .start = @intCast(start), .end = @intCast(end) };
}

fn expectKinds(expected: []const TokenKind, actual: []const Token) !void {
    try std.testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |expected_kind, actual_token| {
        try std.testing.expectEqual(expected_kind, actual_token.kind);
    }
}

fn expectTokens(result: Result) ![]Token {
    return switch (result) {
        .tokens => |tokens| tokens,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

test "lexes core expression forms with byte spans" {
    const source = "x_1 + \\frac{α}{2.5}";
    var result = try lexAlloc(std.testing.allocator, source, .{});
    defer result.deinit(std.testing.allocator);
    const tokens = try expectTokens(result);

    try expectKinds(&.{
        .identifier,
        .subscript,
        .number,
        .whitespace,
        .operator,
        .whitespace,
        .control_word,
        .open_group,
        .unicode_scalar,
        .close_group,
        .open_group,
        .number,
        .close_group,
        .end_of_input,
    }, tokens);
    try std.testing.expectEqualStrings("\\frac", tokens[6].lexeme(source).?);
    try std.testing.expectEqualStrings("α", tokens[8].lexeme(source).?);
    try std.testing.expectEqualStrings("2.5", tokens[11].lexeme(source).?);
    try std.testing.expect(tokens[tokens.len - 1].span.isEmpty());
}

test "lexes control symbols and row separators" {
    const source = "\\{\\,\\\\\\é";
    var result = try lexAlloc(std.testing.allocator, source, .{});
    defer result.deinit(std.testing.allocator);
    const tokens = try expectTokens(result);

    try expectKinds(&.{
        .control_symbol,
        .control_symbol,
        .row_separator,
        .control_symbol,
        .end_of_input,
    }, tokens);
    try std.testing.expectEqualStrings("\\é", tokens[3].lexeme(source).?);
}

test "collapses whitespace and consumes comments through the line ending" {
    const source = "a \t % hidden\r\n b";
    var result = try lexAlloc(std.testing.allocator, source, .{});
    defer result.deinit(std.testing.allocator);
    const tokens = try expectTokens(result);

    try expectKinds(&.{
        .identifier,
        .whitespace,
        .comment,
        .whitespace,
        .identifier,
        .end_of_input,
    }, tokens);
    try std.testing.expectEqualStrings("% hidden\r\n", tokens[2].lexeme(source).?);
}

test "lexes structural punctuation without interpreting it" {
    const source = "{x^[2]}&(a,b)#";
    var result = try lexAlloc(std.testing.allocator, source, .{});
    defer result.deinit(std.testing.allocator);
    const tokens = try expectTokens(result);

    try expectKinds(&.{
        .open_group,
        .identifier,
        .superscript,
        .open_optional,
        .number,
        .close_optional,
        .close_group,
        .alignment,
        .punctuation,
        .identifier,
        .punctuation,
        .identifier,
        .punctuation,
        .character,
        .end_of_input,
    }, tokens);
}

test "reports invalid UTF-8 at the failing sequence" {
    var result = try lexAlloc(std.testing.allocator, "x\xc2y", .{});
    defer result.deinit(std.testing.allocator);

    const failure = switch (result) {
        .diagnostic => |value| value,
        .tokens => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(DiagnosticCode.invalid_utf8, failure.code);
    try std.testing.expectEqual(@as(u32, 1), failure.span.start);
    try std.testing.expectEqual(@as(u32, 3), failure.span.end);
}

test "reports a truncated UTF-8 sequence through the source end" {
    var result = try lexAlloc(std.testing.allocator, "\xe2\x82", .{});
    defer result.deinit(std.testing.allocator);

    const failure = switch (result) {
        .diagnostic => |value| value,
        .tokens => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(DiagnosticCode.invalid_utf8, failure.code);
    try std.testing.expectEqual(@as(u32, 0), failure.span.start);
    try std.testing.expectEqual(@as(u32, 2), failure.span.end);
}

test "checks source and token limits" {
    var source_failure = try lexAlloc(std.testing.allocator, "x", .{
        .max_source_bytes = 0,
    });
    defer source_failure.deinit(std.testing.allocator);
    const source_diagnostic = switch (source_failure) {
        .diagnostic => |value| value,
        .tokens => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(DiagnosticCode.source_too_long, source_diagnostic.code);
    try std.testing.expect(source_diagnostic.span.isEmpty());

    var token_failure = try lexAlloc(std.testing.allocator, "x", .{
        .max_tokens = 1,
    });
    defer token_failure.deinit(std.testing.allocator);
    const token_diagnostic = switch (token_failure) {
        .diagnostic => |value| value,
        .tokens => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(DiagnosticCode.too_many_tokens, token_diagnostic.code);
    try std.testing.expectEqual(@as(u32, 1), token_diagnostic.span.start);
    try std.testing.expect(token_diagnostic.span.isEmpty());
}

test "empty input produces only end of input" {
    var result = try lexAlloc(std.testing.allocator, "", .{});
    defer result.deinit(std.testing.allocator);
    const tokens = try expectTokens(result);

    try expectKinds(&.{.end_of_input}, tokens);
}

fn exerciseAllocationFailures(allocator: Allocator) !void {
    var result = try lexAlloc(allocator, "\\frac{α_1}{2.5} + \\sqrt{x}", .{});
    defer result.deinit(allocator);
    _ = try expectTokens(result);
}

test "lexer cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

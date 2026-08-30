//! Allocator-owned source and lexical document storage.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Diagnostic = @import("diagnostic.zig").Diagnostic;
const Limits = @import("limits.zig").Limits;
const lexer = @import("lexer.zig");
const Token = @import("token.zig").Token;

/// Owns an expression source copy and the tokens whose spans index that copy.
/// Callers may borrow source and token slices until `deinit`.
pub const Document = struct {
    allocator: Allocator,
    source_bytes: []u8,
    token_items: []Token,

    pub fn deinit(document: *Document) void {
        document.allocator.free(document.token_items);
        document.allocator.free(document.source_bytes);
        document.* = undefined;
    }

    pub fn source(document: Document) []const u8 {
        return document.source_bytes;
    }

    pub fn tokens(document: Document) []const Token {
        return document.token_items;
    }

    pub fn tokenCount(document: Document) usize {
        return document.token_items.len;
    }

    pub fn tokenLexeme(document: Document, index: usize) ?[]const u8 {
        if (index >= document.token_items.len) return null;
        return document.token_items[index].lexeme(document.source_bytes);
    }
};

pub const CreateResult = union(enum) {
    document: Document,
    diagnostic: Diagnostic,

    /// Releases a successful document. Diagnostic results own no memory.
    pub fn deinit(result: *CreateResult) void {
        switch (result.*) {
            .document => |*document| document.deinit(),
            .diagnostic => {},
        }
        result.* = undefined;
    }
};

/// Tokenizes an expression, copies its source, and adopts both allocations into
/// one document. Source diagnostics are returned without owned state.
pub fn create(
    allocator: Allocator,
    source: []const u8,
    limits: Limits,
) Allocator.Error!CreateResult {
    const lexed = try lexer.lexAlloc(allocator, source, limits);
    return switch (lexed) {
        .diagnostic => |failure| .{ .diagnostic = failure },
        .tokens => |tokens| document: {
            errdefer allocator.free(tokens);
            const source_copy = try allocator.dupe(u8, source);
            break :document .{ .document = .{
                .allocator = allocator,
                .source_bytes = source_copy,
                .token_items = tokens,
            } };
        },
    };
}

fn expectDocument(result: CreateResult) !Document {
    return switch (result) {
        .document => |document| document,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

test "document owns copied source and tokens" {
    var input = [_]u8{ 'x', '_', '1' };
    var result = try create(std.testing.allocator, &input, .{});
    defer result.deinit();
    const document = try expectDocument(result);

    input[0] = 'y';

    try std.testing.expectEqualStrings("x_1", document.source());
    try std.testing.expectEqual(@as(usize, 4), document.tokenCount());
    try std.testing.expectEqualStrings("x", document.tokenLexeme(0).?);
    try std.testing.expectEqualStrings("_", document.tokenLexeme(1).?);
    try std.testing.expectEqualStrings("1", document.tokenLexeme(2).?);
    try std.testing.expectEqualStrings("", document.tokenLexeme(3).?);
    try std.testing.expectEqual(@as(?[]const u8, null), document.tokenLexeme(4));
}

test "empty source creates an owned document" {
    var result = try create(std.testing.allocator, "", .{});
    defer result.deinit();
    const document = try expectDocument(result);

    try std.testing.expectEqualStrings("", document.source());
    try std.testing.expectEqual(@as(usize, 1), document.tokens().len);
    try std.testing.expectEqualStrings("", document.tokenLexeme(0).?);
}

test "source diagnostics own no document memory" {
    var result = try create(std.testing.allocator, "x", .{
        .max_source_bytes = 0,
    });
    defer result.deinit();

    const failure = switch (result) {
        .diagnostic => |diagnostic| diagnostic,
        .document => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(@import("diagnostic.zig").Code.source_too_long, failure.code);
}

test "token limits propagate without a partial document" {
    var result = try create(std.testing.allocator, "x", .{
        .max_tokens = 1,
    });
    defer result.deinit();

    const failure = switch (result) {
        .diagnostic => |diagnostic| diagnostic,
        .document => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(@import("diagnostic.zig").Code.too_many_tokens, failure.code);
}

fn exerciseAllocationFailures(allocator: Allocator) !void {
    var result = try create(allocator, "\\frac{α_1}{2.5} + \\sqrt{x}", .{});
    defer result.deinit();
    _ = try expectDocument(result);
}

test "document creation cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

//! Restricted, allocator-owned `\newcommand` declaration parsing.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const macro_expander = @import("macro_expander.zig");
const limits_module = @import("limits.zig");
const Span = @import("diagnostic.zig").Span;

const Definition = macro_expander.Definition;
const Limits = limits_module.Limits;

/// Stable machine-readable declaration diagnostic codes.
pub const DiagnosticCode = enum(u8) {
    source_too_long = 1,
    invalid_utf8 = 2,
    expected_newcommand = 3,
    expected_macro_name = 4,
    invalid_argument_count = 5,
    expected_replacement = 6,
    unclosed_replacement = 7,
    too_many_definitions = 8,
};

pub const Diagnostic = struct {
    code: DiagnosticCode,
    span: Span,
};

/// Owns one copy of the declaration source. Definition names and replacements
/// borrow from that copy and remain valid until `deinit`.
pub const Declarations = struct {
    allocator: Allocator,
    source_bytes: []u8,
    definitions: []Definition,

    pub fn deinit(declarations: *Declarations) void {
        declarations.allocator.free(declarations.definitions);
        declarations.allocator.free(declarations.source_bytes);
        declarations.* = undefined;
    }

    pub fn source(declarations: Declarations) []const u8 {
        return declarations.source_bytes;
    }
};

pub const Result = union(enum) {
    declarations: Declarations,
    diagnostic: Diagnostic,

    pub fn deinit(result: *Result) void {
        switch (result.*) {
            .declarations => |*declarations| declarations.deinit(),
            .diagnostic => {},
        }
        result.* = undefined;
    }
};

pub fn parseAlloc(
    allocator: Allocator,
    input: []const u8,
    limits: Limits,
) Allocator.Error!Result {
    if (input.len > @as(usize, limits.max_source_bytes)) {
        return .{ .diagnostic = .{
            .code = .source_too_long,
            .span = Span.point(limits.max_source_bytes),
        } };
    }
    if (firstInvalidUtf8Span(input)) |span| {
        return .{ .diagnostic = .{ .code = .invalid_utf8, .span = span } };
    }

    const source = try allocator.dupe(u8, input);
    var source_owned = true;
    defer if (source_owned) allocator.free(source);
    var definitions: ArrayList(Definition) = .empty;
    defer definitions.deinit(allocator);

    var parser: Parser = .{ .source = source };
    parser.skipTrivia();
    while (!parser.atEnd()) {
        const declaration_start = parser.cursor;
        const definition = parser.parseDefinition() catch {
            return .{ .diagnostic = parser.failure.? };
        };
        if (definitions.items.len >= limits.max_macro_definitions) {
            return .{ .diagnostic = .{
                .code = .too_many_definitions,
                .span = byteSpan(declaration_start, parser.cursor),
            } };
        }
        try definitions.append(allocator, definition);
        parser.skipTrivia();
    }

    const owned_definitions = try definitions.toOwnedSlice(allocator);
    source_owned = false;
    return .{ .declarations = .{
        .allocator = allocator,
        .source_bytes = source,
        .definitions = owned_definitions,
    } };
}

const Parser = struct {
    source: []const u8,
    cursor: usize = 0,
    failure: ?Diagnostic = null,

    const Error = error{InvalidDeclaration};

    fn atEnd(parser: Parser) bool {
        return parser.cursor == parser.source.len;
    }

    fn peek(parser: Parser) ?u8 {
        return if (parser.atEnd()) null else parser.source[parser.cursor];
    }

    fn parseDefinition(parser: *Parser) Error!Definition {
        try parser.expectNewCommand();
        parser.skipTrivia();
        const name = try parser.parseName();
        parser.skipTrivia();
        const argument_count = if (parser.peek() == '[')
            try parser.parseArgumentCount()
        else
            0;
        parser.skipTrivia();
        return .{
            .name = name,
            .replacement = try parser.parseReplacement(),
            .argument_count = argument_count,
        };
    }

    fn skipTrivia(parser: *Parser) void {
        while (!parser.atEnd()) {
            if (std.ascii.isWhitespace(parser.source[parser.cursor])) {
                parser.cursor += 1;
                continue;
            }
            if (parser.source[parser.cursor] != '%') return;
            parser.skipComment();
        }
    }

    fn expectNewCommand(parser: *Parser) Error!void {
        const start = parser.cursor;
        if (parser.peek() != '\\') return parser.failHere(.expected_newcommand);
        parser.cursor += 1;
        while (!parser.atEnd() and std.ascii.isAlphabetic(parser.source[parser.cursor])) {
            parser.cursor += 1;
        }
        if (!std.mem.eql(u8, parser.source[start..parser.cursor], "\\newcommand")) {
            return parser.fail(.expected_newcommand, start, parser.cursor);
        }
    }

    fn parseName(parser: *Parser) Error![]const u8 {
        const start = parser.cursor;
        if (parser.peek() != '{') return parser.failHere(.expected_macro_name);
        parser.cursor += 1;
        parser.skipTrivia();
        if (parser.peek() != '\\') return parser.fail(.expected_macro_name, start, parser.cursor);
        parser.cursor += 1;
        const name_start = parser.cursor;
        while (!parser.atEnd() and std.ascii.isAlphabetic(parser.source[parser.cursor])) {
            parser.cursor += 1;
        }
        if (parser.cursor == name_start) {
            return parser.fail(.expected_macro_name, start, parser.cursor);
        }
        const name = parser.source[name_start..parser.cursor];
        parser.skipTrivia();
        if (parser.peek() != '}') return parser.fail(.expected_macro_name, start, parser.cursor);
        parser.cursor += 1;
        return name;
    }

    fn parseArgumentCount(parser: *Parser) Error!u8 {
        const start = parser.cursor;
        parser.cursor += 1;
        if (parser.atEnd() or parser.source[parser.cursor] < '0' or
            parser.source[parser.cursor] > '9')
        {
            return parser.fail(.invalid_argument_count, start, parser.cursor);
        }
        const count = parser.source[parser.cursor] - '0';
        parser.cursor += 1;
        if (parser.peek() != ']') {
            return parser.fail(.invalid_argument_count, start, parser.cursor);
        }
        parser.cursor += 1;
        return count;
    }

    fn parseReplacement(parser: *Parser) Error![]const u8 {
        const opening = parser.cursor;
        if (parser.peek() != '{') return parser.failHere(.expected_replacement);
        parser.cursor += 1;
        const start = parser.cursor;
        var depth: usize = 1;

        while (!parser.atEnd()) {
            switch (parser.source[parser.cursor]) {
                '\\' => parser.skipControlSequence(),
                '%' => parser.skipComment(),
                '{' => {
                    depth += 1;
                    parser.cursor += 1;
                },
                '}' => {
                    depth -= 1;
                    if (depth == 0) {
                        const replacement = parser.source[start..parser.cursor];
                        parser.cursor += 1;
                        return replacement;
                    }
                    parser.cursor += 1;
                },
                else => parser.cursor += 1,
            }
        }
        return parser.fail(.unclosed_replacement, opening, parser.source.len);
    }

    fn skipControlSequence(parser: *Parser) void {
        parser.cursor += 1;
        if (parser.atEnd()) return;
        if (!std.ascii.isAlphabetic(parser.source[parser.cursor])) {
            parser.cursor += 1;
            return;
        }
        while (!parser.atEnd() and std.ascii.isAlphabetic(parser.source[parser.cursor])) {
            parser.cursor += 1;
        }
    }

    fn skipComment(parser: *Parser) void {
        while (!parser.atEnd() and parser.source[parser.cursor] != '\n') {
            parser.cursor += 1;
        }
    }

    fn failHere(parser: *Parser, code: DiagnosticCode) Error {
        const end = @min(parser.source.len, parser.cursor + 1);
        return parser.fail(code, parser.cursor, end);
    }

    fn fail(parser: *Parser, code: DiagnosticCode, start: usize, end: usize) Error {
        parser.failure = .{ .code = code, .span = byteSpan(start, end) };
        return error.InvalidDeclaration;
    }
};

fn firstInvalidUtf8Span(source: []const u8) ?Span {
    var index: usize = 0;
    while (index < source.len) {
        const sequence_length = std.unicode.utf8ByteSequenceLength(source[index]) catch {
            return byteSpan(index, index + 1);
        };
        const end = @min(source.len, index + sequence_length);
        if (end - index != sequence_length) return byteSpan(index, end);
        _ = std.unicode.utf8Decode(source[index..end]) catch return byteSpan(index, end);
        index = end;
    }
    return null;
}

fn byteSpan(start: usize, end: usize) Span {
    return .{ .start = @intCast(start), .end = @intCast(end) };
}

fn expectDeclarations(result: Result) !Declarations {
    return switch (result) {
        .declarations => |declarations| declarations,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

fn expectDiagnostic(result: Result, code: DiagnosticCode, span: Span) !void {
    const failure = switch (result) {
        .diagnostic => |diagnostic| diagnostic,
        .declarations => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(code, failure.code);
    try std.testing.expectEqual(span, failure.span);
}

test "declaration diagnostic values remain stable" {
    try std.testing.expectEqual(@as(u8, 1), @backingInt(DiagnosticCode.source_too_long));
    try std.testing.expectEqual(@as(u8, 4), @backingInt(DiagnosticCode.expected_macro_name));
    try std.testing.expectEqual(@as(u8, 8), @backingInt(DiagnosticCode.too_many_definitions));
}

test "parses restricted declarations into owned definitions" {
    const input_source =
        \\% Shared macros
        \\\newcommand{\R}{R}
        \\\newcommand { \f } [2] {#1f({#2})}
    ;
    const input = try std.testing.allocator.dupe(u8, input_source);
    defer std.testing.allocator.free(input);
    var result = try parseAlloc(std.testing.allocator, input, .{});
    defer result.deinit();
    const declarations = try expectDeclarations(result);

    input[2] = 'X';
    try std.testing.expectEqualStrings("% Shared macros", declarations.source()[0..15]);
    try std.testing.expectEqual(@as(usize, 2), declarations.definitions.len);
    try std.testing.expectEqualStrings("R", declarations.definitions[0].name);
    try std.testing.expectEqualStrings("R", declarations.definitions[0].replacement);
    try std.testing.expectEqualStrings("f", declarations.definitions[1].name);
    try std.testing.expectEqualStrings("#1f({#2})", declarations.definitions[1].replacement);
    try std.testing.expectEqual(@as(u8, 2), declarations.definitions[1].argument_count);
}

test "replacement scanning handles nested groups escaped braces and comments" {
    var result = try parseAlloc(
        std.testing.allocator,
        \\\newcommand{\wrapped}[1]{{\{#1\}}% a } in a comment
        \\+x}
    ,
        .{},
    );
    defer result.deinit();
    const declarations = try expectDeclarations(result);
    try std.testing.expectEqualStrings(
        "{\\{#1\\}}% a } in a comment\n+x",
        declarations.definitions[0].replacement,
    );
}

test "reports stable declaration syntax diagnostics with spans" {
    const cases = [_]struct {
        source: []const u8,
        code: DiagnosticCode,
        span: Span,
    }{
        .{ .source = "\\def\\x{x}", .code = .expected_newcommand, .span = .{ .start = 0, .end = 4 } },
        .{ .source = "\\newcommand{x}{x}", .code = .expected_macro_name, .span = .{ .start = 11, .end = 12 } },
        .{ .source = "\\newcommand{\\x}[10]{x}", .code = .invalid_argument_count, .span = .{ .start = 15, .end = 17 } },
        .{ .source = "\\newcommand{\\x}", .code = .expected_replacement, .span = .{ .start = 15, .end = 15 } },
        .{ .source = "\\newcommand{\\x}{x", .code = .unclosed_replacement, .span = .{ .start = 15, .end = 17 } },
    };
    for (cases) |case| {
        var result = try parseAlloc(std.testing.allocator, case.source, .{});
        defer result.deinit();
        try expectDiagnostic(result, case.code, case.span);
    }
}

test "declaration source and definition limits are diagnostics" {
    var source_limit = try parseAlloc(std.testing.allocator, "abcd", .{ .max_source_bytes = 3 });
    defer source_limit.deinit();
    try expectDiagnostic(source_limit, .source_too_long, Span.point(3));

    const invalid_utf8 = [_]u8{ 0xf0, 0x28, 0x8c, 0x28 };
    var utf8 = try parseAlloc(std.testing.allocator, &invalid_utf8, .{});
    defer utf8.deinit();
    try expectDiagnostic(utf8, .invalid_utf8, .{ .start = 0, .end = 4 });

    var definition_limit = try parseAlloc(
        std.testing.allocator,
        "\\newcommand{\\a}{a}\\newcommand{\\b}{b}",
        .{ .max_macro_definitions = 1 },
    );
    defer definition_limit.deinit();
    try std.testing.expectEqual(
        DiagnosticCode.too_many_definitions,
        switch (definition_limit) {
            .diagnostic => |failure| failure.code,
            .declarations => return error.ExpectedDiagnostic,
        },
    );
}

fn exerciseAllocationFailures(allocator: Allocator) !void {
    var result = try parseAlloc(
        allocator,
        "\\newcommand{\\f}[2]{#1f(#2)}",
        .{},
    );
    defer result.deinit();
}

test "declaration parsing cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

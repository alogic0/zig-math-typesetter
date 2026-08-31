//! Optional, bounded token-macro expansion with original-source mapping.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const command_registry = @import("command_registry.zig");
const diagnostic = @import("diagnostic.zig");
const lexer = @import("lexer.zig");
const limits_module = @import("limits.zig");
const token = @import("token.zig");

const Counter = limits_module.Counter;
const Diagnostic = diagnostic.Diagnostic;
const Limits = limits_module.Limits;
const Span = diagnostic.Span;
const Token = token.Token;
const TokenKind = token.Kind;

pub const Definition = struct {
    /// A control-word name, with or without its leading backslash.
    name: []const u8,
    replacement: []const u8,
    argument_count: u8 = 0,
};

pub const DefinitionError = error{
    InvalidMacroName,
    DuplicateMacroName,
    BuiltInRedefinition,
    TooManyMacroDefinitions,
    TooManyMacroArguments,
    InvalidMacroReplacement,
};

pub const InitError = Allocator.Error || DefinitionError;

const ReplacementPart = union(enum) {
    literal: Token,
    argument: u8,
};

const CompiledDefinition = struct {
    name: []u8,
    argument_count: u8,
    replacement_source: []u8,
    replacement_tokens: []Token,
    parts: []ReplacementPart,

    fn deinit(definition: *CompiledDefinition, allocator: Allocator) void {
        allocator.free(definition.parts);
        allocator.free(definition.replacement_tokens);
        allocator.free(definition.replacement_source);
        allocator.free(definition.name);
        definition.* = undefined;
    }
};

/// Owns validated macro names, replacement text, and compiled replacement
/// tokens. Expansion counters are local to each expression.
pub const Session = struct {
    allocator: Allocator,
    definitions: []CompiledDefinition,

    pub fn init(
        allocator: Allocator,
        definitions: []const Definition,
        limits: Limits,
    ) InitError!Session {
        if (definitions.len > limits.max_macro_definitions) {
            return error.TooManyMacroDefinitions;
        }
        const compiled = try allocator.alloc(CompiledDefinition, definitions.len);
        errdefer allocator.free(compiled);
        var initialized: usize = 0;
        errdefer for (compiled[0..initialized]) |*definition| definition.deinit(allocator);

        for (definitions, 0..) |definition, index| {
            compiled[index] = try compileDefinition(
                allocator,
                definition,
                compiled[0..initialized],
                limits,
            );
            initialized += 1;
        }
        return .{ .allocator = allocator, .definitions = compiled };
    }

    pub fn deinit(session: *Session) void {
        for (session.definitions) |*definition| definition.deinit(session.allocator);
        session.allocator.free(session.definitions);
        session.* = undefined;
    }

    fn find(session: Session, name: []const u8) ?*const CompiledDefinition {
        for (session.definitions) |*definition| {
            if (std.mem.eql(u8, name, definition.name)) return definition;
        }
        return null;
    }
};

pub const Expanded = struct {
    allocator: Allocator,
    source_bytes: []u8,
    origins: []Span,

    pub fn deinit(expanded: *Expanded) void {
        expanded.allocator.free(expanded.origins);
        expanded.allocator.free(expanded.source_bytes);
        expanded.* = undefined;
    }

    pub fn source(expanded: Expanded) []const u8 {
        return expanded.source_bytes;
    }

    pub fn takeOrigins(expanded: *Expanded) []Span {
        const origins = expanded.origins;
        expanded.origins = &.{};
        return origins;
    }

    pub fn mapDiagnostic(expanded: Expanded, failure: Diagnostic, original_len: usize) Diagnostic {
        if (expanded.origins.len == 0 or failure.span.start >= expanded.origins.len) {
            const point: u32 = @intCast(original_len);
            return .{ .code = failure.code, .span = Span.point(point) };
        }

        const start: usize = @intCast(failure.span.start);
        if (failure.span.isEmpty()) {
            return .{ .code = failure.code, .span = expanded.origins[start] };
        }
        const requested_end: usize = @intCast(failure.span.end);
        const end = @min(requested_end, expanded.origins.len);
        var mapped = expanded.origins[start];
        for (expanded.origins[start + 1 .. end]) |origin| {
            mapped.start = @min(mapped.start, origin.start);
            mapped.end = @max(mapped.end, origin.end);
        }
        return .{ .code = failure.code, .span = mapped };
    }
};

pub const Result = union(enum) {
    output: Expanded,
    diagnostic: Diagnostic,

    pub fn deinit(result: *Result) void {
        switch (result.*) {
            .output => |*expanded| expanded.deinit(),
            .diagnostic => {},
        }
        result.* = undefined;
    }
};

const Piece = struct {
    kind: TokenKind,
    bytes: []const u8,
    origin: Span,
};

const Expander = struct {
    allocator: Allocator,
    session: *const Session,
    limits: Limits,
    expansion_count: Counter,
    output_count: Counter,
    output: ArrayList(Piece) = .empty,
    failure: ?Diagnostic = null,

    const Error = Allocator.Error || error{ExpansionFailure};

    fn deinit(expander: *Expander) void {
        expander.output.deinit(expander.allocator);
    }

    fn expandSequence(expander: *Expander, input: []const Piece, depth: u16) Error!void {
        var cursor: usize = 0;
        while (cursor < input.len) {
            const piece = input[cursor];
            const definition = expander.definitionFor(piece) orelse {
                try expander.appendOutput(piece);
                cursor += 1;
                continue;
            };

            expander.expansion_count.consume(1) catch {
                return expander.fail(.too_many_expansions, piece.origin);
            };
            if (depth >= expander.limits.max_macro_depth) {
                return expander.fail(.macro_recursion_too_deep, piece.origin);
            }

            var arguments: [9][]const Piece = undefined;
            var argument_cursor = cursor + 1;
            for (0..definition.argument_count) |argument_index| {
                const argument = try expander.readArgument(input, argument_cursor, piece.origin);
                arguments[argument_index] = argument.pieces;
                argument_cursor = argument.next;
            }

            var replacement: ArrayList(Piece) = .empty;
            defer replacement.deinit(expander.allocator);
            for (definition.parts) |part| switch (part) {
                .literal => |replacement_token| try replacement.append(expander.allocator, .{
                    .kind = replacement_token.kind,
                    .bytes = replacement_token.lexeme(definition.replacement_source).?,
                    .origin = piece.origin,
                }),
                .argument => |argument_index| try replacement.appendSlice(
                    expander.allocator,
                    arguments[argument_index],
                ),
            };
            try expander.expandSequence(replacement.items, depth + 1);
            cursor = argument_cursor;
        }
    }

    fn definitionFor(expander: Expander, piece: Piece) ?*const CompiledDefinition {
        if (piece.kind != .control_word) return null;
        if (piece.bytes.len < 2 or piece.bytes[0] != '\\') return null;
        return expander.session.find(piece.bytes[1..]);
    }

    const Argument = struct {
        pieces: []const Piece,
        next: usize,
    };

    fn readArgument(
        expander: *Expander,
        input: []const Piece,
        initial_cursor: usize,
        invocation: Span,
    ) Error!Argument {
        var cursor = initial_cursor;
        while (cursor < input.len and isIgnored(input[cursor].kind)) cursor += 1;
        if (cursor == input.len) {
            return expander.fail(.missing_argument, Span.point(invocation.end));
        }
        if (input[cursor].kind != .open_group) {
            return .{ .pieces = input[cursor .. cursor + 1], .next = cursor + 1 };
        }

        const opening = input[cursor];
        const start = cursor + 1;
        cursor = start;
        var group_depth: u32 = 1;
        while (cursor < input.len) : (cursor += 1) {
            switch (input[cursor].kind) {
                .open_group => group_depth += 1,
                .close_group => {
                    group_depth -= 1;
                    if (group_depth == 0) {
                        return .{ .pieces = input[start..cursor], .next = cursor + 1 };
                    }
                },
                else => {},
            }
        }
        return expander.fail(.unclosed_group, opening.origin);
    }

    fn appendOutput(expander: *Expander, piece: Piece) Error!void {
        expander.output_count.consume(1) catch {
            return expander.fail(.too_many_expanded_tokens, piece.origin);
        };
        try expander.output.append(expander.allocator, piece);
    }

    fn fail(expander: *Expander, code: diagnostic.Code, span: Span) error{ExpansionFailure} {
        expander.failure = .{ .code = code, .span = span };
        return error.ExpansionFailure;
    }
};

pub fn expandAlloc(
    allocator: Allocator,
    source: []const u8,
    session: *const Session,
    limits: Limits,
) Allocator.Error!Result {
    var lexed = try lexer.lexAlloc(allocator, source, limits);
    defer lexed.deinit(allocator);
    const source_tokens = switch (lexed) {
        .diagnostic => |failure| return .{ .diagnostic = failure },
        .tokens => |tokens| tokens,
    };

    var input: ArrayList(Piece) = .empty;
    defer input.deinit(allocator);
    for (source_tokens[0 .. source_tokens.len - 1]) |source_token| {
        try input.append(allocator, .{
            .kind = source_token.kind,
            .bytes = source_token.lexeme(source).?,
            .origin = source_token.span,
        });
    }

    var expander: Expander = .{
        .allocator = allocator,
        .session = session,
        .limits = limits,
        .expansion_count = Counter.init(limits.max_macro_expansions),
        .output_count = Counter.init(limits.max_expanded_tokens),
    };
    defer expander.deinit();
    expander.expandSequence(input.items, 0) catch |err| switch (err) {
        error.ExpansionFailure => return .{ .diagnostic = expander.failure.? },
        error.OutOfMemory => return error.OutOfMemory,
    };
    expander.output_count.consume(1) catch {
        return .{ .diagnostic = .{
            .code = .too_many_expanded_tokens,
            .span = Span.point(@intCast(source.len)),
        } };
    };
    return serialize(
        allocator,
        expander.output.items,
        expander.output_count.used,
        limits.max_expanded_tokens,
        limits.max_expanded_bytes,
    );
}

fn serialize(
    allocator: Allocator,
    pieces: []const Piece,
    initial_token_count: u32,
    maximum_tokens: u32,
    maximum_bytes: u32,
) Allocator.Error!Result {
    var source: ArrayList(u8) = .empty;
    defer source.deinit(allocator);
    var origins: ArrayList(Span) = .empty;
    defer origins.deinit(allocator);
    var previous: ?Piece = null;
    var token_count = Counter{ .used = initial_token_count, .maximum = maximum_tokens };

    for (pieces) |piece| {
        if (previous) |prior| {
            if (needsSeparator(prior, piece)) {
                token_count.consume(1) catch return .{ .diagnostic = .{
                    .code = .too_many_expanded_tokens,
                    .span = piece.origin,
                } };
                if (source.items.len >= maximum_bytes) return .{ .diagnostic = .{
                    .code = .too_many_expanded_bytes,
                    .span = piece.origin,
                } };
                try source.append(allocator, ' ');
                try origins.append(allocator, piece.origin);
            }
        }
        if (piece.bytes.len > maximum_bytes - source.items.len) return .{ .diagnostic = .{
            .code = .too_many_expanded_bytes,
            .span = piece.origin,
        } };
        try source.appendSlice(allocator, piece.bytes);
        for (piece.bytes) |_| try origins.append(allocator, piece.origin);
        previous = piece;
    }

    const source_bytes = try source.toOwnedSlice(allocator);
    errdefer allocator.free(source_bytes);
    const origin_spans = try origins.toOwnedSlice(allocator);
    return .{ .output = .{
        .allocator = allocator,
        .source_bytes = source_bytes,
        .origins = origin_spans,
    } };
}

fn needsSeparator(previous: Piece, current: Piece) bool {
    if (previous.kind == .control_word and current.bytes.len > 0 and
        std.ascii.isAlphabetic(current.bytes[0])) return true;
    if (previous.kind == .number and current.bytes.len > 0 and
        (std.ascii.isDigit(current.bytes[0]) or current.bytes[0] == '.')) return true;
    return previous.kind == .control_symbol and std.mem.eql(u8, previous.bytes, "\\");
}

fn isIgnored(kind: TokenKind) bool {
    return kind == .whitespace or kind == .comment;
}

fn compileDefinition(
    allocator: Allocator,
    definition: Definition,
    previous: []const CompiledDefinition,
    limits: Limits,
) InitError!CompiledDefinition {
    if (definition.argument_count > 9) return error.TooManyMacroArguments;
    const canonical_name = canonicalName(definition.name) orelse return error.InvalidMacroName;
    if (command_registry.lookup(canonical_name) != null) return error.BuiltInRedefinition;
    for (previous) |existing| {
        if (std.mem.eql(u8, canonical_name, existing.name)) return error.DuplicateMacroName;
    }

    const name = try allocator.dupe(u8, canonical_name);
    errdefer allocator.free(name);
    const replacement_source = try allocator.dupe(u8, definition.replacement);
    errdefer allocator.free(replacement_source);

    var replacement_limits = limits;
    replacement_limits.max_source_bytes = limits.max_expanded_bytes;
    replacement_limits.max_tokens = limits.max_expanded_tokens;
    var lexed = try lexer.lexAlloc(allocator, replacement_source, replacement_limits);
    const replacement_tokens = switch (lexed) {
        .diagnostic => {
            lexed.deinit(allocator);
            return error.InvalidMacroReplacement;
        },
        .tokens => |tokens| tokens,
    };
    errdefer allocator.free(replacement_tokens);

    var parts: ArrayList(ReplacementPart) = .empty;
    defer parts.deinit(allocator);
    var cursor: usize = 0;
    while (cursor < replacement_tokens.len - 1) {
        const replacement_token = replacement_tokens[cursor];
        const lexeme = replacement_token.lexeme(replacement_source).?;
        if (replacement_token.kind == .character and std.mem.eql(u8, lexeme, "#")) {
            if (cursor + 1 >= replacement_tokens.len - 1) return error.InvalidMacroReplacement;
            const following = replacement_tokens[cursor + 1];
            const following_lexeme = following.lexeme(replacement_source).?;
            if (following.kind == .character and std.mem.eql(u8, following_lexeme, "#")) {
                try parts.append(allocator, .{ .literal = replacement_token });
                cursor += 2;
                continue;
            }
            if (following.kind != .number or following_lexeme.len != 1 or
                following_lexeme[0] < '1' or following_lexeme[0] > '9')
            {
                return error.InvalidMacroReplacement;
            }
            const argument_index = following_lexeme[0] - '1';
            if (argument_index >= definition.argument_count) return error.InvalidMacroReplacement;
            try parts.append(allocator, .{ .argument = argument_index });
            cursor += 2;
            continue;
        }
        try parts.append(allocator, .{ .literal = replacement_token });
        cursor += 1;
    }

    return .{
        .name = name,
        .argument_count = definition.argument_count,
        .replacement_source = replacement_source,
        .replacement_tokens = replacement_tokens,
        .parts = try parts.toOwnedSlice(allocator),
    };
}

fn canonicalName(name: []const u8) ?[]const u8 {
    const value = if (name.len > 0 and name[0] == '\\') name[1..] else name;
    if (value.len == 0) return null;
    for (value) |byte| if (!std.ascii.isAlphabetic(byte)) return null;
    return value;
}

fn expectOutput(result: Result) !Expanded {
    return switch (result) {
        .output => |output| output,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

test "generic macros substitute grouped and single-token arguments" {
    var session = try Session.init(std.testing.allocator, &.{.{
        .name = "\\f",
        .replacement = "#1f(#2)",
        .argument_count = 2,
    }}, .{});
    defer session.deinit();
    var result = try expandAlloc(
        std.testing.allocator,
        "\\f\\relax{x}+\\f\\hat\\xi",
        &session,
        .{},
    );
    defer result.deinit();
    const output = try expectOutput(result);
    try std.testing.expectEqualStrings("\\relax f(x)+\\hat f(\\xi)", output.source());
}

test "nested macros expand and limits return source diagnostics" {
    var session = try Session.init(std.testing.allocator, &.{
        .{ .name = "a", .replacement = "\\b" },
        .{ .name = "b", .replacement = "x" },
    }, .{});
    defer session.deinit();
    var nested_result = try expandAlloc(std.testing.allocator, "1+\\a", &session, .{});
    defer nested_result.deinit();
    const nested = try expectOutput(nested_result);
    try std.testing.expectEqualStrings("1+x", nested.source());

    var limited_result = try expandAlloc(std.testing.allocator, "\\a", &session, .{
        .max_macro_expansions = 1,
    });
    defer limited_result.deinit();
    const failure = switch (limited_result) {
        .diagnostic => |value| value,
        .output => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(diagnostic.Code.too_many_expansions, failure.code);
    try std.testing.expectEqual(Span{ .start = 0, .end = 2 }, failure.span);
}

test "recursive macros stop at the configured depth" {
    var session = try Session.init(std.testing.allocator, &.{.{
        .name = "loop",
        .replacement = "\\loop",
    }}, .{});
    defer session.deinit();
    var result = try expandAlloc(std.testing.allocator, "\\loop", &session, .{
        .max_macro_depth = 2,
    });
    defer result.deinit();
    const failure = switch (result) {
        .diagnostic => |value| value,
        .output => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(diagnostic.Code.macro_recursion_too_deep, failure.code);
}

test "expanded token byte and argument limits are independent" {
    var session = try Session.init(std.testing.allocator, &.{
        .{ .name = "triple", .replacement = "x+y" },
        .{ .name = "pair", .replacement = "#1+#2", .argument_count = 2 },
    }, .{});
    defer session.deinit();

    var token_result = try expandAlloc(std.testing.allocator, "\\triple", &session, .{
        .max_expanded_tokens = 3,
    });
    defer token_result.deinit();
    try std.testing.expectEqual(
        diagnostic.Code.too_many_expanded_tokens,
        switch (token_result) {
            .diagnostic => |failure| failure.code,
            .output => return error.ExpectedDiagnostic,
        },
    );

    var boundary_session = try Session.init(std.testing.allocator, &.{.{
        .name = "accent",
        .replacement = "#1x",
        .argument_count = 1,
    }}, .{});
    defer boundary_session.deinit();
    var boundary_result = try expandAlloc(std.testing.allocator, "\\accent\\hat", &boundary_session, .{
        .max_expanded_tokens = 3,
    });
    defer boundary_result.deinit();
    try std.testing.expectEqual(
        diagnostic.Code.too_many_expanded_tokens,
        switch (boundary_result) {
            .diagnostic => |failure| failure.code,
            .output => return error.ExpectedDiagnostic,
        },
    );

    var byte_result = try expandAlloc(std.testing.allocator, "\\triple", &session, .{
        .max_expanded_bytes = 2,
    });
    defer byte_result.deinit();
    try std.testing.expectEqual(
        diagnostic.Code.too_many_expanded_bytes,
        switch (byte_result) {
            .diagnostic => |failure| failure.code,
            .output => return error.ExpectedDiagnostic,
        },
    );

    var argument_result = try expandAlloc(std.testing.allocator, "\\pair{x}", &session, .{});
    defer argument_result.deinit();
    const argument_failure = switch (argument_result) {
        .diagnostic => |failure| failure,
        .output => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(diagnostic.Code.missing_argument, argument_failure.code);
    try std.testing.expectEqual(Span.point(5), argument_failure.span);
}

test "definition validation rejects collisions and malformed placeholders" {
    try std.testing.expectError(error.BuiltInRedefinition, Session.init(
        std.testing.allocator,
        &.{.{ .name = "frac", .replacement = "x" }},
        .{},
    ));
    try std.testing.expectError(error.InvalidMacroReplacement, Session.init(
        std.testing.allocator,
        &.{.{ .name = "f", .replacement = "#2", .argument_count = 1 }},
        .{},
    ));
    try std.testing.expectError(error.TooManyMacroDefinitions, Session.init(
        std.testing.allocator,
        &.{.{ .name = "f", .replacement = "x" }},
        .{ .max_macro_definitions = 0 },
    ));
}

fn exerciseAllocationFailures(allocator: Allocator) !void {
    var session = try Session.init(allocator, &.{.{
        .name = "f",
        .replacement = "#1f(#2)",
        .argument_count = 2,
    }}, .{});
    defer session.deinit();
    var result = try expandAlloc(allocator, "\\f\\hat{\\xi}", &session, .{});
    defer result.deinit();
}

test "session creation and expansion clean up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

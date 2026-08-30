//! Parser from source-spanned tokens to the semantic expression tree.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const ast = @import("ast.zig");
const diagnostic = @import("diagnostic.zig");
const document = @import("document.zig");
const limits_module = @import("limits.zig");
const token = @import("token.zig");

const Counter = limits_module.Counter;
const Diagnostic = diagnostic.Diagnostic;
const DiagnosticCode = diagnostic.Code;
const LexicalDocument = document.Document;
const Limits = limits_module.Limits;
const Node = ast.Node;
const NodeIndex = ast.NodeIndex;
const Span = diagnostic.Span;
const Token = token.Token;

pub const ParsedDocument = struct {
    lexical: LexicalDocument,
    syntax_tree: ast.Tree,

    pub fn deinit(parsed: *ParsedDocument) void {
        parsed.syntax_tree.deinit();
        parsed.lexical.deinit();
        parsed.* = undefined;
    }

    pub fn source(parsed: ParsedDocument) []const u8 {
        return parsed.lexical.source();
    }

    pub fn tree(parsed: *const ParsedDocument) *const ast.Tree {
        return &parsed.syntax_tree;
    }
};

pub const Result = union(enum) {
    document: ParsedDocument,
    diagnostic: Diagnostic,

    /// Releases a successful parsed document. Diagnostic results own no memory.
    pub fn deinit(result: *Result) void {
        switch (result.*) {
            .document => |*parsed| parsed.deinit(),
            .diagnostic => {},
        }
        result.* = undefined;
    }
};

const TreeResult = union(enum) {
    tree: ast.Tree,
    diagnostic: Diagnostic,
};

const ParseFailure = error{ParseFailure};
const ParseError = Allocator.Error || ParseFailure;

const Parser = struct {
    allocator: Allocator,
    tokens: []const Token,
    limits: Limits,
    cursor: usize = 0,
    nodes: ArrayList(Node) = .empty,
    child_indices: ArrayList(NodeIndex) = .empty,
    node_count: Counter,
    failure: ?Diagnostic = null,

    fn init(allocator: Allocator, tokens: []const Token, limits: Limits) Parser {
        return .{
            .allocator = allocator,
            .tokens = tokens,
            .limits = limits,
            .node_count = Counter.init(limits.max_nodes),
        };
    }

    fn deinit(parser: *Parser) void {
        parser.child_indices.deinit(parser.allocator);
        parser.nodes.deinit(parser.allocator);
    }

    fn buildTree(parser: *Parser) ParseError!ast.Tree {
        const root = try parser.parseRow(0, 0, null);
        const nodes = try parser.nodes.toOwnedSlice(parser.allocator);
        errdefer parser.allocator.free(nodes);
        const children = try parser.child_indices.toOwnedSlice(parser.allocator);
        return ast.Tree.initOwned(parser.allocator, nodes, children, root);
    }

    fn parseRow(
        parser: *Parser,
        depth: u16,
        start: u32,
        opening_group: ?Span,
    ) ParseError!NodeIndex {
        var children: ArrayList(NodeIndex) = .empty;
        defer children.deinit(parser.allocator);

        while (true) {
            const current_token = parser.current();
            switch (current_token.kind) {
                .end_of_input => {
                    if (opening_group) |opening| {
                        return parser.fail(.unclosed_group, opening);
                    }
                    return parser.finishRow(&children, .{ .start = start, .end = current_token.span.start });
                },
                .close_group => {
                    if (opening_group == null) {
                        return parser.fail(.unexpected_token, current_token.span);
                    }
                    return parser.finishRow(&children, .{ .start = start, .end = current_token.span.start });
                },
                .whitespace, .comment => parser.cursor += 1,
                else => try children.append(parser.allocator, try parser.parseAtom(depth)),
            }
        }
    }

    fn parseAtom(parser: *Parser, depth: u16) ParseError!NodeIndex {
        const current_token = parser.current();
        return switch (current_token.kind) {
            .identifier, .unicode_scalar => parser.consumeLeaf(.identifier),
            .number => parser.consumeLeaf(.number),
            .operator => parser.consumeLeaf(.operator),
            .punctuation => parser.consumeLeaf(.punctuation),
            .open_group => parser.parseGroup(depth),
            .control_word, .control_symbol => parser.fail(.unknown_command, current_token.span),
            else => parser.fail(.unexpected_token, current_token.span),
        };
    }

    fn parseGroup(parser: *Parser, depth: u16) ParseError!NodeIndex {
        const opening = parser.current();
        if (depth >= parser.limits.max_nesting_depth) {
            return parser.fail(.nesting_too_deep, opening.span);
        }
        parser.cursor += 1;

        const body = try parser.parseRow(depth + 1, opening.span.end, opening.span);
        const closing = parser.current();
        std.debug.assert(closing.kind == .close_group);
        parser.cursor += 1;
        return parser.addNode(.{
            .span = .{ .start = opening.span.start, .end = closing.span.end },
            .data = .{ .group = body },
        });
    }

    fn consumeLeaf(parser: *Parser, data: ast.Data) ParseError!NodeIndex {
        const current_token = parser.current();
        parser.cursor += 1;
        return parser.addNode(.{ .span = current_token.span, .data = data });
    }

    fn finishRow(
        parser: *Parser,
        children: *ArrayList(NodeIndex),
        span: Span,
    ) ParseError!NodeIndex {
        const start: u32 = @intCast(parser.child_indices.items.len);
        const len: u32 = @intCast(children.items.len);
        try parser.child_indices.appendSlice(parser.allocator, children.items);
        return parser.addNode(.{
            .span = span,
            .data = .{ .row = .{ .start = start, .len = len } },
        });
    }

    fn addNode(parser: *Parser, node: Node) ParseError!NodeIndex {
        parser.node_count.consume(1) catch {
            return parser.fail(.too_many_nodes, node.span);
        };
        const index: NodeIndex = @intCast(parser.nodes.items.len);
        try parser.nodes.append(parser.allocator, node);
        return index;
    }

    fn fail(parser: *Parser, code: DiagnosticCode, span: Span) ParseFailure {
        parser.failure = .{ .code = code, .span = span };
        return error.ParseFailure;
    }

    fn current(parser: Parser) Token {
        std.debug.assert(parser.cursor < parser.tokens.len);
        return parser.tokens[parser.cursor];
    }
};

/// Copies and tokenizes one expression, then builds its initial semantic tree.
/// The successful result owns all source, token, node, and child-index storage.
pub fn parseAlloc(
    allocator: Allocator,
    source: []const u8,
    limits: Limits,
) Allocator.Error!Result {
    const lexical_result = try document.create(allocator, source, limits);
    switch (lexical_result) {
        .diagnostic => |failure| return .{ .diagnostic = failure },
        .document => |lexical_value| {
            var lexical = lexical_value;
            errdefer lexical.deinit();

            const tree_result = try parseTokensAlloc(allocator, lexical.tokens(), limits);
            return switch (tree_result) {
                .diagnostic => |failure| diagnostic_result: {
                    lexical.deinit();
                    break :diagnostic_result .{ .diagnostic = failure };
                },
                .tree => |tree| .{ .document = .{
                    .lexical = lexical,
                    .syntax_tree = tree,
                } },
            };
        },
    }
}

fn parseTokensAlloc(
    allocator: Allocator,
    tokens: []const Token,
    limits: Limits,
) Allocator.Error!TreeResult {
    var parser = Parser.init(allocator, tokens, limits);
    defer parser.deinit();

    const tree = parser.buildTree() catch |err| switch (err) {
        error.ParseFailure => return .{ .diagnostic = parser.failure.? },
        error.OutOfMemory => return error.OutOfMemory,
    };
    return .{ .tree = tree };
}

fn expectParsed(result: Result) !ParsedDocument {
    return switch (result) {
        .document => |parsed| parsed,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

fn expectDiagnostic(result: Result, code: DiagnosticCode, span: Span) !void {
    const failure = switch (result) {
        .diagnostic => |diagnostic_value| diagnostic_value,
        .document => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(code, failure.code);
    try std.testing.expectEqual(span, failure.span);
}

fn expectData(comptime tag: std.meta.Tag(ast.Data), node: *const Node) !void {
    try std.testing.expectEqual(tag, std.meta.activeTag(node.data));
}

test "parses leaf atoms into a root row" {
    var result = try parseAlloc(std.testing.allocator, "ab 12+α,", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();

    try std.testing.expectEqualStrings("ab 12+α,", parsed.source());
    try std.testing.expectEqual(@as(usize, 7), tree.nodeCount());
    const root = tree.node(tree.root()).?;
    try expectData(.row, root);
    try std.testing.expectEqual(Span{ .start = 0, .end = 9 }, root.span);
    const children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqualSlices(NodeIndex, &.{ 0, 1, 2, 3, 4, 5 }, children);
    try expectData(.identifier, tree.node(children[0]).?);
    try expectData(.identifier, tree.node(children[1]).?);
    try expectData(.number, tree.node(children[2]).?);
    try expectData(.operator, tree.node(children[3]).?);
    try expectData(.identifier, tree.node(children[4]).?);
    try expectData(.punctuation, tree.node(children[5]).?);
}

test "parses nested groups with source spans" {
    var result = try parseAlloc(std.testing.allocator, "a{b+c}d", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();

    const root_children = tree.rowChildren(tree.root()).?;
    try std.testing.expectEqualSlices(NodeIndex, &.{ 0, 5, 6 }, root_children);
    const group = tree.node(root_children[1]).?;
    try expectData(.group, group);
    try std.testing.expectEqual(Span{ .start = 1, .end = 6 }, group.span);
    const body = switch (group.data) {
        .group => |index| index,
        else => unreachable,
    };
    try std.testing.expectEqualSlices(NodeIndex, &.{ 1, 2, 3 }, tree.rowChildren(body).?);
    try std.testing.expectEqual(Span{ .start = 2, .end = 5 }, tree.node(body).?.span);
}

test "parsed document keeps source and tree lifetimes together" {
    var input = [_]u8{ 'x', '+', '1' };
    var result = try parseAlloc(std.testing.allocator, &input, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);

    input[0] = 'y';
    try std.testing.expectEqualStrings("x+1", parsed.source());
    try std.testing.expectEqual(@as(usize, 4), parsed.tree().nodeCount());
}

test "ignores whitespace and comments while preserving row span" {
    const source = "  x % ignored\n + 1  ";
    var result = try parseAlloc(std.testing.allocator, source, .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const tree = parsed.tree();

    try std.testing.expectEqual(@as(usize, 3), tree.rowChildren(tree.root()).?.len);
    try std.testing.expectEqual(Span{ .start = 0, .end = source.len }, tree.node(tree.root()).?.span);
}

test "reports structural and deferred syntax diagnostics" {
    var unexpected_close = try parseAlloc(std.testing.allocator, "x}", .{});
    defer unexpected_close.deinit();
    try expectDiagnostic(unexpected_close, .unexpected_token, .{ .start = 1, .end = 2 });

    var unclosed_group = try parseAlloc(std.testing.allocator, "x{y", .{});
    defer unclosed_group.deinit();
    try expectDiagnostic(unclosed_group, .unclosed_group, .{ .start = 1, .end = 2 });

    var unknown_command = try parseAlloc(std.testing.allocator, "\\frac", .{});
    defer unknown_command.deinit();
    try expectDiagnostic(unknown_command, .unknown_command, .{ .start = 0, .end = 5 });

    var deferred_script = try parseAlloc(std.testing.allocator, "x^2", .{});
    defer deferred_script.deinit();
    try expectDiagnostic(deferred_script, .unexpected_token, .{ .start = 1, .end = 2 });
}

test "checks nesting and node limits" {
    var exact_depth = try parseAlloc(std.testing.allocator, "{x}", .{
        .max_nesting_depth = 1,
    });
    defer exact_depth.deinit();
    _ = try expectParsed(exact_depth);

    var excess_depth = try parseAlloc(std.testing.allocator, "{{x}}", .{
        .max_nesting_depth = 1,
    });
    defer excess_depth.deinit();
    try expectDiagnostic(excess_depth, .nesting_too_deep, .{ .start = 1, .end = 2 });

    var exact_nodes = try parseAlloc(std.testing.allocator, "x", .{ .max_nodes = 2 });
    defer exact_nodes.deinit();
    _ = try expectParsed(exact_nodes);

    var excess_nodes = try parseAlloc(std.testing.allocator, "x", .{ .max_nodes = 1 });
    defer excess_nodes.deinit();
    try expectDiagnostic(excess_nodes, .too_many_nodes, .{ .start = 0, .end = 1 });
}

fn exerciseAllocationFailures(allocator: Allocator) !void {
    var result = try parseAlloc(allocator, "a{b+c,{d}} 12+α", .{});
    defer result.deinit();
    _ = try expectParsed(result);
}

test "parser cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

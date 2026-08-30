//! Deterministic debug-tree output for tests and diagnostics.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const ast = @import("../ast.zig");
const command_registry = @import("../command_registry.zig");
const diagnostic = @import("../diagnostic.zig");
const parser = @import("../parser.zig");

const Node = ast.Node;
const NodeIndex = ast.NodeIndex;
const ParsedDocument = parser.ParsedDocument;
const Span = diagnostic.Span;
const Tree = ast.Tree;

const Context = struct {
    source: []const u8,
    tree: *const Tree,
    writer: *Writer,

    fn renderNode(context: Context, index: NodeIndex, depth: usize) Writer.Error!void {
        const node = context.tree.node(index) orelse unreachable;
        switch (node.data) {
            .row => {
                const children = context.tree.rowChildren(index) orelse unreachable;
                try context.renderBranch("row", node.span, children, depth);
            },
            .group => |body| {
                const children = [_]NodeIndex{body};
                try context.renderBranch("group", node.span, &children, depth);
            },
            .subscript => |script| {
                const children = [_]NodeIndex{ script.base, script.script };
                try context.renderBranch("subscript", node.span, &children, depth);
            },
            .superscript => |script| {
                const children = [_]NodeIndex{ script.base, script.script };
                try context.renderBranch("superscript", node.span, &children, depth);
            },
            .subsup => |scripts| {
                const children = [_]NodeIndex{
                    scripts.base,
                    scripts.subscript,
                    scripts.superscript,
                };
                try context.renderBranch("subsup", node.span, &children, depth);
            },
            .limit_modified => |modified| {
                const children = [_]NodeIndex{modified.base};
                try context.renderBranch(
                    switch (modified.modifier) {
                        .limits => "limits",
                        .no_limits => "nolimits",
                    },
                    node.span,
                    &children,
                    depth,
                );
            },
            .math_operator => |operator| {
                const children = [_]NodeIndex{operator.body};
                try context.renderBranch(
                    switch (operator.limit_behavior) {
                        .scripts => "math-operator",
                        .display_limits => "math-operator-display-limits",
                    },
                    node.span,
                    &children,
                    depth,
                );
            },
            .fraction => |fraction| {
                const children = [_]NodeIndex{
                    fraction.numerator,
                    fraction.denominator,
                };
                const name = switch (fraction.kind) {
                    .standard => "fraction",
                    .display => "display-fraction",
                    .text => "text-fraction",
                    .binomial => "binomial",
                };
                try context.renderBranch(name, node.span, &children, depth);
            },
            .root => |root| {
                if (root.index) |root_index| {
                    const children = [_]NodeIndex{ root.radicand, root_index };
                    try context.renderBranch("root", node.span, &children, depth);
                } else {
                    const children = [_]NodeIndex{root.radicand};
                    try context.renderBranch("sqrt", node.span, &children, depth);
                }
            },
            .text => |content_span| {
                try context.indent(depth);
                try context.writer.print("(text {}..{} ", .{ node.span.start, node.span.end });
                try context.writer.printStringEscaped(sourceSlice(context.source, content_span));
                try context.writer.writeByte(')');
            },
            .operator_name => |content_span| {
                try context.indent(depth);
                try context.writer.print("(operator-name {}..{} ", .{ node.span.start, node.span.end });
                try context.writer.printStringEscaped(sourceSlice(context.source, content_span));
                try context.writer.writeByte(')');
            },
            .parenthesized_modulo => |body| {
                const children = [_]NodeIndex{body};
                try context.renderBranch("pmod", node.span, &children, depth);
            },
            .accent => |accent| {
                try context.indent(depth);
                try context.writer.print("(accent {}..{} {t} ", .{
                    node.span.start,
                    node.span.end,
                    accent.kind,
                });
                const accent_info = command_registry.lookupAccent(accent.kind);
                var scalar_bytes: [4]u8 = undefined;
                const scalar_len = std.unicode.utf8Encode(accent_info.scalar, &scalar_bytes) catch unreachable;
                try context.writer.printStringEscaped(scalar_bytes[0..scalar_len]);
                try context.writer.writeByte('\n');
                try context.renderNode(accent.body, depth + 1);
                try context.writer.writeByte('\n');
                try context.indent(depth);
                try context.writer.writeByte(')');
            },
            .math_alphabet => |alphabet| {
                try context.indent(depth);
                try context.writer.print("(math-alphabet {}..{} {t}\n", .{
                    node.span.start,
                    node.span.end,
                    alphabet.kind,
                });
                try context.renderNode(alphabet.body, depth + 1);
                try context.writer.writeByte('\n');
                try context.indent(depth);
                try context.writer.writeByte(')');
            },
            .math_style => |styled| {
                try context.indent(depth);
                try context.writer.print("(math-style {}..{} {t}\n", .{
                    node.span.start,
                    node.span.end,
                    styled.kind,
                });
                try context.renderNode(styled.body, depth + 1);
                try context.writer.writeByte('\n');
                try context.indent(depth);
                try context.writer.writeByte(')');
            },
            .math_size => |sized| {
                try context.indent(depth);
                try context.writer.print("(math-size {}..{} {t}\n", .{
                    node.span.start,
                    node.span.end,
                    sized.kind,
                });
                try context.renderNode(sized.body, depth + 1);
                try context.writer.writeByte('\n');
                try context.indent(depth);
                try context.writer.writeByte(')');
            },
            .math_color => |colored| {
                try context.indent(depth);
                try context.writer.print("(math-color {}..{} {t}\n", .{
                    node.span.start,
                    node.span.end,
                    colored.kind,
                });
                try context.renderNode(colored.body, depth + 1);
                try context.writer.writeByte('\n');
                try context.indent(depth);
                try context.writer.writeByte(')');
            },
            .overline => |body| {
                const children = [_]NodeIndex{body};
                try context.renderBranch("overline", node.span, &children, depth);
            },
            .underline => |body| {
                const children = [_]NodeIndex{body};
                try context.renderBranch("underline", node.span, &children, depth);
            },
            .overbrace => |body| {
                const children = [_]NodeIndex{body};
                try context.renderBranch("overbrace", node.span, &children, depth);
            },
            .underbrace => |body| {
                const children = [_]NodeIndex{body};
                try context.renderBranch("underbrace", node.span, &children, depth);
            },
            .overset => |annotation| {
                const children = [_]NodeIndex{ annotation.base, annotation.annotation };
                try context.renderBranch("overset", node.span, &children, depth);
            },
            .underset => |annotation| {
                const children = [_]NodeIndex{ annotation.base, annotation.annotation };
                try context.renderBranch("underset", node.span, &children, depth);
            },
            .fence => |fence| {
                try context.indent(depth);
                try context.writer.print("(fence {}..{} {t} {t}\n", .{
                    node.span.start,
                    node.span.end,
                    fence.left,
                    fence.right,
                });
                try context.renderNode(fence.body, depth + 1);
                try context.writer.writeByte('\n');
                try context.indent(depth);
                try context.writer.writeByte(')');
            },
            .table => |table| {
                const rows = context.tree.children(table.rows) orelse unreachable;
                try context.renderBranch(@tagName(table.kind), node.span, rows, depth);
            },
            .array => |array| {
                try context.indent(depth);
                try context.writer.print("(array {}..{}\n", .{ node.span.start, node.span.end });
                for (context.tree.children(array.columns) orelse unreachable) |column| {
                    try context.renderNode(column, depth + 1);
                    try context.writer.writeByte('\n');
                }
                try context.renderNode(array.table, depth + 1);
                try context.writer.writeByte('\n');
                try context.indent(depth);
                try context.writer.writeByte(')');
            },
            .table_row => |row| {
                const cells = context.tree.children(row.cells) orelse unreachable;
                try context.renderBranch("table-row", node.span, cells, depth);
            },
            .column_alignment => |alignment| {
                try context.indent(depth);
                try context.writer.print("(column-alignment {}..{} {t})", .{
                    node.span.start,
                    node.span.end,
                    alignment,
                });
            },
            .spacing => |spacing| {
                try context.indent(depth);
                try context.writer.print("(spacing {}..{} {t} {})", .{
                    node.span.start,
                    node.span.end,
                    spacing,
                    spacing.units(),
                });
            },
            .symbol => |symbol| {
                const symbol_info = command_registry.lookupSymbol(symbol);
                try context.indent(depth);
                try context.writer.print("(symbol {}..{} {t} ", .{
                    node.span.start,
                    node.span.end,
                    symbol,
                });
                var scalar_bytes: [4]u8 = undefined;
                const scalar_len = std.unicode.utf8Encode(symbol_info.scalar, &scalar_bytes) catch unreachable;
                try context.writer.printStringEscaped(scalar_bytes[0..scalar_len]);
                try context.writer.print(" {t} {t}", .{ symbol_info.role, symbol_info.atom_class });
                if (symbol_info.atom_class == .large_operator) {
                    try context.writer.print(" {t}", .{symbol_info.limit_behavior});
                }
                try context.writer.writeByte(')');
            },
            .named_operator => |operator| {
                const operator_info = command_registry.lookupNamedOperator(operator);
                try context.indent(depth);
                try context.writer.print("(named-operator {}..{} {t} ", .{
                    node.span.start,
                    node.span.end,
                    operator,
                });
                try context.writer.printStringEscaped(operator_info.text);
                try context.writer.print(" {t})", .{operator_info.limit_behavior});
            },
            .relax => {
                try context.indent(depth);
                try context.writer.print("(relax {}..{})", .{ node.span.start, node.span.end });
            },
            .identifier => try context.renderLeaf("identifier", node, depth),
            .number => try context.renderLeaf("number", node, depth),
            .operator => try context.renderLeaf("operator", node, depth),
            .punctuation => try context.renderLeaf("punctuation", node, depth),
        }
    }

    fn renderBranch(
        context: Context,
        name: []const u8,
        span: Span,
        children: []const NodeIndex,
        depth: usize,
    ) Writer.Error!void {
        try context.indent(depth);
        try context.writer.print("({s} {}..{}", .{ name, span.start, span.end });
        if (children.len == 0) {
            try context.writer.writeByte(')');
            return;
        }
        for (children) |child| {
            try context.writer.writeByte('\n');
            try context.renderNode(child, depth + 1);
        }
        try context.writer.writeByte('\n');
        try context.indent(depth);
        try context.writer.writeByte(')');
    }

    fn renderLeaf(
        context: Context,
        name: []const u8,
        node: *const Node,
        depth: usize,
    ) Writer.Error!void {
        try context.indent(depth);
        try context.writer.print("({s} {}..{} ", .{ name, node.span.start, node.span.end });
        try context.writer.printStringEscaped(sourceSlice(context.source, node.span));
        try context.writer.writeByte(')');
    }

    fn indent(context: Context, depth: usize) Writer.Error!void {
        try context.writer.splatByteAll(' ', depth * 2);
    }
};

/// Writes a complete deterministic tree followed by one newline. The caller
/// owns the writer and receives its error unchanged.
pub fn render(parsed: *const ParsedDocument, writer: *Writer) Writer.Error!void {
    const context: Context = .{
        .source = parsed.source(),
        .tree = parsed.tree(),
        .writer = writer,
    };
    try context.renderNode(context.tree.root(), 0);
    try writer.writeByte('\n');
}

/// Returns allocator-owned debug output. The allocating writer can fail only
/// because it cannot grow, so its `WriteFailed` maps back to `OutOfMemory`.
pub fn renderAlloc(
    allocator: Allocator,
    parsed: *const ParsedDocument,
) Allocator.Error![]u8 {
    var output: Writer.Allocating = .init(allocator);
    defer output.deinit();

    render(parsed, &output.writer) catch return error.OutOfMemory;
    return output.toOwnedSlice();
}

fn sourceSlice(source: []const u8, span: Span) []const u8 {
    const start: usize = @intCast(span.start);
    const end: usize = @intCast(span.end);
    std.debug.assert(start <= end and end <= source.len);
    return source[start..end];
}

fn expectParsed(result: parser.Result) !ParsedDocument {
    return switch (result) {
        .document => |parsed| parsed,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

test "renders source leaves, symbols, and individual scripts exactly" {
    var result = try parser.parseAlloc(std.testing.allocator, "x_1+\\alpha^2", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..12
        \\  (subscript 0..3
        \\    (identifier 0..1 "x")
        \\    (number 2..3 "1")
        \\  )
        \\  (operator 3..4 "+")
        \\  (superscript 4..12
        \\    (symbol 4..10 alpha "\xce\xb1" identifier ordinary)
        \\    (number 11..12 "2")
        \\  )
        \\)
        \\
    , output);
}

test "renders groups and combined scripts in semantic order" {
    var result = try parser.parseAlloc(std.testing.allocator, "{a,b}^2_1", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..9
        \\  (subsup 0..9
        \\    (group 0..5
        \\      (row 1..4
        \\        (identifier 1..2 "a")
        \\        (punctuation 2..3 ",")
        \\        (identifier 3..4 "b")
        \\      )
        \\    )
        \\    (number 8..9 "1")
        \\    (number 6..7 "2")
        \\  )
        \\)
        \\
    , output);
}

test "renders fraction arguments in semantic order" {
    var result = try parser.parseAlloc(std.testing.allocator, "\\frac{a}{b}", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..11
        \\  (fraction 0..11
        \\    (group 5..8
        \\      (row 6..7
        \\        (identifier 6..7 "a")
        \\      )
        \\    )
        \\    (group 8..11
        \\      (row 9..10
        \\        (identifier 9..10 "b")
        \\      )
        \\    )
        \\  )
        \\)
        \\
    , output);
}

test "renders square and indexed roots in semantic order" {
    var square_result = try parser.parseAlloc(std.testing.allocator, "\\sqrt{x}", .{});
    defer square_result.deinit();
    const square = try expectParsed(square_result);
    const square_output = try renderAlloc(std.testing.allocator, &square);
    defer std.testing.allocator.free(square_output);
    try std.testing.expectEqualStrings(
        \\(row 0..8
        \\  (sqrt 0..8
        \\    (group 5..8
        \\      (row 6..7
        \\        (identifier 6..7 "x")
        \\      )
        \\    )
        \\  )
        \\)
        \\
    , square_output);

    var indexed_result = try parser.parseAlloc(std.testing.allocator, "\\sqrt[3]{x}", .{});
    defer indexed_result.deinit();
    const indexed = try expectParsed(indexed_result);
    const indexed_output = try renderAlloc(std.testing.allocator, &indexed);
    defer std.testing.allocator.free(indexed_output);
    try std.testing.expectEqualStrings(
        \\(row 0..11
        \\  (root 0..11
        \\    (group 8..11
        \\      (row 9..10
        \\        (identifier 9..10 "x")
        \\      )
        \\    )
        \\    (row 6..7
        \\      (number 6..7 "3")
        \\    )
        \\  )
        \\)
        \\
    , indexed_output);
}

test "renders text with syntax and content spans" {
    var result = try parser.parseAlloc(std.testing.allocator, "\\text{a & b}", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..12
        \\  (text 0..12 "a & b")
        \\)
        \\
    , output);
}

test "renders large-operator limit metadata" {
    var result = try parser.parseAlloc(std.testing.allocator, "\\sum\\int", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..8
        \\  (symbol 0..4 summation "\xe2\x88\x91" operator large_operator display_limits)
        \\  (symbol 4..8 integral "\xe2\x88\xab" operator large_operator scripts)
        \\)
        \\
    , output);
}

test "renders explicit script placement modifiers" {
    var result = try parser.parseAlloc(
        std.testing.allocator,
        "\\int\\limits_0^1+\\sum\\nolimits_i",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expect(std.mem.indexOf(u8, output, "(limits 0..11") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "(nolimits 16..29") != null);
}

test "renders custom math operator metadata" {
    var result = try parser.parseAlloc(
        std.testing.allocator,
        "\\operatorname*{argmax}_x+\\mathop{F}_n",
        .{},
    );
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqual(
        @as(usize, 2),
        std.mem.count(u8, output, "(math-operator-display-limits"),
    );
    try std.testing.expect(std.mem.indexOf(u8, output, "(operator-name") != null);
}

test "renders over and under annotations in semantic order" {
    var result = try parser.parseAlloc(std.testing.allocator, "\\overset{!}{=}\\underline{x}", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..27
        \\  (overset 0..14
        \\    (group 11..14
        \\      (row 12..13
        \\        (operator 12..13 "=")
        \\      )
        \\    )
        \\    (group 8..11
        \\      (row 9..10
        \\        (punctuation 9..10 "!")
        \\      )
        \\    )
        \\  )
        \\  (underline 14..27
        \\    (group 24..27
        \\      (row 25..26
        \\        (identifier 25..26 "x")
        \\      )
        \\    )
        \\  )
        \\)
        \\
    , output);
}

test "renders paired fence metadata and body" {
    var result = try parser.parseAlloc(std.testing.allocator, "\\left(x\\right]", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..14
        \\  (fence 0..14 left_parenthesis right_bracket
        \\    (row 6..7
        \\      (identifier 6..7 "x")
        \\    )
        \\  )
        \\)
        \\
    , output);
}

test "renders spacing kind and exact units" {
    var result = try parser.parseAlloc(std.testing.allocator, "x\\,y\\quad z", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..11
        \\  (identifier 0..1 "x")
        \\  (spacing 1..3 thin 3)
        \\  (identifier 3..4 "y")
        \\  (spacing 4..9 quad 18)
        \\  (identifier 10..11 "z")
        \\)
        \\
    , output);
}

test "renders accent and named operator metadata" {
    var result = try parser.parseAlloc(std.testing.allocator, "\\hat{\\xi}+\\lim_i", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(std.testing.allocator, &parsed);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        \\(row 0..16
        \\  (accent 0..9 hat "^"
        \\    (group 4..9
        \\      (row 5..8
        \\        (symbol 5..8 xi "\xce\xbe" identifier ordinary)
        \\      )
        \\    )
        \\  )
        \\  (operator 9..10 "+")
        \\  (subscript 10..16
        \\    (named-operator 10..14 lim "lim" display_limits)
        \\    (identifier 15..16 "i")
        \\  )
        \\)
        \\
    , output);
}

test "renders empty rows and aliases semantically" {
    var empty_result = try parser.parseAlloc(std.testing.allocator, "", .{});
    defer empty_result.deinit();
    const empty = try expectParsed(empty_result);
    const empty_output = try renderAlloc(std.testing.allocator, &empty);
    defer std.testing.allocator.free(empty_output);
    try std.testing.expectEqualStrings("(row 0..0)\n", empty_output);

    var alias_result = try parser.parseAlloc(std.testing.allocator, "\\leq", .{});
    defer alias_result.deinit();
    const alias = try expectParsed(alias_result);
    const alias_output = try renderAlloc(std.testing.allocator, &alias);
    defer std.testing.allocator.free(alias_output);
    try std.testing.expectEqualStrings(
        \\(row 0..4
        \\  (symbol 0..4 less_than_or_equal "\xe2\x89\xa4" operator relation)
        \\)
        \\
    , alias_output);

    var unicode_result = try parser.parseAlloc(std.testing.allocator, "α", .{});
    defer unicode_result.deinit();
    const unicode = try expectParsed(unicode_result);
    const unicode_output = try renderAlloc(std.testing.allocator, &unicode);
    defer std.testing.allocator.free(unicode_output);
    try std.testing.expectEqualStrings(
        \\(row 0..2
        \\  (identifier 0..2 "\xce\xb1")
        \\)
        \\
    , unicode_output);

    var expanded_result = try parser.parseAlloc(std.testing.allocator, "\\Rightarrow\\emptyset", .{});
    defer expanded_result.deinit();
    const expanded = try expectParsed(expanded_result);
    const expanded_output = try renderAlloc(std.testing.allocator, &expanded);
    defer std.testing.allocator.free(expanded_output);
    try std.testing.expectEqualStrings(
        \\(row 0..20
        \\  (symbol 0..11 double_right_arrow "\xe2\x87\x92" operator relation)
        \\  (symbol 11..20 empty_set "\xe2\x88\x85" identifier ordinary)
        \\)
        \\
    , expanded_output);
}

test "propagates writer failure" {
    var result = try parser.parseAlloc(std.testing.allocator, "x_1", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    var buffer: [8]u8 = undefined;
    var writer: Writer = .fixed(&buffer);

    try std.testing.expectError(error.WriteFailed, render(&parsed, &writer));
}

fn exerciseAllocationFailures(allocator: Allocator) !void {
    var result = try parser.parseAlloc(allocator, "\\text{area} + \\frac{\\sqrt[3]{\\alpha_i}}{2}^{2}+{x,y}", .{});
    defer result.deinit();
    const parsed = try expectParsed(result);
    const output = try renderAlloc(allocator, &parsed);
    defer allocator.free(output);
}

test "allocated debug rendering cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

//! Safe deterministic Presentation MathML output backend.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const ast = @import("../ast.zig");
const command_registry = @import("../command_registry.zig");
const math_alphabet = @import("../math_alphabet.zig");
const normalize = @import("../normalize.zig");
const options_module = @import("../options.zig");
const parser = @import("../parser.zig");

const Context = struct {
    source: []const u8,
    document: *const normalize.Document,
    writer: *Writer,
    alphabet: ?command_registry.MathAlphabet = null,

    fn renderNode(context: Context, index: normalize.NodeIndex) Writer.Error!void {
        const node = context.document.node(index) orelse unreachable;
        switch (node.data) {
            .row => {
                try context.writer.writeAll("<mrow>");
                for (context.document.rowChildren(index) orelse unreachable) |child| {
                    try context.renderNode(child);
                }
                try context.writer.writeAll("</mrow>");
            },
            .scripts => |scripts| try context.renderScripts(scripts),
            .fraction => |fraction| {
                if (fraction.kind == .binomial) try context.writer.writeAll("<mrow><mo>(</mo>");
                try context.writer.writeAll(switch (fraction.kind) {
                    .standard, .binomial => if (fraction.kind == .binomial)
                        "<mfrac linethickness=\"0\">"
                    else
                        "<mfrac>",
                    .display => "<mfrac displaystyle=\"true\">",
                    .text => "<mfrac displaystyle=\"false\">",
                });
                try context.renderNode(fraction.numerator);
                try context.renderNode(fraction.denominator);
                try context.writer.writeAll("</mfrac>");
                if (fraction.kind == .binomial) try context.writer.writeAll("<mo>)</mo></mrow>");
            },
            .root => |root| {
                if (root.index) |root_index| {
                    try context.writer.writeAll("<mroot>");
                    try context.renderNode(root.radicand);
                    try context.renderNode(root_index);
                    try context.writer.writeAll("</mroot>");
                } else {
                    try context.writer.writeAll("<msqrt>");
                    try context.renderNode(root.radicand);
                    try context.writer.writeAll("</msqrt>");
                }
            },
            .text => |content_span| {
                try context.writer.writeAll("<mtext>");
                try writeEscaped(context.writer, sourceSlice(context.source, content_span));
                try context.writer.writeAll("</mtext>");
            },
            .operator_name => |content_span| {
                try context.writer.writeAll("<mi mathvariant=\"normal\">");
                try writeEscaped(context.writer, sourceSlice(context.source, content_span));
                try context.writer.writeAll("</mi>");
            },
            .parenthesized_modulo => |body| {
                try context.writer.writeAll(
                    "<mrow><mo>(</mo><mi mathvariant=\"normal\">mod</mi>" ++
                        "<mspace width=\"0.3333em\"/>",
                );
                try context.renderNode(body);
                try context.writer.writeAll("<mo>)</mo></mrow>");
            },
            .accent => |accent| {
                const info = command_registry.lookupAccent(accent.kind);
                try context.writer.writeAll(if (info.wide) "<mover accent=\"true\">" else "<mover>");
                try context.renderNode(accent.body);
                try context.writer.writeAll(if (info.wide) "<mo stretchy=\"true\">" else "<mo>");
                try context.renderScalar(info.scalar);
                try context.writer.writeAll("</mo></mover>");
            },
            .math_alphabet => |alphabet| {
                var nested = context;
                nested.alphabet = alphabet.kind;
                try nested.renderNode(alphabet.body);
            },
            .math_style => |styled| {
                try context.writer.writeAll(switch (styled.kind) {
                    .display => "<mstyle displaystyle=\"true\" scriptlevel=\"0\">",
                    .text => "<mstyle displaystyle=\"false\" scriptlevel=\"0\">",
                    .script => "<mstyle displaystyle=\"false\" scriptlevel=\"1\">",
                    .script_script => "<mstyle displaystyle=\"false\" scriptlevel=\"2\">",
                });
                try context.renderNode(styled.body);
                try context.writer.writeAll("</mstyle>");
            },
            .math_size => |sized| {
                try context.writer.print("<mstyle mathsize=\"{s}\">", .{
                    sized.kind.mathMlValue(),
                });
                try context.renderNode(sized.body);
                try context.writer.writeAll("</mstyle>");
            },
            .math_color => |colored| {
                try context.writer.print("<mstyle mathcolor=\"{s}\">", .{
                    colored.kind.mathMlValue(),
                });
                try context.renderNode(colored.body);
                try context.writer.writeAll("</mstyle>");
            },
            .overline => |body| {
                try context.writer.writeAll("<mover>");
                try context.renderNode(body);
                try context.writer.writeAll("<mo>¯</mo></mover>");
            },
            .underline => |body| {
                try context.writer.writeAll("<munder>");
                try context.renderNode(body);
                try context.writer.writeAll("<mo>_</mo></munder>");
            },
            .overbrace => |body| {
                try context.writer.writeAll("<mover accent=\"true\">");
                try context.renderNode(body);
                try context.writer.writeAll("<mo stretchy=\"true\">⏞</mo></mover>");
            },
            .underbrace => |body| {
                try context.writer.writeAll("<munder accentunder=\"true\">");
                try context.renderNode(body);
                try context.writer.writeAll("<mo stretchy=\"true\">⏟</mo></munder>");
            },
            .overset => |annotation| {
                try context.writer.writeAll("<mover>");
                try context.renderNode(annotation.base);
                try context.renderNode(annotation.annotation);
                try context.writer.writeAll("</mover>");
            },
            .underset => |annotation| {
                try context.writer.writeAll("<munder>");
                try context.renderNode(annotation.base);
                try context.renderNode(annotation.annotation);
                try context.writer.writeAll("</munder>");
            },
            .fence => |fence| {
                try context.writer.writeAll("<mrow>");
                try context.renderFence(fence.left);
                try context.renderNode(fence.body);
                try context.renderFence(fence.right);
                try context.writer.writeAll("</mrow>");
            },
            .table => |table| try context.renderTable(table, null),
            .array => |array| {
                const table = switch (context.document.node(array.table).?.data) {
                    .table => |value| value,
                    else => unreachable,
                };
                try context.renderTable(table, array.columns);
            },
            .table_row => |row| try context.renderTableRow(row, null, null, 0, 1, 0),
            .column_alignment => unreachable,
            .spacing => |spacing| try context.writer.print(
                "<mspace width=\"{s}\"/>",
                .{spacingWidth(spacing)},
            ),
            .symbol => |symbol| {
                const info = command_registry.lookupSymbol(symbol);
                const element = switch (info.role) {
                    .identifier => "mi",
                    .operator => "mo",
                };
                const apply_alphabet = info.role == .identifier;
                try context.renderTokenOpen(element, apply_alphabet);
                try context.renderAlphabetScalar(info.scalar, apply_alphabet);
                try context.writer.print("</{s}>", .{element});
            },
            .named_operator => |operator| {
                try context.writer.writeAll("<mi>");
                try writeEscaped(context.writer, command_registry.lookupNamedOperator(operator).text);
                try context.writer.writeAll("</mi>");
            },
            .relax => {},
            .identifier => try context.renderSourceLeaf("mi", node.span, true),
            .number => try context.renderSourceLeaf("mn", node.span, true),
            .operator, .punctuation => try context.renderSourceLeaf("mo", node.span, false),
        }
    }

    fn renderScripts(context: Context, scripts: normalize.Scripts) Writer.Error!void {
        const has_subscript = scripts.subscript != null;
        const has_superscript = scripts.superscript != null;
        const tag = switch (scripts.placement) {
            .side => if (has_subscript and has_superscript)
                "msubsup"
            else if (has_subscript)
                "msub"
            else
                "msup",
            .limits => if (has_subscript and has_superscript)
                "munderover"
            else if (has_subscript)
                "munder"
            else
                "mover",
        };
        try context.writer.print("<{s}>", .{tag});
        try context.renderNode(scripts.base);
        if (scripts.subscript) |subscript| try context.renderNode(subscript);
        if (scripts.superscript) |superscript| try context.renderNode(superscript);
        try context.writer.print("</{s}>", .{tag});
    }

    fn renderTable(
        context: Context,
        table: normalize.Table,
        array_columns: ?normalize.ChildRange,
    ) Writer.Error!void {
        const delimiters: struct { left: ?[]const u8, right: ?[]const u8 } = switch (table.kind) {
            .array => .{ .left = null, .right = null },
            .matrix => .{ .left = null, .right = null },
            .parenthesized_matrix => .{ .left = "(", .right = ")" },
            .bracketed_matrix => .{ .left = "[", .right = "]" },
            .braced_matrix => .{ .left = "{", .right = "}" },
            .determinant => .{ .left = "|", .right = "|" },
            .double_determinant => .{ .left = "‖", .right = "‖" },
            .cases => .{ .left = "{", .right = null },
            .aligned => .{ .left = null, .right = null },
            .aligned_at => .{ .left = null, .right = null },
            .split => .{ .left = null, .right = null },
            .gathered => .{ .left = null, .right = null },
            .multline => .{ .left = null, .right = null },
            .substack => .{ .left = null, .right = null },
            .small_matrix => .{ .left = null, .right = null },
        };
        const fenced = delimiters.left != null or delimiters.right != null;
        if (fenced) try context.writer.writeAll("<mrow>");
        if (delimiters.left) |left| {
            try context.writer.writeAll("<mo>");
            try writeEscaped(context.writer, left);
            try context.writer.writeAll("</mo>");
        }
        try context.writer.writeAll("<mtable");
        if (array_columns) |column_range| {
            const columns = context.document.children(column_range) orelse unreachable;
            var has_separator = false;
            for (columns) |column| {
                const alignment = switch (context.document.node(column).?.data) {
                    .column_alignment => |item| item,
                    else => unreachable,
                };
                has_separator = has_separator or alignment.hasSeparator();
            }
            if (has_separator) {
                try context.writer.writeAll(" columnlines=\"");
                for (columns[0 .. columns.len - 1], 0..) |column, index| {
                    if (index != 0) try context.writer.writeByte(' ');
                    const alignment = switch (context.document.node(column).?.data) {
                        .column_alignment => |item| item,
                        else => unreachable,
                    };
                    try context.writer.writeAll(if (alignment.hasSeparator()) "solid" else "none");
                }
                try context.writer.writeByte('"');
            }
        }
        try context.writer.writeByte('>');
        const rows = context.document.children(table.rows) orelse unreachable;
        const first_column: usize = if (context.document.hasEmptyLeadingAlignmentColumn(table)) 1 else 0;
        for (rows, 0..) |row, row_index| {
            const row_node = context.document.node(row) orelse unreachable;
            try context.renderTableRow(
                switch (row_node.data) {
                    .table_row => |value| value,
                    else => unreachable,
                },
                table,
                array_columns,
                row_index,
                rows.len,
                first_column,
            );
        }
        try context.writer.writeAll("</mtable>");
        if (delimiters.right) |right| {
            try context.writer.writeAll("<mo>");
            try writeEscaped(context.writer, right);
            try context.writer.writeAll("</mo>");
        }
        if (fenced) try context.writer.writeAll("</mrow>");
    }

    fn renderTableRow(
        context: Context,
        row: normalize.TableRow,
        table: ?normalize.Table,
        array_columns: ?normalize.ChildRange,
        row_index: usize,
        row_count: usize,
        first_column: usize,
    ) Writer.Error!void {
        try context.writer.writeAll("<mtr>");
        const cells = context.document.children(row.cells) orelse unreachable;
        for (cells[first_column..], first_column..) |cell, column| {
            const alignment: ?ast.ColumnAlignment = if (table) |value| switch (value.kind) {
                .aligned, .aligned_at, .split => if (column % 2 == 0) .right else .left,
                .multline => if (row_count == 1)
                    .center
                else if (row_index == 0)
                    .left
                else if (row_index + 1 == row_count)
                    .right
                else
                    .center,
                .array => array_alignment: {
                    const columns = context.document.children(array_columns.?) orelse unreachable;
                    break :array_alignment switch (context.document.node(columns[column]).?.data) {
                        .column_alignment => |item| item,
                        else => unreachable,
                    };
                },
                else => null,
            } else null;
            const cell_alignment = if (alignment) |item| item.withoutSeparator() else null;
            if (cell_alignment != null and cell_alignment.? != .center) {
                try context.writer.print(
                    "<mtd columnalign=\"{s}\">",
                    .{@tagName(cell_alignment.?)},
                );
            } else {
                try context.writer.writeAll("<mtd>");
            }
            try context.renderNode(cell);
            try context.writer.writeAll("</mtd>");
        }
        try context.writer.writeAll("</mtr>");
    }

    fn renderScalar(context: Context, scalar: u21) Writer.Error!void {
        var scalar_bytes: [4]u8 = undefined;
        const scalar_len = std.unicode.utf8Encode(scalar, &scalar_bytes) catch unreachable;
        try writeEscaped(context.writer, scalar_bytes[0..scalar_len]);
    }

    fn renderAlphabetScalar(context: Context, scalar: u21, apply_alphabet: bool) Writer.Error!void {
        const rendered = if (apply_alphabet)
            if (context.alphabet) |alphabet| math_alphabet.mapScalar(alphabet, scalar) else scalar
        else
            scalar;
        try context.renderScalar(rendered);
    }

    fn renderTokenOpen(context: Context, element: []const u8, apply_alphabet: bool) Writer.Error!void {
        if (apply_alphabet and context.alphabet == .roman and std.mem.eql(u8, element, "mi")) {
            try context.writer.print("<{s} mathvariant=\"normal\">", .{element});
        } else {
            try context.writer.print("<{s}>", .{element});
        }
    }

    fn renderFence(context: Context, delimiter: ast.FenceDelimiter) Writer.Error!void {
        const bytes = switch (delimiter) {
            .left_parenthesis => "(",
            .right_parenthesis => ")",
            .left_bracket => "[",
            .right_bracket => "]",
            .left_brace => "{",
            .right_brace => "}",
            .vertical_bar => "|",
            .left_angle => "⟨",
            .right_angle => "⟩",
            .left_floor => "⌊",
            .right_floor => "⌋",
            .left_ceiling => "⌈",
            .right_ceiling => "⌉",
            .double_vertical => "‖",
            .invisible => return,
        };
        try context.writer.writeAll("<mo>");
        try writeEscaped(context.writer, bytes);
        try context.writer.writeAll("</mo>");
    }

    fn renderSourceLeaf(
        context: Context,
        element: []const u8,
        span: @import("../diagnostic.zig").Span,
        apply_alphabet: bool,
    ) Writer.Error!void {
        try context.renderTokenOpen(element, apply_alphabet);
        const source = sourceSlice(context.source, span);
        if (apply_alphabet and context.alphabet != null and context.alphabet != .roman) {
            try context.writeMappedSource(source, context.alphabet.?);
        } else {
            try writeEscaped(context.writer, source);
        }
        try context.writer.print("</{s}>", .{element});
    }

    fn writeMappedSource(
        context: Context,
        source: []const u8,
        alphabet: command_registry.MathAlphabet,
    ) Writer.Error!void {
        var iterator = std.unicode.Utf8View.initUnchecked(source).iterator();
        while (iterator.nextCodepointSlice()) |codepoint| {
            const scalar = std.unicode.utf8Decode(codepoint) catch unreachable;
            const mapped = math_alphabet.mapScalar(alphabet, scalar);
            if (mapped != scalar) {
                try context.renderScalar(mapped);
            } else {
                try writeEscaped(context.writer, codepoint);
            }
        }
    }
};

/// Writes one complete MathML expression. All source-derived bytes are escaped.
pub fn render(
    parsed: *const parser.ParsedDocument,
    normalized: *const normalize.Document,
    options: options_module.Options,
    writer: *Writer,
) Writer.Error!void {
    const display = switch (options.display_mode) {
        .inline_math => "inline",
        .display_math => "block",
    };
    try writer.print("<math class=\"zig-math\" display=\"{s}\">", .{display});
    const context: Context = .{
        .source = parsed.source(),
        .document = normalized,
        .writer = writer,
    };
    try context.renderNode(normalized.root());
    try writer.writeAll("</math>");
}

pub fn renderAlloc(
    allocator: Allocator,
    parsed: *const parser.ParsedDocument,
    normalized: *const normalize.Document,
    options: options_module.Options,
) Allocator.Error![]u8 {
    var output: Writer.Allocating = .init(allocator);
    defer output.deinit();
    render(parsed, normalized, options, &output.writer) catch return error.OutOfMemory;
    return output.toOwnedSlice();
}

fn sourceSlice(source: []const u8, span: @import("../diagnostic.zig").Span) []const u8 {
    return source[@intCast(span.start)..@intCast(span.end)];
}

fn writeEscaped(writer: *Writer, bytes: []const u8) Writer.Error!void {
    var start: usize = 0;
    for (bytes, 0..) |byte, index| {
        const replacement: ?[]const u8 = switch (byte) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            '"' => "&quot;",
            '\'' => "&apos;",
            else => null,
        };
        if (replacement) |escaped| {
            try writer.writeAll(bytes[start..index]);
            try writer.writeAll(escaped);
            start = index + 1;
        }
    }
    try writer.writeAll(bytes[start..]);
}

fn spacingWidth(spacing: command_registry.Spacing) []const u8 {
    return switch (spacing) {
        .negative_thin => "-0.1667em",
        .thin => "0.1667em",
        .medium => "0.2222em",
        .thick => "0.2778em",
        .interword => "0.3333em",
        .quad => "1em",
        .double_quad => "2em",
    };
}

fn expectParsed(result: parser.Result) !parser.ParsedDocument {
    return switch (result) {
        .document => |parsed| parsed,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

test "renders core structures and escapes source content" {
    const source = "\\frac{x_1}{\\sqrt[3]{\\alpha}}+\\text{a<&\"'}";
    var parse_result = try parser.parseAlloc(std.testing.allocator, source, .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow>" ++
            "<mfrac><mrow><msub><mi>x</mi><mn>1</mn></msub></mrow>" ++
            "<mrow><mroot><mrow><mi>α</mi></mrow><mrow><mn>3</mn></mrow></mroot></mrow></mfrac>" ++
            "<mo>+</mo><mtext>a&lt;&amp;&quot;&apos;</mtext></mrow></math>",
        output,
    );
}

test "renders display text and binomial fraction variants" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\frac{a}{b}+\\dfrac{c}{d}+\\tfrac{e}{f}+\\binom{n}{k}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow>" ++
            "<mfrac><mrow><mi>a</mi></mrow><mrow><mi>b</mi></mrow></mfrac><mo>+</mo>" ++
            "<mfrac displaystyle=\"true\"><mrow><mi>c</mi></mrow><mrow><mi>d</mi></mrow></mfrac><mo>+</mo>" ++
            "<mfrac displaystyle=\"false\"><mrow><mi>e</mi></mrow><mrow><mi>f</mi></mrow></mfrac><mo>+</mo>" ++
            "<mrow><mo>(</mo><mfrac linethickness=\"0\"><mrow><mi>n</mi></mrow>" ++
            "<mrow><mi>k</mi></mrow></mfrac><mo>)</mo></mrow></mrow></math>",
        output,
    );
}

test "renders explicit math styles and styled large-operator limits" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\displaystyle\\sum_i+\\textstyle{x}+\\scriptstyle{y}+\\scriptscriptstyle{z}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<munder><mstyle displaystyle=\"true\" scriptlevel=\"0\"><mo>∑</mo></mstyle>" ++
            "<mi>i</mi></munder>",
    ) != null);
    for ([_][]const u8{
        "<mstyle displaystyle=\"false\" scriptlevel=\"0\">",
        "<mstyle displaystyle=\"false\" scriptlevel=\"1\">",
        "<mstyle displaystyle=\"false\" scriptlevel=\"2\">",
    }) |fragment| try std.testing.expect(std.mem.indexOf(u8, output, fragment) != null);
}

test "renders fixed scoped math sizes" {
    const commands = [_][]const u8{
        "tiny",  "scriptsize", "footnotesize", "small", "normalsize",
        "large", "Large",      "LARGE",        "huge",  "Huge",
    };
    const values = [_][]const u8{
        "0.5em", "0.7em",  "0.8em",  "0.85em", "1em",
        "1.2em", "1.44em", "1.73em", "2.07em", "2.49em",
    };
    for (commands, values) |command, value| {
        const source = try std.fmt.allocPrint(std.testing.allocator, "\\{s}{{x+y}}", .{command});
        defer std.testing.allocator.free(source);
        var parse_result = try parser.parseAlloc(std.testing.allocator, source, .{});
        defer parse_result.deinit();
        const parsed = try expectParsed(parse_result);
        var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
        defer normalized.deinit();
        const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
        defer std.testing.allocator.free(output);
        const expected = try std.fmt.allocPrint(
            std.testing.allocator,
            "<mstyle mathsize=\"{s}\"><mrow><mi>x</mi><mo>+</mo><mi>y</mi></mrow></mstyle>",
            .{value},
        );
        defer std.testing.allocator.free(expected);
        try std.testing.expect(std.mem.indexOf(u8, output, expected) != null);
    }
}

test "renders only fixed named math colors" {
    const colors = [_][]const u8{
        "black",   "white",  "red",  "green",  "blue",   "cyan",
        "magenta", "yellow", "gray", "orange", "purple", "brown",
    };
    for (colors) |color| {
        const source = try std.fmt.allocPrint(
            std.testing.allocator,
            "\\textcolor{{{s}}}{{x}}",
            .{color},
        );
        defer std.testing.allocator.free(source);
        var parse_result = try parser.parseAlloc(std.testing.allocator, source, .{});
        defer parse_result.deinit();
        const parsed = try expectParsed(parse_result);
        var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
        defer normalized.deinit();
        const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
        defer std.testing.allocator.free(output);
        const expected = try std.fmt.allocPrint(
            std.testing.allocator,
            "<mstyle mathcolor=\"{s}\"><mrow><mi>x</mi></mrow></mstyle>",
            .{color},
        );
        defer std.testing.allocator.free(expected);
        try std.testing.expect(std.mem.indexOf(u8, output, expected) != null);
    }
}

test "renders display limits and integral side scripts" {
    var parse_result = try parser.parseAlloc(std.testing.allocator, "\\sum_i^n+\\int_0^1", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .display_mode = .display_math };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"block\"><mrow>" ++
            "<munderover><mo>∑</mo><mi>i</mi><mi>n</mi></munderover><mo>+</mo>" ++
            "<msubsup><mo>∫</mo><mn>0</mn><mn>1</mn></msubsup></mrow></math>",
        output,
    );
}

test "renders explicit limits and nolimits placement" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\int\\limits_0^1+\\sum\\nolimits_i^n",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .display_mode = .display_math };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"block\"><mrow>" ++
            "<munderover><mo>∫</mo><mn>0</mn><mn>1</mn></munderover><mo>+</mo>" ++
            "<msubsup><mo>∑</mo><mi>i</mi><mi>n</mi></msubsup></mrow></math>",
        output,
    );
}

test "renders extended integrals with side scripts and big operators with display limits" {
    const options: options_module.Options = .{ .display_mode = .display_math };
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\iint_0^1+\\iiint_0^1+\\oint_C+\\bigcup_i+\\bigcap_i+\\bigvee_i+\\bigwedge_i+\\bigoplus_i+\\bigotimes_i",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, output, "<msubsup>"));
    try std.testing.expect(std.mem.indexOf(u8, output, "<msub><mo>∮</mo>") != null);
    try std.testing.expectEqual(@as(usize, 6), std.mem.count(u8, output, "<munder>"));
}

test "renders scoped mathematical alphabets with MathML Core-safe output" {
    const source = "\\mathrm{M}\\mathbf{Ax7}\\mathit{Ah}\\mathsf{Az8}" ++
        "\\mathtt{Az9}\\mathbb{CRa0}\\mathcal{BMo7}\\mathfrak{CHIRZab7}+x";
    var parse_result = try parser.parseAlloc(std.testing.allocator, source, .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow>" ++
            "<mrow><mi mathvariant=\"normal\">M</mi></mrow>" ++
            "<mrow><mi>𝐀</mi><mi>𝐱</mi><mn>𝟕</mn></mrow>" ++
            "<mrow><mi>𝐴</mi><mi>ℎ</mi></mrow>" ++
            "<mrow><mi>𝖠</mi><mi>𝗓</mi><mn>𝟪</mn></mrow>" ++
            "<mrow><mi>𝙰</mi><mi>𝚣</mi><mn>𝟿</mn></mrow>" ++
            "<mrow><mi>ℂ</mi><mi>ℝ</mi><mi>𝕒</mi><mn>𝟘</mn></mrow>" ++
            "<mrow><mi>ℬ</mi><mi>ℳ</mi><mi>ℴ</mi><mn>7</mn></mrow>" ++
            "<mrow><mi>ℭ</mi><mi>ℌ</mi><mi>ℑ</mi><mi>ℜ</mi><mi>ℨ</mi>" ++
            "<mi>𝔞</mi><mi>𝔟</mi><mn>7</mn></mrow>" ++
            "<mo>+</mo><mi>x</mi></mrow></math>",
        output,
    );
}

test "renders custom upright operator names and escapes their text" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\operatorname{rank}_A+\\operatorname{a<&}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<msub><mi mathvariant=\"normal\">rank</mi><mi>A</mi></msub>",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mi mathvariant=\"normal\">a&lt;&amp;</mi>",
    ) != null);
}

test "renders starred operator names and promoted math operators" {
    const options: options_module.Options = .{ .display_mode = .display_math };
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\operatorname*{argmax}_{x\\in X}+\\mathop{F}_{n}+\\mathop{G}\\nolimits_k",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"block\"><mrow>" ++
            "<munder><mi mathvariant=\"normal\">argmax</mi><mrow><mi>x</mi><mo>∈</mo><mi>X</mi></mrow></munder>" ++
            "<mo>+</mo><munder><mrow><mi>F</mi></mrow><mrow><mi>n</mi></mrow></munder>" ++
            "<mo>+</mo><msub><mrow><mi>G</mi></mrow><mi>k</mi></msub></mrow></math>",
        output,
    );
}

test "renders parenthesized modulo with compiled text and spacing" {
    var parse_result = try parser.parseAlloc(std.testing.allocator, "a\\equiv b\\pmod{n+1}", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mrow><mo>(</mo><mi mathvariant=\"normal\">mod</mi>" ++
            "<mspace width=\"0.3333em\"/><mrow><mi>n</mi><mo>+</mo><mn>1</mn></mrow>" ++
            "<mo>)</mo></mrow>",
    ) != null);
}

test "renders substack as a one-column script-style table" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\sum_{\\substack{i=0\\\\j<n}}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .display_mode = .display_math };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<munder><mo>∑</mo><mrow><mtable>" ++
            "<mtr><mtd><mrow><mi>i</mi><mo>=</mo><mn>0</mn></mrow></mtd></mtr>" ++
            "<mtr><mtd><mrow><mi>j</mi><mo>&lt;</mo><mi>n</mi></mrow></mtd></mtr>" ++
            "</mtable></mrow></munder>",
    ) != null);
}

test "nested math alphabets override only their own scope" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\mathrm{A\\mathbf{x}B}y",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow><mrow>" ++
            "<mi mathvariant=\"normal\">A</mi><mrow><mi>𝐱</mi></mrow>" ++
            "<mi mathvariant=\"normal\">B</mi></mrow><mi>y</mi></mrow></math>",
        output,
    );
}

test "renders bold and italic Greek commands variants and source identifiers" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\mathbf{\\Gamma\\alpha\\varsigma\\partial}+\\mathit{α\\vartheta\\nabla}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow>" ++
            "<mrow><mi>𝚪</mi><mi>𝛂</mi><mi>𝛓</mi><mi>𝛛</mi></mrow>" ++
            "<mo>+</mo><mrow><mi>𝛼</mi><mi>𝜗</mi><mi>𝛻</mi></mrow></mrow></math>",
        output,
    );
}

test "renders fences accents annotations and spacing" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\left(\\overline{x}\\;\\underset{i}{y}\\right]",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow><mrow><mo>(</mo><mrow>" ++
            "<mover><mrow><mi>x</mi></mrow><mo>¯</mo></mover>" ++
            "<mspace width=\"0.2778em\"/>" ++
            "<munder><mrow><mi>y</mi></mrow><mrow><mi>i</mi></mrow></munder>" ++
            "</mrow><mo>]</mo></mrow></mrow></math>",
        output,
    );
}

test "renders wide accents with fixed stretching hints" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\widehat{xyz}+\\widetilde{ab}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mover accent=\"true\"><mrow><mi>x</mi><mi>y</mi><mi>z</mi></mrow>" ++
            "<mo stretchy=\"true\">^</mo></mover>",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mover accent=\"true\"><mrow><mi>a</mi><mi>b</mi></mrow>" ++
            "<mo stretchy=\"true\">~</mo></mover>",
    ) != null);
}

test "renders expanded narrow and arrow accents" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\acute a+\\grave b+\\check c+\\breve d+\\mathring e+" ++
            "\\overrightarrow{xy}+\\overleftarrow{xy}+\\overleftrightarrow{xy}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    for ([_][]const u8{ "´", "\x60", "ˇ", "˘", "˚" }) |accent| {
        const fragment = try std.fmt.allocPrint(std.testing.allocator, "<mo>{s}</mo>", .{accent});
        defer std.testing.allocator.free(fragment);
        try std.testing.expect(std.mem.indexOf(u8, output, fragment) != null);
    }
    for ([_][]const u8{ "→", "←", "↔" }) |accent| {
        const fragment = try std.fmt.allocPrint(
            std.testing.allocator,
            "<mo stretchy=\"true\">{s}</mo>",
            .{accent},
        );
        defer std.testing.allocator.free(fragment);
        try std.testing.expect(std.mem.indexOf(u8, output, fragment) != null);
    }
}

test "renders higher dots and stretchable harpoon accents" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\dddot{x}+\\ddddot{y}+\\overleftharpoon{ab}+\\overrightharpoon{cd}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    try std.testing.expect(std.mem.indexOf(u8, output, "<mo>⃛</mo>") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "<mo>⃜</mo>") != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mo stretchy=\"true\">↼</mo>",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mo stretchy=\"true\">⇀</mo>",
    ) != null);
}

test "renders stretchable overbrace and underbrace structures" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\overbrace{x+y}^{n}+\\underbrace{a+b}_{m}",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mover accent=\"true\"><mrow><mi>x</mi><mo>+</mo><mi>y</mi></mrow>" ++
            "<mo stretchy=\"true\">⏞</mo></mover>",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<munder accentunder=\"true\"><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow>" ++
            "<mo stretchy=\"true\">⏟</mo></munder>",
    ) != null);
}

test "renders the expanded compiled fence repertoire" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\left\\langle x\\right\\rangle+\\left\\lfloor y\\right\\rfloor+" ++
            "\\left\\lceil z\\right\\rceil+\\left\\Vert v\\right\\Vert",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    for ([_][]const u8{ "<mo>⟨</mo>", "<mo>⟩</mo>", "<mo>⌊</mo>", "<mo>⌋</mo>", "<mo>⌈</mo>", "<mo>⌉</mo>", "<mo>‖</mo>" }) |fragment| {
        try std.testing.expect(std.mem.indexOf(u8, output, fragment) != null);
    }
}

test "renders Greek accents and named operators with stable MathML" {
    const source = "\\hat{\\xi}+\\vec{x}+\\bar{y}+\\tilde{z}+\\dot{a}+\\ddot{b}+\\sin^2 x+\\lim_{x\\to0}";
    var parse_result = try parser.parseAlloc(std.testing.allocator, source, .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .display_mode = .display_math };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"block\"><mrow>" ++
            "<mover><mrow><mi>ξ</mi></mrow><mo>^</mo></mover><mo>+</mo>" ++
            "<mover><mrow><mi>x</mi></mrow><mo>→</mo></mover><mo>+</mo>" ++
            "<mover><mrow><mi>y</mi></mrow><mo>¯</mo></mover><mo>+</mo>" ++
            "<mover><mrow><mi>z</mi></mrow><mo>~</mo></mover><mo>+</mo>" ++
            "<mover><mrow><mi>a</mi></mrow><mo>˙</mo></mover><mo>+</mo>" ++
            "<mover><mrow><mi>b</mi></mrow><mo>¨</mo></mover><mo>+</mo>" ++
            "<msup><mi>sin</mi><mn>2</mn></msup><mi>x</mi><mo>+</mo>" ++
            "<munder><mi>lim</mi><mrow><mi>x</mi><mo>→</mo><mn>0</mn></mrow></munder>" ++
            "</mrow></math>",
        output,
    );
}

test "renders logic quantifiers and implication aliases" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\forall x\\exists y\\nexists z\\neg p\\top\\bot\\vdash\\models\\therefore\\because\\implies\\iff",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);

    for ([_][]const u8{ "∀", "∃", "∄", "¬", "⊤", "⊥", "⊢", "⊨", "∴", "∵", "⇒", "⇔" }) |symbol| {
        try std.testing.expect(std.mem.indexOf(u8, output, symbol) != null);
    }
}

test "renders the extended relation set" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\ll\\gg\\prec\\preceq\\succ\\succeq\\cong\\simeq\\mid\\nmid\\parallel\\perp",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);
    for ([_][]const u8{ "≪", "≫", "≺", "≼", "≻", "≽", "≅", "≃", "∣", "∤", "∥", "⟂" }) |symbol| {
        try std.testing.expect(std.mem.indexOf(u8, output, symbol) != null);
    }
}

test "renders vertical diagonal and hooked arrows" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\uparrow\\downarrow\\updownarrow\\Uparrow\\Downarrow\\Updownarrow" ++
            "\\nearrow\\searrow\\swarrow\\nwarrow\\hookleftarrow\\hookrightarrow",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);
    for ([_][]const u8{ "↑", "↓", "↕", "⇑", "⇓", "⇕", "↗", "↘", "↙", "↖", "↩", "↪" }) |symbol| {
        try std.testing.expect(std.mem.indexOf(u8, output, symbol) != null);
    }
}

test "renders the extended binary operator set" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\mp\\circ\\bullet\\star\\diamond\\uplus\\sqcap\\sqcup\\triangleleft\\triangleright",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);
    for ([_][]const u8{ "∓", "∘", "∙", "⋆", "⋄", "⊎", "⊓", "⊔", "◁", "▷" }) |symbol| {
        try std.testing.expect(std.mem.indexOf(u8, output, symbol) != null);
    }
}

test "renders mathematical constants and dot forms" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\aleph\\hbar\\ell\\Re\\Im\\ldots\\cdots\\vdots\\ddots",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, .{});
    defer std.testing.allocator.free(output);
    for ([_][]const u8{ "ℵ", "ℏ", "ℓ", "ℜ", "ℑ", "…", "⋯", "⋮", "⋱" }) |symbol| {
        try std.testing.expect(std.mem.indexOf(u8, output, symbol) != null);
    }
}

test "renders an AMS matrix through table elements" {
    const source = "\\begin{matrix}a&b\\\\c&\\frac{d}{e}\\end{matrix}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{
        .display_mode = .display_math,
        .profile = .ams,
    };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"block\"><mrow><mtable>" ++
            "<mtr><mtd><mrow><mi>a</mi></mrow></mtd><mtd><mrow><mi>b</mi></mrow></mtd></mtr>" ++
            "<mtr><mtd><mrow><mi>c</mi></mrow></mtd><mtd><mrow><mfrac>" ++
            "<mrow><mi>d</mi></mrow><mrow><mi>e</mi></mrow></mfrac></mrow></mtd></mtr>" ++
            "</mtable></mrow></math>",
        output,
    );
}

test "renders smallmatrix without compiled delimiters" {
    const source = "\\begin{smallmatrix}a&b\\\\c&d\\end{smallmatrix}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow><mtable>" ++
            "<mtr><mtd><mrow><mi>a</mi></mrow></mtd><mtd><mrow><mi>b</mi></mrow></mtd></mtr>" ++
            "<mtr><mtd><mrow><mi>c</mi></mrow></mtd><mtd><mrow><mi>d</mi></mrow></mtd></mtr>" ++
            "</mtable></mrow></math>",
        output,
    );
}

test "renders fenced AMS matrix variants with compiled delimiters" {
    const cases = [_]struct {
        environment: []const u8,
        kind: ast.TableKind,
        opening: []const u8,
        closing: []const u8,
    }{
        .{ .environment = "pmatrix", .kind = .parenthesized_matrix, .opening = "(", .closing = ")" },
        .{ .environment = "bmatrix", .kind = .bracketed_matrix, .opening = "[", .closing = "]" },
        .{ .environment = "Bmatrix", .kind = .braced_matrix, .opening = "{", .closing = "}" },
        .{ .environment = "vmatrix", .kind = .determinant, .opening = "|", .closing = "|" },
        .{ .environment = "Vmatrix", .kind = .double_determinant, .opening = "‖", .closing = "‖" },
    };
    for (cases) |case| {
        const source = try std.fmt.allocPrint(
            std.testing.allocator,
            "\\begin{{{s}}}x\\end{{{s}}}",
            .{ case.environment, case.environment },
        );
        defer std.testing.allocator.free(source);
        var parse_result = try parser.parseAllocWithProfile(
            std.testing.allocator,
            source,
            .{},
            .ams,
        );
        defer parse_result.deinit();
        const parsed = try expectParsed(parse_result);
        const table_index = parsed.tree().rowChildren(parsed.tree().root()).?[0];
        try std.testing.expectEqual(
            case.kind,
            switch (parsed.tree().node(table_index).?.data) {
                .table => |table| table.kind,
                else => return error.ExpectedTable,
            },
        );
        const options: options_module.Options = .{ .profile = .ams };
        var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
        defer normalized.deinit();
        const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
        defer std.testing.allocator.free(output);

        const opening = try std.fmt.allocPrint(std.testing.allocator, "<mrow><mo>{s}</mo><mtable>", .{case.opening});
        defer std.testing.allocator.free(opening);
        const closing = try std.fmt.allocPrint(std.testing.allocator, "</mtable><mo>{s}</mo></mrow>", .{case.closing});
        defer std.testing.allocator.free(closing);
        try std.testing.expect(std.mem.indexOf(u8, output, opening) != null);
        try std.testing.expect(std.mem.indexOf(u8, output, closing) != null);
    }
}

test "renders AMS cases with only a compiled opening brace" {
    const source = "\\begin{cases}x&x>0\\\\-x&x\\le0\\end{cases}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expect(std.mem.indexOf(u8, output, "<mrow><mo>{</mo><mtable>") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "</mtable></mrow>") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "</mtable><mo>") == null);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, output, "<mtr>"));
    try std.testing.expectEqual(@as(usize, 4), std.mem.count(u8, output, "<mtd>"));
}

test "renders AMS aligned cells with fixed alternating alignment" {
    const source = "\\begin{aligned}x&=1\\\\long&=2\\end{aligned}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, output, "<mtr>"));
    try std.testing.expectEqual(
        @as(usize, 2),
        std.mem.count(u8, output, "<mtd columnalign=\"right\">"),
    );
    try std.testing.expectEqual(
        @as(usize, 2),
        std.mem.count(u8, output, "<mtd columnalign=\"left\">"),
    );
}

test "omits a wholly empty leading aligned column" {
    const source = "\\begin{aligned}&x\\\\&\\operatorname{rank}_A\\end{aligned}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqual(@as(usize, 0), std.mem.count(u8, output, "<mrow></mrow>"));
    try std.testing.expectEqual(
        @as(usize, 0),
        std.mem.count(u8, output, "<mtd columnalign=\"right\">"),
    );
    try std.testing.expectEqual(
        @as(usize, 2),
        std.mem.count(u8, output, "<mtd columnalign=\"left\">"),
    );
}

test "aligned cells preserve display operator limits" {
    const source =
        "\\begin{aligned}&\\operatorname*{argmax}_{x\\in X}\\\\" ++
        "&\\mathop{F}_n\\\\&\\mathop{G}\\nolimits_k\\end{aligned}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{
        .display_mode = .display_math,
        .profile = .ams,
    };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<munder><mi mathvariant=\"normal\">argmax</mi>" ++
            "<mrow><mi>x</mi><mo>∈</mo><mi>X</mi></mrow></munder>",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<munder><mrow><mi>F</mi></mrow><mi>n</mi></munder>",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<msub><mrow><mi>G</mi></mrow><mi>k</mi></msub>",
    ) != null);
}

test "renders gathered rows as centered table cells" {
    const source = "\\begin{gathered}x=1\\\\y=2\\end{gathered}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow><mtable>" ++
            "<mtr><mtd><mrow><mi>x</mi><mo>=</mo><mn>1</mn></mrow></mtd></mtr>" ++
            "<mtr><mtd><mrow><mi>y</mi><mo>=</mo><mn>2</mn></mrow></mtd></mtr>" ++
            "</mtable></mrow></math>",
        output,
    );
}

test "renders multline with fixed first middle and last row alignment" {
    const source = "\\begin{multline}a+b\\\\c+d\\\\e+f\\end{multline}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow><mtable>" ++
            "<mtr><mtd columnalign=\"left\"><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow></mtd></mtr>" ++
            "<mtr><mtd><mrow><mi>c</mi><mo>+</mo><mi>d</mi></mrow></mtd></mtr>" ++
            "<mtr><mtd columnalign=\"right\"><mrow><mi>e</mi><mo>+</mo><mi>f</mi></mrow></mtd></mtr>" ++
            "</mtable></mrow></math>",
        output,
    );
}

test "renders split rows with one fixed alignment pair" {
    const source = "\\begin{split}f(x)&=x^2\\\\&=(x+1)^2\\end{split}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqual(@as(usize, 2), std.mem.count(
        u8,
        output,
        "<mtd columnalign=\"right\">",
    ));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(
        u8,
        output,
        "<mtd columnalign=\"left\">",
    ));
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mrow><mi>f</mi><mo>(</mo><mi>x</mi><mo>)</mo></mrow>",
    ) != null);
}

test "renders alignedat with declared alternating column pairs" {
    const source = "\\begin{alignedat}{2}a&=b&c&=d\\end{alignedat}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqual(@as(usize, 2), std.mem.count(
        u8,
        output,
        "<mtd columnalign=\"right\">",
    ));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(
        u8,
        output,
        "<mtd columnalign=\"left\">",
    ));
}

test "renders array columns with validated fixed alignment" {
    const source = "\\begin{array}{lcr}a&b&c\\end{array}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow><mtable><mtr>" ++
            "<mtd columnalign=\"left\"><mrow><mi>a</mi></mrow></mtd>" ++
            "<mtd><mrow><mi>b</mi></mrow></mtd>" ++
            "<mtd columnalign=\"right\"><mrow><mi>c</mi></mrow></mtd>" ++
            "</mtr></mtable></mrow></math>",
        output,
    );
}

test "renders bounded array vertical separators as fixed column lines" {
    const source = "\\begin{array}{l|cr}a&b&c\\end{array}";
    var parse_result = try parser.parseAllocWithProfile(
        std.testing.allocator,
        source,
        .{},
        .ams,
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    const options: options_module.Options = .{ .profile = .ams };
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, options);
    defer normalized.deinit();
    const output = try renderAlloc(std.testing.allocator, &parsed, &normalized, options);
    defer std.testing.allocator.free(output);

    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow>" ++
            "<mtable columnlines=\"solid none\"><mtr>" ++
            "<mtd columnalign=\"left\"><mrow><mi>a</mi></mrow></mtd>" ++
            "<mtd><mrow><mi>b</mi></mrow></mtd>" ++
            "<mtd columnalign=\"right\"><mrow><mi>c</mi></mrow></mtd>" ++
            "</mtr></mtable></mrow></math>",
        output,
    );
}

test "propagates writer failure" {
    var parse_result = try parser.parseAlloc(std.testing.allocator, "x+1", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    var buffer: [12]u8 = undefined;
    var writer: Writer = .fixed(&buffer);
    try std.testing.expectError(error.WriteFailed, render(&parsed, &normalized, .{}, &writer));
}

fn exerciseRenderAllocationFailures(allocator: Allocator) !void {
    var parse_result = try parser.parseAlloc(std.testing.allocator, "\\frac{\\alpha_i}{\\sqrt{x}}", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalize.normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();
    const output = try renderAlloc(allocator, &parsed, &normalized, .{});
    defer allocator.free(output);
}

test "allocated MathML rendering cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseRenderAllocationFailures,
        .{},
    );
}

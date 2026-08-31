//! Backend-neutral style resolution and semantic tree normalization.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const ast = @import("ast.zig");
const command_registry = @import("command_registry.zig");
const options_module = @import("options.zig");
const parser = @import("parser.zig");
const Span = @import("diagnostic.zig").Span;

pub const NodeIndex = u32;

pub const Style = enum {
    display,
    text,
    script,
    script_script,
};

pub const ScriptPlacement = enum {
    side,
    limits,
};

pub const ChildRange = struct {
    start: u32,
    len: u32,

    pub fn slice(range: ChildRange, children: []const NodeIndex) ?[]const NodeIndex {
        const start: usize = @intCast(range.start);
        const len: usize = @intCast(range.len);
        if (start > children.len or len > children.len - start) return null;
        return children[start .. start + len];
    }
};

pub const Scripts = struct {
    base: NodeIndex,
    subscript: ?NodeIndex,
    superscript: ?NodeIndex,
    placement: ScriptPlacement,
    promoted_operator: bool,
};

pub const Fraction = struct {
    numerator: NodeIndex,
    denominator: NodeIndex,
    kind: command_registry.FractionKind,
};

pub const Root = struct {
    radicand: NodeIndex,
    index: ?NodeIndex,
};

pub const Annotation = struct {
    base: NodeIndex,
    annotation: NodeIndex,
};

pub const Accent = struct {
    body: NodeIndex,
    kind: command_registry.Accent,
};

pub const Alphabet = struct {
    body: NodeIndex,
    kind: command_registry.MathAlphabet,
};

pub const Styled = struct {
    body: NodeIndex,
    kind: command_registry.MathStyle,
};

pub const Sized = struct {
    body: NodeIndex,
    kind: command_registry.MathSize,
};

pub const Colored = struct {
    body: NodeIndex,
    kind: command_registry.MathColor,
};

pub const Fence = struct {
    left: ast.FenceDelimiter,
    body: NodeIndex,
    right: ast.FenceDelimiter,
};

pub const Table = struct {
    rows: ChildRange,
    kind: ast.TableKind,
};

pub const Array = struct {
    table: NodeIndex,
    columns: ChildRange,
};

pub const TableRow = struct {
    cells: ChildRange,
};

pub const Data = union(enum) {
    row: ChildRange,
    scripts: Scripts,
    fraction: Fraction,
    root: Root,
    text: Span,
    operator_name: Span,
    parenthesized_modulo: NodeIndex,
    accent: Accent,
    math_alphabet: Alphabet,
    math_style: Styled,
    math_size: Sized,
    math_color: Colored,
    overline: NodeIndex,
    underline: NodeIndex,
    overbrace: NodeIndex,
    underbrace: NodeIndex,
    overset: Annotation,
    underset: Annotation,
    fence: Fence,
    table: Table,
    array: Array,
    table_row: TableRow,
    column_alignment: ast.ColumnAlignment,
    spacing: command_registry.Spacing,
    symbol: command_registry.Symbol,
    named_operator: command_registry.NamedOperator,
    relax,
    identifier,
    number,
    operator,
    punctuation,
};

pub const Node = struct {
    span: Span,
    style: Style,
    data: Data,
};

pub const Document = struct {
    allocator: Allocator,
    node_items: []Node,
    child_items: []NodeIndex,
    root_index: NodeIndex,

    pub fn deinit(document: *Document) void {
        document.allocator.free(document.child_items);
        document.allocator.free(document.node_items);
        document.* = undefined;
    }

    pub fn root(document: Document) NodeIndex {
        return document.root_index;
    }

    pub fn nodeCount(document: Document) usize {
        return document.node_items.len;
    }

    pub fn node(document: Document, index: NodeIndex) ?*const Node {
        const item_index: usize = @intCast(index);
        if (item_index >= document.node_items.len) return null;
        return &document.node_items[item_index];
    }

    pub fn children(document: Document, range: ChildRange) ?[]const NodeIndex {
        return range.slice(document.child_items);
    }

    pub fn rowChildren(document: Document, index: NodeIndex) ?[]const NodeIndex {
        const item = document.node(index) orelse return null;
        return switch (item.data) {
            .row => |range| document.children(range),
            else => null,
        };
    }

    pub fn tableRows(document: Document, index: NodeIndex) ?[]const NodeIndex {
        const item = document.node(index) orelse return null;
        return switch (item.data) {
            .table => |table| document.children(table.rows),
            else => null,
        };
    }

    pub fn tableCells(document: Document, index: NodeIndex) ?[]const NodeIndex {
        const item = document.node(index) orelse return null;
        return switch (item.data) {
            .table_row => |row| document.children(row.cells),
            else => null,
        };
    }

    pub fn hasEmptyLeadingAlignmentColumn(document: Document, table: Table) bool {
        switch (table.kind) {
            .aligned, .aligned_at, .split => {},
            else => return false,
        }
        const rows = document.children(table.rows) orelse return false;
        if (rows.len == 0) return false;
        for (rows) |row| {
            const cells = document.tableCells(row) orelse return false;
            if (cells.len < 2) return false;
            const leading = document.rowChildren(cells[0]) orelse return false;
            if (leading.len != 0) return false;
        }
        return true;
    }
};

const Normalizer = struct {
    allocator: Allocator,
    parsed_tree: *const ast.Tree,
    nodes: ArrayList(Node) = .empty,
    child_indices: ArrayList(NodeIndex) = .empty,

    fn deinit(normalizer: *Normalizer) void {
        normalizer.child_indices.deinit(normalizer.allocator);
        normalizer.nodes.deinit(normalizer.allocator);
    }

    fn build(normalizer: *Normalizer, root_style: Style) Allocator.Error!Document {
        const root = try normalizer.normalizeNode(normalizer.parsed_tree.root(), root_style);
        const nodes = try normalizer.nodes.toOwnedSlice(normalizer.allocator);
        errdefer normalizer.allocator.free(nodes);
        const children = try normalizer.child_indices.toOwnedSlice(normalizer.allocator);
        return .{
            .allocator = normalizer.allocator,
            .node_items = nodes,
            .child_items = children,
            .root_index = root,
        };
    }

    fn normalizeNode(
        normalizer: *Normalizer,
        parsed_index: ast.NodeIndex,
        style: Style,
    ) Allocator.Error!NodeIndex {
        const parsed_node = normalizer.parsed_tree.node(parsed_index).?;
        return switch (parsed_node.data) {
            .row => |range| normalizer.normalizeRow(parsed_node.span, range, style),
            .group => |body| normalizer.normalizeNode(body, style),
            .subscript => |script| normalizer.normalizeScripts(
                parsed_node.span,
                script.base,
                script.script,
                null,
                style,
            ),
            .superscript => |script| normalizer.normalizeScripts(
                parsed_node.span,
                script.base,
                null,
                script.script,
                style,
            ),
            .subsup => |scripts| normalizer.normalizeScripts(
                parsed_node.span,
                scripts.base,
                scripts.subscript,
                scripts.superscript,
                style,
            ),
            .limit_modified => |modified| normalizer.normalizeNode(modified.base, style),
            .math_operator => |operator| normalizer.normalizeNode(operator.body, style),
            .fraction => |fraction| normalizer.addNode(.{
                .span = parsed_node.span,
                .style = style,
                .data = .{ .fraction = .{
                    .numerator = try normalizer.normalizeNode(
                        fraction.numerator,
                        fractionChildStyle(fractionBaseStyle(fraction.kind, style)),
                    ),
                    .denominator = try normalizer.normalizeNode(
                        fraction.denominator,
                        fractionChildStyle(fractionBaseStyle(fraction.kind, style)),
                    ),
                    .kind = fraction.kind,
                } },
            }),
            .root => |root| normalizer.addNode(.{
                .span = parsed_node.span,
                .style = style,
                .data = .{ .root = .{
                    .radicand = try normalizer.normalizeNode(root.radicand, style),
                    .index = if (root.index) |index|
                        try normalizer.normalizeNode(index, .script_script)
                    else
                        null,
                } },
            }),
            .text => |content| normalizer.addLeaf(parsed_node.span, style, .{ .text = content }),
            .operator_name => |content| normalizer.addLeaf(
                parsed_node.span,
                style,
                .{ .operator_name = content },
            ),
            .parenthesized_modulo => |body| normalizer.addUnary(
                parsed_node.span,
                body,
                style,
                .parenthesized_modulo,
            ),
            .accent => |accent| normalizer.addNode(.{
                .span = parsed_node.span,
                .style = style,
                .data = .{ .accent = .{
                    .body = try normalizer.normalizeNode(accent.body, style),
                    .kind = accent.kind,
                } },
            }),
            .math_alphabet => |alphabet| normalizer.addNode(.{
                .span = parsed_node.span,
                .style = style,
                .data = .{ .math_alphabet = .{
                    .body = try normalizer.normalizeNode(alphabet.body, style),
                    .kind = alphabet.kind,
                } },
            }),
            .math_style => |styled| normalizer.addNode(.{
                .span = parsed_node.span,
                .style = style,
                .data = .{ .math_style = .{
                    .body = try normalizer.normalizeNode(styled.body, styleForCommand(styled.kind)),
                    .kind = styled.kind,
                } },
            }),
            .math_size => |sized| normalizer.addNode(.{
                .span = parsed_node.span,
                .style = style,
                .data = .{ .math_size = .{
                    .body = try normalizer.normalizeNode(sized.body, style),
                    .kind = sized.kind,
                } },
            }),
            .math_color => |colored| normalizer.addNode(.{
                .span = parsed_node.span,
                .style = style,
                .data = .{ .math_color = .{
                    .body = try normalizer.normalizeNode(colored.body, style),
                    .kind = colored.kind,
                } },
            }),
            .overline => |body| normalizer.addUnary(parsed_node.span, body, style, .overline),
            .underline => |body| normalizer.addUnary(parsed_node.span, body, style, .underline),
            .overbrace => |body| normalizer.addUnary(parsed_node.span, body, style, .overbrace),
            .underbrace => |body| normalizer.addUnary(parsed_node.span, body, style, .underbrace),
            .overset => |annotation| normalizer.normalizeAnnotation(
                parsed_node.span,
                annotation,
                style,
                .overset,
            ),
            .underset => |annotation| normalizer.normalizeAnnotation(
                parsed_node.span,
                annotation,
                style,
                .underset,
            ),
            .fence => |fence| normalizer.addNode(.{
                .span = parsed_node.span,
                .style = style,
                .data = .{ .fence = .{
                    .left = fence.left,
                    .body = try normalizer.normalizeNode(fence.body, style),
                    .right = fence.right,
                } },
            }),
            .table => |table| normalizer.normalizeTable(parsed_node.span, table, style),
            .array => |array| normalizer.normalizeArray(parsed_node.span, array, style),
            .table_row => |row| normalizer.normalizeTableRow(parsed_node.span, row, style),
            .column_alignment => |alignment| normalizer.addLeaf(
                parsed_node.span,
                style,
                .{ .column_alignment = alignment },
            ),
            .spacing => |spacing| normalizer.addLeaf(parsed_node.span, style, .{ .spacing = spacing }),
            .symbol => |symbol| normalizer.addLeaf(parsed_node.span, style, .{ .symbol = symbol }),
            .named_operator => |operator| normalizer.addLeaf(
                parsed_node.span,
                style,
                .{ .named_operator = operator },
            ),
            .relax => normalizer.addLeaf(parsed_node.span, style, .relax),
            .identifier => normalizer.addLeaf(parsed_node.span, style, .identifier),
            .number => normalizer.addLeaf(parsed_node.span, style, .number),
            .operator => normalizer.addLeaf(parsed_node.span, style, .operator),
            .punctuation => normalizer.addLeaf(parsed_node.span, style, .punctuation),
        };
    }

    fn normalizeRow(
        normalizer: *Normalizer,
        span: Span,
        parsed_range: ast.ChildRange,
        style: Style,
    ) Allocator.Error!NodeIndex {
        const parsed_children = normalizer.parsed_tree.children(parsed_range).?;
        var children: ArrayList(NodeIndex) = .empty;
        defer children.deinit(normalizer.allocator);
        for (parsed_children) |child| {
            try children.append(normalizer.allocator, try normalizer.normalizeNode(child, style));
        }
        const start: u32 = @intCast(normalizer.child_indices.items.len);
        const len: u32 = @intCast(children.items.len);
        try normalizer.child_indices.appendSlice(normalizer.allocator, children.items);
        return normalizer.addNode(.{
            .span = span,
            .style = style,
            .data = .{ .row = .{ .start = start, .len = len } },
        });
    }

    fn normalizeTable(
        normalizer: *Normalizer,
        span: Span,
        parsed_table: ast.Table,
        style: Style,
    ) Allocator.Error!NodeIndex {
        const parsed_rows = normalizer.parsed_tree.children(parsed_table.rows).?;
        const content_style: Style = switch (parsed_table.kind) {
            .substack, .small_matrix => .script,
            .aligned, .aligned_at, .split, .gathered, .multline => .display,
            else => tableCellStyle(style),
        };
        var rows: ArrayList(NodeIndex) = .empty;
        defer rows.deinit(normalizer.allocator);
        for (parsed_rows) |row| {
            try rows.append(
                normalizer.allocator,
                try normalizer.normalizeNode(row, content_style),
            );
        }
        const start: u32 = @intCast(normalizer.child_indices.items.len);
        const len: u32 = @intCast(rows.items.len);
        try normalizer.child_indices.appendSlice(normalizer.allocator, rows.items);
        return normalizer.addNode(.{
            .span = span,
            .style = style,
            .data = .{ .table = .{
                .rows = .{ .start = start, .len = len },
                .kind = parsed_table.kind,
            } },
        });
    }

    fn normalizeArray(
        normalizer: *Normalizer,
        span: Span,
        parsed_array: ast.Array,
        style: Style,
    ) Allocator.Error!NodeIndex {
        return normalizer.addNode(.{
            .span = span,
            .style = style,
            .data = .{ .array = .{
                .table = try normalizer.normalizeNode(parsed_array.table, style),
                .columns = try normalizer.normalizeMetadataRange(parsed_array.columns, style),
            } },
        });
    }

    fn normalizeMetadataRange(
        normalizer: *Normalizer,
        parsed_range: ast.ChildRange,
        style: Style,
    ) Allocator.Error!ChildRange {
        const parsed_children = normalizer.parsed_tree.children(parsed_range).?;
        var children: ArrayList(NodeIndex) = .empty;
        defer children.deinit(normalizer.allocator);
        for (parsed_children) |child| {
            try children.append(normalizer.allocator, try normalizer.normalizeNode(child, style));
        }
        const start: u32 = @intCast(normalizer.child_indices.items.len);
        const len: u32 = @intCast(children.items.len);
        try normalizer.child_indices.appendSlice(normalizer.allocator, children.items);
        return .{ .start = start, .len = len };
    }

    fn normalizeTableRow(
        normalizer: *Normalizer,
        span: Span,
        parsed_row: ast.TableRow,
        style: Style,
    ) Allocator.Error!NodeIndex {
        const parsed_cells = normalizer.parsed_tree.children(parsed_row.cells).?;
        var cells: ArrayList(NodeIndex) = .empty;
        defer cells.deinit(normalizer.allocator);
        for (parsed_cells) |cell| {
            try cells.append(normalizer.allocator, try normalizer.normalizeNode(cell, style));
        }
        const start: u32 = @intCast(normalizer.child_indices.items.len);
        const len: u32 = @intCast(cells.items.len);
        try normalizer.child_indices.appendSlice(normalizer.allocator, cells.items);
        return normalizer.addNode(.{
            .span = span,
            .style = style,
            .data = .{ .table_row = .{ .cells = .{ .start = start, .len = len } } },
        });
    }

    fn normalizeScripts(
        normalizer: *Normalizer,
        span: Span,
        parsed_base: ast.NodeIndex,
        parsed_subscript: ?ast.NodeIndex,
        parsed_superscript: ?ast.NodeIndex,
        style: Style,
    ) Allocator.Error!NodeIndex {
        const base_style = normalizer.styleForParsedBase(parsed_base, style);
        return normalizer.addNode(.{
            .span = span,
            .style = style,
            .data = .{ .scripts = .{
                .base = try normalizer.normalizeNode(parsed_base, base_style),
                .subscript = if (parsed_subscript) |subscript|
                    try normalizer.normalizeNode(subscript, scriptStyle(base_style))
                else
                    null,
                .superscript = if (parsed_superscript) |superscript|
                    try normalizer.normalizeNode(superscript, scriptStyle(base_style))
                else
                    null,
                .placement = if (normalizer.limitModifier(parsed_base)) |modifier| switch (modifier) {
                    .limits => .limits,
                    .no_limits => .side,
                } else normalizer.scriptPlacement(parsed_base, base_style),
                .promoted_operator = normalizer.isPromotedOperator(parsed_base),
            } },
        });
    }

    fn normalizeAnnotation(
        normalizer: *Normalizer,
        span: Span,
        parsed_annotation: ast.Annotation,
        style: Style,
        comptime tag: std.meta.Tag(Data),
    ) Allocator.Error!NodeIndex {
        return normalizer.addNode(.{
            .span = span,
            .style = style,
            .data = @unionInit(Data, @tagName(tag), Annotation{
                .base = try normalizer.normalizeNode(parsed_annotation.base, style),
                .annotation = try normalizer.normalizeNode(
                    parsed_annotation.annotation,
                    scriptStyle(style),
                ),
            }),
        });
    }

    fn addUnary(
        normalizer: *Normalizer,
        span: Span,
        parsed_body: ast.NodeIndex,
        style: Style,
        comptime tag: std.meta.Tag(Data),
    ) Allocator.Error!NodeIndex {
        return normalizer.addNode(.{
            .span = span,
            .style = style,
            .data = @unionInit(
                Data,
                @tagName(tag),
                try normalizer.normalizeNode(parsed_body, style),
            ),
        });
    }

    fn addLeaf(
        normalizer: *Normalizer,
        span: Span,
        style: Style,
        data: Data,
    ) Allocator.Error!NodeIndex {
        return normalizer.addNode(.{ .span = span, .style = style, .data = data });
    }

    fn addNode(normalizer: *Normalizer, node: Node) Allocator.Error!NodeIndex {
        const index: NodeIndex = @intCast(normalizer.nodes.items.len);
        try normalizer.nodes.append(normalizer.allocator, node);
        return index;
    }

    fn scriptPlacement(
        normalizer: Normalizer,
        parsed_base: ast.NodeIndex,
        style: Style,
    ) ScriptPlacement {
        if (style != .display) return .side;
        const limit_behavior = normalizer.limitBehavior(parsed_base) orelse return .side;
        return switch (limit_behavior) {
            .display_limits => .limits,
            .scripts => .side,
        };
    }

    fn limitModifier(
        normalizer: Normalizer,
        parsed_index: ast.NodeIndex,
    ) ?command_registry.LimitModifier {
        return switch (normalizer.parsed_tree.node(parsed_index).?.data) {
            .limit_modified => |modified| modified.modifier,
            else => null,
        };
    }

    fn isPromotedOperator(normalizer: Normalizer, parsed_index: ast.NodeIndex) bool {
        const node = normalizer.parsed_tree.node(parsed_index).?;
        return switch (node.data) {
            .math_operator => true,
            .math_style => |styled| normalizer.isPromotedOperator(styled.body),
            .math_size => |sized| normalizer.isPromotedOperator(sized.body),
            .math_color => |colored| normalizer.isPromotedOperator(colored.body),
            .limit_modified => |modified| normalizer.isPromotedOperator(modified.base),
            .group => |body| normalizer.isPromotedOperator(body),
            .row => |range| row: {
                const children = normalizer.parsed_tree.children(range).?;
                break :row children.len == 1 and normalizer.isPromotedOperator(children[0]);
            },
            else => false,
        };
    }

    fn limitBehavior(normalizer: Normalizer, parsed_index: ast.NodeIndex) ?command_registry.LimitBehavior {
        const base = normalizer.parsed_tree.node(parsed_index).?;
        return switch (base.data) {
            .symbol => |value| command_registry.lookupSymbol(value).limit_behavior,
            .named_operator => |value| command_registry.lookupNamedOperator(value).limit_behavior,
            .math_operator => |operator| operator.limit_behavior,
            .math_style => |styled| normalizer.limitBehavior(styled.body),
            .math_size => |sized| normalizer.limitBehavior(sized.body),
            .math_color => |colored| normalizer.limitBehavior(colored.body),
            .limit_modified => |modified| normalizer.limitBehavior(modified.base),
            .group => |body| normalizer.limitBehavior(body),
            .row => |range| row: {
                const children = normalizer.parsed_tree.children(range).?;
                if (children.len != 1) break :row null;
                break :row normalizer.limitBehavior(children[0]);
            },
            else => null,
        };
    }

    fn styleForParsedBase(
        normalizer: Normalizer,
        parsed_index: ast.NodeIndex,
        inherited: Style,
    ) Style {
        return switch (normalizer.parsed_tree.node(parsed_index).?.data) {
            .math_style => |styled| styleForCommand(styled.kind),
            .math_size => |sized| normalizer.styleForParsedBase(sized.body, inherited),
            .math_color => |colored| normalizer.styleForParsedBase(colored.body, inherited),
            .limit_modified => |modified| normalizer.styleForParsedBase(modified.base, inherited),
            .math_operator => |operator| normalizer.styleForParsedBase(operator.body, inherited),
            else => inherited,
        };
    }
};

pub fn normalizeAlloc(
    allocator: Allocator,
    parsed: *const parser.ParsedDocument,
    options: options_module.Options,
) Allocator.Error!Document {
    var normalizer: Normalizer = .{
        .allocator = allocator,
        .parsed_tree = parsed.tree(),
    };
    defer normalizer.deinit();
    const root_style: Style = switch (options.display_mode) {
        .inline_math => .text,
        .display_math => .display,
    };
    return normalizer.build(root_style);
}

fn scriptStyle(style: Style) Style {
    return switch (style) {
        .display, .text => .script,
        .script, .script_script => .script_script,
    };
}

fn styleForCommand(style: command_registry.MathStyle) Style {
    return switch (style) {
        .display => .display,
        .text => .text,
        .script => .script,
        .script_script => .script_script,
    };
}

fn fractionChildStyle(style: Style) Style {
    return switch (style) {
        .display => .text,
        .text => .script,
        .script, .script_script => .script_script,
    };
}

fn fractionBaseStyle(kind: command_registry.FractionKind, inherited: Style) Style {
    return switch (kind) {
        .display => .display,
        .text => .text,
        .standard, .binomial => inherited,
    };
}

fn tableCellStyle(style: Style) Style {
    return switch (style) {
        .display, .text => .text,
        .script => .script,
        .script_script => .script_script,
    };
}

fn expectParsed(result: parser.Result) !parser.ParsedDocument {
    return switch (result) {
        .document => |parsed| parsed,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

test "normalization removes group wrappers and propagates styles" {
    var parse_result = try parser.parseAlloc(std.testing.allocator, "\\frac{{a}}{b_i}", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalizeAlloc(std.testing.allocator, &parsed, .{ .display_mode = .display_math });
    defer normalized.deinit();

    const root = normalized.node(normalized.root()).?;
    try std.testing.expectEqual(Style.display, root.style);
    const root_children = normalized.rowChildren(normalized.root()).?;
    const fraction = switch (normalized.node(root_children[0]).?.data) {
        .fraction => |value| value,
        else => return error.ExpectedFraction,
    };
    try std.testing.expectEqual(Style.text, normalized.node(fraction.numerator).?.style);
    try std.testing.expectEqual(Style.text, normalized.node(fraction.denominator).?.style);
    const denominator_children = normalized.rowChildren(fraction.denominator).?;
    const scripts = switch (normalized.node(denominator_children[0]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(Style.script, normalized.node(scripts.subscript.?).?.style);
    try std.testing.expect(normalized.nodeCount() < parsed.tree().nodeCount());
}

test "normalization resolves large operator limit placement" {
    var parse_result = try parser.parseAlloc(std.testing.allocator, "\\sum_i^n+\\int_0^1", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);

    var display = try normalizeAlloc(std.testing.allocator, &parsed, .{ .display_mode = .display_math });
    defer display.deinit();
    const display_children = display.rowChildren(display.root()).?;
    const display_sum = switch (display.node(display_children[0]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    const display_integral = switch (display.node(display_children[2]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(ScriptPlacement.limits, display_sum.placement);
    try std.testing.expectEqual(ScriptPlacement.side, display_integral.placement);

    var inline_document = try normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer inline_document.deinit();
    const inline_children = inline_document.rowChildren(inline_document.root()).?;
    const inline_sum = switch (inline_document.node(inline_children[0]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(ScriptPlacement.side, inline_sum.placement);
}

test "explicit limit modifiers override style and operator defaults" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\int\\limits_0^1+\\sum\\nolimits_i^n",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);

    var inline_document = try normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer inline_document.deinit();
    const inline_children = inline_document.rowChildren(inline_document.root()).?;
    const inline_integral = switch (inline_document.node(inline_children[0]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(ScriptPlacement.limits, inline_integral.placement);

    var display = try normalizeAlloc(std.testing.allocator, &parsed, .{
        .display_mode = .display_math,
    });
    defer display.deinit();
    const display_children = display.rowChildren(display.root()).?;
    const display_sum = switch (display.node(display_children[2]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(ScriptPlacement.side, display_sum.placement);
}

test "custom math operators use display limits and accept overrides" {
    var parse_result = try parser.parseAlloc(
        std.testing.allocator,
        "\\operatorname*{argmax}_x+\\mathop{F}_n+\\mathop{G}\\nolimits_k",
        .{},
    );
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);

    var display = try normalizeAlloc(std.testing.allocator, &parsed, .{
        .display_mode = .display_math,
    });
    defer display.deinit();
    const display_children = display.rowChildren(display.root()).?;
    for ([_]usize{ 0, 2 }) |index| {
        const scripts = switch (display.node(display_children[index]).?.data) {
            .scripts => |value| value,
            else => return error.ExpectedScripts,
        };
        try std.testing.expectEqual(ScriptPlacement.limits, scripts.placement);
        try std.testing.expect(scripts.promoted_operator);
    }
    const overridden = switch (display.node(display_children[4]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(ScriptPlacement.side, overridden.placement);
    try std.testing.expect(overridden.promoted_operator);

    var inline_document = try normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer inline_document.deinit();
    const inline_children = inline_document.rowChildren(inline_document.root()).?;
    for ([_]usize{ 0, 2 }) |index| {
        const scripts = switch (inline_document.node(inline_children[index]).?.data) {
            .scripts => |value| value,
            else => return error.ExpectedScripts,
        };
        try std.testing.expectEqual(ScriptPlacement.side, scripts.placement);
        try std.testing.expect(scripts.promoted_operator);
    }
}

test "normalization preserves accent style and resolves named operator limits" {
    var parse_result = try parser.parseAlloc(std.testing.allocator, "\\hat{x}+\\lim_{x\\to0}+\\sin^2", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);

    var display = try normalizeAlloc(std.testing.allocator, &parsed, .{ .display_mode = .display_math });
    defer display.deinit();
    const children = display.rowChildren(display.root()).?;
    const accent = switch (display.node(children[0]).?.data) {
        .accent => |value| value,
        else => return error.ExpectedAccent,
    };
    try std.testing.expectEqual(command_registry.Accent.hat, accent.kind);
    try std.testing.expectEqual(Style.display, display.node(accent.body).?.style);

    const limit = switch (display.node(children[2]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(ScriptPlacement.limits, limit.placement);
    const sine = switch (display.node(children[4]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(ScriptPlacement.side, sine.placement);

    var inline_document = try normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer inline_document.deinit();
    const inline_children = inline_document.rowChildren(inline_document.root()).?;
    const inline_limit = switch (inline_document.node(inline_children[2]).?.data) {
        .scripts => |value| value,
        else => return error.ExpectedScripts,
    };
    try std.testing.expectEqual(ScriptPlacement.side, inline_limit.placement);
}

test "normalization assigns root indices and annotations script style" {
    var parse_result = try parser.parseAlloc(std.testing.allocator, "\\overset{n}{\\sqrt[3]{x}}", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalizeAlloc(std.testing.allocator, &parsed, .{});
    defer normalized.deinit();

    const root_children = normalized.rowChildren(normalized.root()).?;
    const over = switch (normalized.node(root_children[0]).?.data) {
        .overset => |value| value,
        else => return error.ExpectedOverset,
    };
    try std.testing.expectEqual(Style.script, normalized.node(over.annotation).?.style);
    const base_children = normalized.rowChildren(over.base).?;
    const radical = switch (normalized.node(base_children[0]).?.data) {
        .root => |value| value,
        else => return error.ExpectedRoot,
    };
    try std.testing.expectEqual(Style.script_script, normalized.node(radical.index.?).?.style);
}

fn exerciseAllocationFailures(allocator: Allocator) !void {
    var parse_result = try parser.parseAlloc(allocator, "\\left(\\sum_i^n+\\frac{\\sqrt[3]{x}}{y}\\right)", .{});
    defer parse_result.deinit();
    const parsed = try expectParsed(parse_result);
    var normalized = try normalizeAlloc(allocator, &parsed, .{ .display_mode = .display_math });
    defer normalized.deinit();
}

test "normalization cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

//! Owned semantic expression tree.

const std = @import("std");
const Allocator = std.mem.Allocator;
const command_registry = @import("command_registry.zig");
const AccentKind = command_registry.Accent;
const NamedOperator = command_registry.NamedOperator;
const MathAlphabet = command_registry.MathAlphabet;
const Spacing = command_registry.Spacing;
const Symbol = command_registry.Symbol;
const Span = @import("diagnostic.zig").Span;

pub const NodeIndex = u32;

pub const ChildRange = struct {
    start: u32,
    len: u32,

    pub fn slice(range: ChildRange, child_items: []const NodeIndex) ?[]const NodeIndex {
        const start: usize = @intCast(range.start);
        const len: usize = @intCast(range.len);
        if (start > child_items.len) return null;
        if (len > child_items.len - start) return null;
        return child_items[start .. start + len];
    }
};

pub const Script = struct {
    base: NodeIndex,
    script: NodeIndex,
};

pub const Subsup = struct {
    base: NodeIndex,
    subscript: NodeIndex,
    superscript: NodeIndex,
};

pub const LimitModified = struct {
    base: NodeIndex,
    modifier: command_registry.LimitModifier,
};

pub const MathOperator = struct {
    body: NodeIndex,
    limit_behavior: command_registry.LimitBehavior,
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
    kind: AccentKind,
};

pub const Alphabet = struct {
    body: NodeIndex,
    kind: MathAlphabet,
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

pub const FenceDelimiter = enum {
    left_parenthesis,
    right_parenthesis,
    left_bracket,
    right_bracket,
    left_brace,
    right_brace,
    vertical_bar,
    left_angle,
    right_angle,
    left_floor,
    right_floor,
    left_ceiling,
    right_ceiling,
    double_vertical,
    invisible,
};

pub const Fence = struct {
    left: FenceDelimiter,
    body: NodeIndex,
    right: FenceDelimiter,
};

/// Presentation selected by an AMS table-like environment. The parser stores
/// rows and cells independently of delimiters so normalization and output
/// backends do not need to reinterpret environment names.
pub const TableKind = enum {
    array,
    matrix,
    parenthesized_matrix,
    bracketed_matrix,
    braced_matrix,
    determinant,
    double_determinant,
    cases,
    aligned,
    aligned_at,
    split,
    gathered,
    multline,
    substack,
    small_matrix,
};

pub const ColumnAlignment = enum {
    left,
    center,
    right,
    left_with_separator,
    center_with_separator,
    right_with_separator,

    pub fn withoutSeparator(alignment: ColumnAlignment) ColumnAlignment {
        return switch (alignment) {
            .left, .left_with_separator => .left,
            .center, .center_with_separator => .center,
            .right, .right_with_separator => .right,
        };
    }

    pub fn hasSeparator(alignment: ColumnAlignment) bool {
        return switch (alignment) {
            .left_with_separator, .center_with_separator, .right_with_separator => true,
            .left, .center, .right => false,
        };
    }
};

pub const Table = struct {
    rows: ChildRange,
    kind: TableKind,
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
    group: NodeIndex,
    subscript: Script,
    superscript: Script,
    subsup: Subsup,
    limit_modified: LimitModified,
    math_operator: MathOperator,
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
    column_alignment: ColumnAlignment,
    spacing: Spacing,
    symbol: Symbol,
    named_operator: NamedOperator,
    relax,
    identifier,
    number,
    operator,
    punctuation,
};

pub const Node = struct {
    span: Span,
    data: Data,
};

/// Owns node and child-index storage. Node spans index source owned by the
/// parsed document that contains this tree.
pub const Tree = struct {
    allocator: Allocator,
    node_items: []Node,
    child_items: []NodeIndex,
    root_index: NodeIndex,

    pub fn initOwned(
        allocator: Allocator,
        nodes: []Node,
        child_indices: []NodeIndex,
        root_node: NodeIndex,
    ) Tree {
        return .{
            .allocator = allocator,
            .node_items = nodes,
            .child_items = child_indices,
            .root_index = root_node,
        };
    }

    pub fn deinit(tree: *Tree) void {
        tree.allocator.free(tree.child_items);
        tree.allocator.free(tree.node_items);
        tree.* = undefined;
    }

    pub fn root(tree: Tree) NodeIndex {
        return tree.root_index;
    }

    pub fn nodeCount(tree: Tree) usize {
        return tree.node_items.len;
    }

    pub fn node(tree: Tree, index: NodeIndex) ?*const Node {
        const item_index: usize = @intCast(index);
        if (item_index >= tree.node_items.len) return null;
        return &tree.node_items[item_index];
    }

    pub fn children(tree: Tree, range: ChildRange) ?[]const NodeIndex {
        return range.slice(tree.child_items);
    }

    pub fn rowChildren(tree: Tree, index: NodeIndex) ?[]const NodeIndex {
        const item = tree.node(index) orelse return null;
        return switch (item.data) {
            .row => |range| tree.children(range),
            else => null,
        };
    }

    pub fn tableRows(tree: Tree, index: NodeIndex) ?[]const NodeIndex {
        const item = tree.node(index) orelse return null;
        return switch (item.data) {
            .table => |table| tree.children(table.rows),
            else => null,
        };
    }

    pub fn tableCells(tree: Tree, index: NodeIndex) ?[]const NodeIndex {
        const item = tree.node(index) orelse return null;
        return switch (item.data) {
            .table_row => |row| tree.children(row.cells),
            else => null,
        };
    }
};

test "child ranges reject invalid storage bounds" {
    const children = [_]NodeIndex{ 2, 4, 6 };

    try std.testing.expectEqualSlices(
        NodeIndex,
        &.{ 4, 6 },
        (ChildRange{ .start = 1, .len = 2 }).slice(&children).?,
    );
    try std.testing.expectEqual(
        @as(?[]const NodeIndex, null),
        (ChildRange{ .start = 4, .len = 0 }).slice(&children),
    );
    try std.testing.expectEqual(
        @as(?[]const NodeIndex, null),
        (ChildRange{ .start = 2, .len = 2 }).slice(&children),
    );
}

test "table metadata keeps presentation separate from row storage" {
    const table: Table = .{
        .rows = .{ .start = 2, .len = 3 },
        .kind = .parenthesized_matrix,
    };
    const row: TableRow = .{ .cells = .{ .start = 5, .len = 2 } };

    try std.testing.expectEqual(TableKind.parenthesized_matrix, table.kind);
    try std.testing.expectEqual(@as(u32, 3), table.rows.len);
    try std.testing.expectEqual(@as(u32, 2), row.cells.len);
}

//! Owned, acyclic tree of backend-neutral visual layout primitives.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const Span = @import("../diagnostic.zig").Span;
const command_registry = @import("../command_registry.zig");
const metrics = @import("metrics.zig");
const MathUnit = @import("unit.zig").MathUnit;

pub const NodeIndex = u32;

pub const Limits = struct {
    max_boxes: u32 = 131_072,
    max_child_indices: u32 = 262_144,
    max_glyphs: u32 = 131_072,
    max_depth: u16 = 256,
    max_delimiter_parts: u16 = 64,
    max_output_bytes: u32 = 4 * 1024 * 1024,

    pub fn validate(limits: Limits) Error!void {
        if (limits.max_boxes == 0 or
            limits.max_child_indices == 0 or
            limits.max_glyphs == 0 or
            limits.max_depth == 0 or
            limits.max_delimiter_parts == 0 or
            limits.max_output_bytes == 0)
        {
            return error.InvalidLimits;
        }
    }
};

pub const Dimensions = struct {
    advance: MathUnit,
    height: MathUnit,
    depth: MathUnit,

    pub const zero: Dimensions = .{
        .advance = .zero,
        .height = .zero,
        .depth = .zero,
    };

    pub fn validate(dimensions: Dimensions) Error!void {
        if (dimensions.height.raw < 0 or dimensions.depth.raw < 0) return error.InvalidDimensions;
    }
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

pub const GlyphRange = struct {
    start: u32,
    len: u32,

    pub fn slice(range: GlyphRange, glyphs: []const Glyph) ?[]const Glyph {
        const start: usize = @intCast(range.start);
        const len: usize = @intCast(range.len);
        if (start > glyphs.len or len > glyphs.len - start) return null;
        return glyphs[start .. start + len];
    }
};

pub const Glyph = struct {
    scalar: u21,
    glyph_id: u16,
    requires_exact_glyph: bool = false,
    advance: MathUnit,
    italic_correction: MathUnit,
    skew: MathUnit,
    font_size: MathUnit = .one_em,

    pub fn fromMetrics(value: metrics.GlyphMetrics) Glyph {
        return .{
            .scalar = value.scalar,
            .glyph_id = value.glyph_id,
            .requires_exact_glyph = value.requires_exact_glyph,
            .advance = value.advance,
            .italic_correction = value.italic_correction,
            .skew = value.skew,
        };
    }
};

pub const Shifted = struct {
    body: NodeIndex,
    horizontal: MathUnit,
    vertical: MathUnit,
};

pub const Delimiter = struct {
    axis: Axis,
    scalar: u21,
    parts: ChildRange,
    assembled: bool,

    pub const Axis = enum { vertical, horizontal };
};

pub const AccessibilityBoundary = struct {
    body: NodeIndex,
    span: Span,
};

pub const StyleScope = struct {
    body: NodeIndex,
    kind: Kind,

    pub const Kind = union(enum) {
        alphabet: command_registry.MathAlphabet,
        math_style: command_registry.MathStyle,
        math_size: command_registry.MathSize,
        color: command_registry.MathColor,
        text,
    };
};

pub const Data = union(enum) {
    glyph_run: GlyphRange,
    horizontal_list: ChildRange,
    vertical_list: ChildRange,
    kern: MathUnit,
    rule,
    overlap: ChildRange,
    shifted: Shifted,
    delimiter: Delimiter,
    style_scope: StyleScope,
    accessibility_boundary: AccessibilityBoundary,
};

pub const Node = struct {
    dimensions: Dimensions,
    subtree_depth: u16,
    data: Data,
};

pub const Tree = struct {
    allocator: Allocator,
    node_items: []Node,
    child_items: []NodeIndex,
    glyph_items: []Glyph,
    root_index: NodeIndex,
    max_output_bytes: u32,

    pub fn deinit(tree: *Tree) void {
        tree.allocator.free(tree.glyph_items);
        tree.allocator.free(tree.child_items);
        tree.allocator.free(tree.node_items);
        tree.* = undefined;
    }

    pub fn root(tree: Tree) NodeIndex {
        return tree.root_index;
    }

    pub fn node(tree: Tree, index: NodeIndex) ?*const Node {
        const offset: usize = @intCast(index);
        if (offset >= tree.node_items.len) return null;
        return &tree.node_items[offset];
    }

    pub fn children(tree: Tree, range: ChildRange) ?[]const NodeIndex {
        return range.slice(tree.child_items);
    }

    pub fn glyphs(tree: Tree, range: GlyphRange) ?[]const Glyph {
        return range.slice(tree.glyph_items);
    }

    pub fn nodeCount(tree: Tree) usize {
        return tree.node_items.len;
    }

    pub fn outputLimit(tree: Tree) u32 {
        return tree.max_output_bytes;
    }
};

pub const Builder = struct {
    allocator: Allocator,
    limits: Limits,
    nodes: ArrayList(Node) = .empty,
    child_indices: ArrayList(NodeIndex) = .empty,
    glyph_values: ArrayList(Glyph) = .empty,

    pub fn init(allocator: Allocator, limits: Limits) Error!Builder {
        try limits.validate();
        return .{ .allocator = allocator, .limits = limits };
    }

    pub fn deinit(builder: *Builder) void {
        builder.glyph_values.deinit(builder.allocator);
        builder.child_indices.deinit(builder.allocator);
        builder.nodes.deinit(builder.allocator);
        builder.* = undefined;
    }

    pub fn addGlyphRun(
        builder: *Builder,
        glyphs: []const Glyph,
        dimensions: Dimensions,
    ) BuildError!NodeIndex {
        if (glyphs.len == 0) return error.EmptyPrimitive;
        try dimensions.validate();
        if (dimensions.advance.raw < 0) return error.InvalidDimensions;
        const range = try builder.appendGlyphs(glyphs);
        errdefer builder.glyph_values.shrinkRetainingCapacity(range.start);
        return builder.addNode(.{ .glyph_run = range }, dimensions, 1);
    }

    pub fn addHorizontalList(
        builder: *Builder,
        children: []const NodeIndex,
        dimensions: Dimensions,
    ) BuildError!NodeIndex {
        return builder.addList(.horizontal_list, children, dimensions);
    }

    pub fn addVerticalList(
        builder: *Builder,
        children: []const NodeIndex,
        dimensions: Dimensions,
    ) BuildError!NodeIndex {
        return builder.addList(.vertical_list, children, dimensions);
    }

    pub fn addOverlap(
        builder: *Builder,
        children: []const NodeIndex,
        dimensions: Dimensions,
    ) BuildError!NodeIndex {
        return builder.addList(.overlap, children, dimensions);
    }

    pub fn addKern(builder: *Builder, amount: MathUnit) BuildError!NodeIndex {
        return builder.addNode(.{ .kern = amount }, .{
            .advance = amount,
            .height = .zero,
            .depth = .zero,
        }, 1);
    }

    pub fn addRule(builder: *Builder, dimensions: Dimensions) BuildError!NodeIndex {
        try dimensions.validate();
        if (dimensions.advance.raw < 0) return error.InvalidDimensions;
        return builder.addNode(.rule, dimensions, 1);
    }

    pub fn addShifted(
        builder: *Builder,
        body: NodeIndex,
        horizontal: MathUnit,
        vertical: MathUnit,
        dimensions: Dimensions,
    ) BuildError!NodeIndex {
        try dimensions.validate();
        const depth = try builder.parentDepth(&.{body});
        return builder.addNode(.{ .shifted = .{
            .body = body,
            .horizontal = horizontal,
            .vertical = vertical,
        } }, dimensions, depth);
    }

    pub fn addDelimiter(
        builder: *Builder,
        axis: Delimiter.Axis,
        scalar: u21,
        parts: []const NodeIndex,
        assembled: bool,
        dimensions: Dimensions,
    ) BuildError!NodeIndex {
        if (parts.len == 0) return error.EmptyPrimitive;
        if (parts.len > builder.limits.max_delimiter_parts) return error.DelimiterPartLimitExceeded;
        try dimensions.validate();
        const depth = try builder.parentDepth(parts);
        const range = try builder.appendChildren(parts);
        errdefer builder.child_indices.shrinkRetainingCapacity(range.start);
        return builder.addNode(.{ .delimiter = .{
            .axis = axis,
            .scalar = scalar,
            .parts = range,
            .assembled = assembled,
        } }, dimensions, depth);
    }

    pub fn addAccessibilityBoundary(
        builder: *Builder,
        body: NodeIndex,
        span: Span,
    ) BuildError!NodeIndex {
        if (span.start > span.end) return error.InvalidSpan;
        const body_node = try builder.existingNode(body);
        const dimensions = body_node.dimensions;
        const depth = try builder.parentDepth(&.{body});
        return builder.addNode(.{ .accessibility_boundary = .{
            .body = body,
            .span = span,
        } }, dimensions, depth);
    }

    pub fn addStyleScope(
        builder: *Builder,
        body: NodeIndex,
        kind: StyleScope.Kind,
    ) BuildError!NodeIndex {
        const body_node = try builder.existingNode(body);
        const depth = try builder.parentDepth(&.{body});
        return builder.addNode(.{ .style_scope = .{
            .body = body,
            .kind = kind,
        } }, body_node.dimensions, depth);
    }

    pub fn finish(builder: *Builder, root_index: NodeIndex) BuildError!Tree {
        _ = try builder.existingNode(root_index);
        const nodes = try builder.nodes.toOwnedSlice(builder.allocator);
        errdefer builder.allocator.free(nodes);
        const children = try builder.child_indices.toOwnedSlice(builder.allocator);
        errdefer builder.allocator.free(children);
        const glyphs = try builder.glyph_values.toOwnedSlice(builder.allocator);
        return .{
            .allocator = builder.allocator,
            .node_items = nodes,
            .child_items = children,
            .glyph_items = glyphs,
            .root_index = root_index,
            .max_output_bytes = builder.limits.max_output_bytes,
        };
    }

    const ListKind = enum { horizontal_list, vertical_list, overlap };

    fn addList(
        builder: *Builder,
        kind: ListKind,
        children: []const NodeIndex,
        dimensions: Dimensions,
    ) BuildError!NodeIndex {
        try dimensions.validate();
        const depth = try builder.parentDepth(children);
        const range = try builder.appendChildren(children);
        errdefer builder.child_indices.shrinkRetainingCapacity(range.start);
        return builder.addNode(switch (kind) {
            .horizontal_list => .{ .horizontal_list = range },
            .vertical_list => .{ .vertical_list = range },
            .overlap => .{ .overlap = range },
        }, dimensions, depth);
    }

    fn parentDepth(builder: *Builder, children: []const NodeIndex) BuildError!u16 {
        var maximum: u16 = 0;
        for (children) |child| maximum = @max(maximum, (try builder.existingNode(child)).subtree_depth);
        const result = std.math.add(u16, maximum, 1) catch return error.DepthLimitExceeded;
        if (result > builder.limits.max_depth) return error.DepthLimitExceeded;
        return result;
    }

    fn appendChildren(builder: *Builder, children: []const NodeIndex) BuildError!ChildRange {
        for (children) |child| _ = try builder.existingNode(child);
        const new_len = try checkedLength(builder.child_indices.items.len, children.len);
        if (new_len > builder.limits.max_child_indices or new_len > std.math.maxInt(u32))
            return error.ChildIndexLimitExceeded;
        const start: u32 = @intCast(builder.child_indices.items.len);
        try builder.child_indices.appendSlice(builder.allocator, children);
        return .{ .start = start, .len = @intCast(children.len) };
    }

    fn appendGlyphs(builder: *Builder, glyphs: []const Glyph) BuildError!GlyphRange {
        const new_len = try checkedLength(builder.glyph_values.items.len, glyphs.len);
        if (new_len > builder.limits.max_glyphs or new_len > std.math.maxInt(u32))
            return error.GlyphLimitExceeded;
        const start: u32 = @intCast(builder.glyph_values.items.len);
        try builder.glyph_values.appendSlice(builder.allocator, glyphs);
        return .{ .start = start, .len = @intCast(glyphs.len) };
    }

    fn addNode(
        builder: *Builder,
        data: Data,
        dimensions: Dimensions,
        subtree_depth: u16,
    ) BuildError!NodeIndex {
        try dimensions.validate();
        if (subtree_depth == 0 or subtree_depth > builder.limits.max_depth)
            return error.DepthLimitExceeded;
        if (builder.nodes.items.len >= builder.limits.max_boxes or
            builder.nodes.items.len >= std.math.maxInt(u32))
        {
            return error.BoxLimitExceeded;
        }
        const index: NodeIndex = @intCast(builder.nodes.items.len);
        try builder.nodes.append(builder.allocator, .{
            .dimensions = dimensions,
            .subtree_depth = subtree_depth,
            .data = data,
        });
        return index;
    }

    fn existingNode(builder: *Builder, index: NodeIndex) BuildError!*const Node {
        const offset: usize = @intCast(index);
        if (offset >= builder.nodes.items.len) return error.InvalidReference;
        return &builder.nodes.items[offset];
    }
};

fn checkedLength(current: usize, additional: usize) BuildError!usize {
    return std.math.add(usize, current, additional) catch error.Overflow;
}

pub const Error = error{
    BoxLimitExceeded,
    ChildIndexLimitExceeded,
    DelimiterPartLimitExceeded,
    DepthLimitExceeded,
    EmptyPrimitive,
    GlyphLimitExceeded,
    InvalidDimensions,
    InvalidLimits,
    InvalidReference,
    InvalidSpan,
    Overflow,
};

pub const BuildError = Allocator.Error || Error;

test "builder owns checked primitive arrays" {
    const x_metrics = (try metrics.stix_two_math.glyph('x')).?;
    const glyph = Glyph.fromMetrics(x_metrics);
    var builder = try Builder.init(std.testing.allocator, .{});
    defer builder.deinit();
    const x = try builder.addGlyphRun(&.{glyph}, .{
        .advance = x_metrics.advance,
        .height = x_metrics.height,
        .depth = x_metrics.depth,
    });
    const kern = try builder.addKern(MathUnit.fromRaw(1024));
    const row = try builder.addHorizontalList(&.{ x, kern }, .{
        .advance = try x_metrics.advance.add(MathUnit.fromRaw(1024)),
        .height = x_metrics.height,
        .depth = x_metrics.depth,
    });
    const boundary = try builder.addAccessibilityBoundary(row, .{ .start = 0, .end = 1 });
    var tree = try builder.finish(boundary);
    defer tree.deinit();

    try std.testing.expectEqual(@as(usize, 4), tree.nodeCount());
    try std.testing.expectEqual(boundary, tree.root());
    const row_node = tree.node(row).?;
    const children = switch (row_node.data) {
        .horizontal_list => |range| tree.children(range).?,
        else => return error.ExpectedHorizontalList,
    };
    try std.testing.expectEqualSlices(NodeIndex, &.{ x, kern }, children);
}

test "builder rejects limits invalid references and dimensions" {
    try std.testing.expectError(error.InvalidLimits, Builder.init(std.testing.allocator, .{ .max_boxes = 0 }));
    var builder = try Builder.init(std.testing.allocator, .{ .max_boxes = 1, .max_depth = 1 });
    defer builder.deinit();
    _ = try builder.addKern(.zero);
    try std.testing.expectError(error.BoxLimitExceeded, builder.addKern(.zero));
    try std.testing.expectError(error.InvalidReference, builder.addShifted(20, .zero, .zero, .zero));
    try std.testing.expectError(error.InvalidDimensions, builder.addRule(.{
        .advance = .zero,
        .height = MathUnit.fromRaw(-1),
        .depth = .zero,
    }));
}

test "each box resource limit has a typed failure" {
    const x_metrics = (try metrics.stix_two_math.glyph('x')).?;
    const glyph = Glyph.fromMetrics(x_metrics);

    var glyph_builder = try Builder.init(std.testing.allocator, .{ .max_glyphs = 1 });
    defer glyph_builder.deinit();
    try std.testing.expectError(error.GlyphLimitExceeded, glyph_builder.addGlyphRun(
        &.{ glyph, glyph },
        .{ .advance = x_metrics.advance, .height = x_metrics.height, .depth = x_metrics.depth },
    ));

    var child_builder = try Builder.init(std.testing.allocator, .{ .max_child_indices = 1 });
    defer child_builder.deinit();
    const first = try child_builder.addKern(.zero);
    const second = try child_builder.addKern(.zero);
    try std.testing.expectError(
        error.ChildIndexLimitExceeded,
        child_builder.addHorizontalList(&.{ first, second }, .zero),
    );

    var delimiter_builder = try Builder.init(std.testing.allocator, .{ .max_delimiter_parts = 1 });
    defer delimiter_builder.deinit();
    const delimiter_first = try delimiter_builder.addKern(.zero);
    const delimiter_second = try delimiter_builder.addKern(.zero);
    try std.testing.expectError(error.DelimiterPartLimitExceeded, delimiter_builder.addDelimiter(
        .vertical,
        '(',
        &.{ delimiter_first, delimiter_second },
        true,
        .zero,
    ));

    var depth_builder = try Builder.init(std.testing.allocator, .{ .max_depth = 1 });
    defer depth_builder.deinit();
    const body = try depth_builder.addKern(.zero);
    try std.testing.expectError(
        error.DepthLimitExceeded,
        depth_builder.addShifted(body, .zero, .zero, .zero),
    );
}

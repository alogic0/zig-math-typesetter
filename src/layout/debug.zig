//! Stable textual rendering of layout boxes for tests and diagnostics.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const boxes = @import("box.zig");

pub fn render(tree: *const boxes.Tree, writer: *Writer) Writer.Error!void {
    try renderNode(tree, tree.root(), 0, writer);
}

pub fn renderAlloc(allocator: Allocator, tree: *const boxes.Tree) Allocator.Error![]u8 {
    var output: Writer.Allocating = .init(allocator);
    defer output.deinit();
    render(tree, &output.writer) catch return error.OutOfMemory;
    return output.toOwnedSlice();
}

fn renderNode(
    tree: *const boxes.Tree,
    index: boxes.NodeIndex,
    depth: usize,
    writer: *Writer,
) Writer.Error!void {
    const node = tree.node(index) orelse unreachable;
    try indent(writer, depth);
    try writer.print("({s} index={} advance={} height={} depth={}", .{
        dataName(node.data),
        index,
        node.dimensions.advance.raw,
        node.dimensions.height.raw,
        node.dimensions.depth.raw,
    });
    switch (node.data) {
        .glyph_run => |range| {
            for (tree.glyphs(range) orelse unreachable) |glyph| {
                try writer.writeByte('\n');
                try indent(writer, depth + 1);
                try writer.print("(glyph scalar=U+{X:0>4} glyph-id={} advance={} italic={} skew={})", .{
                    @as(u32, glyph.scalar),
                    glyph.glyph_id,
                    glyph.advance.raw,
                    glyph.italic_correction.raw,
                    glyph.skew.raw,
                });
            }
            try closeBranch(writer, depth);
        },
        .horizontal_list, .vertical_list, .overlap => |range| {
            try renderChildren(tree, range, depth, writer);
        },
        .kern => |amount| {
            try writer.print(" amount={})", .{amount.raw});
        },
        .rule => try writer.writeByte(')'),
        .shifted => |shifted| {
            try writer.print(" horizontal={} vertical={}\n", .{
                shifted.horizontal.raw,
                shifted.vertical.raw,
            });
            try renderNode(tree, shifted.body, depth + 1, writer);
            try closeBranch(writer, depth);
        },
        .delimiter => |delimiter| {
            try writer.print(" axis={s} scalar=U+{X:0>4} assembled={any}", .{
                @tagName(delimiter.axis),
                @as(u32, delimiter.scalar),
                delimiter.assembled,
            });
            try renderChildren(tree, delimiter.parts, depth, writer);
        },
        .style_scope => |scope| {
            switch (scope.kind) {
                .alphabet => |value| try writer.print(" alphabet={s}", .{@tagName(value)}),
                .math_style => |value| try writer.print(" math-style={s}", .{@tagName(value)}),
                .math_size => |value| try writer.print(" math-size={s}", .{@tagName(value)}),
                .color => |value| try writer.print(" color={s}", .{@tagName(value)}),
                .text => try writer.writeAll(" text=true"),
            }
            try writer.writeByte('\n');
            try renderNode(tree, scope.body, depth + 1, writer);
            try closeBranch(writer, depth);
        },
        .accessibility_boundary => |boundary| {
            try writer.print(" span={}..{}\n", .{ boundary.span.start, boundary.span.end });
            try renderNode(tree, boundary.body, depth + 1, writer);
            try closeBranch(writer, depth);
        },
    }
}

fn renderChildren(
    tree: *const boxes.Tree,
    range: boxes.ChildRange,
    depth: usize,
    writer: *Writer,
) Writer.Error!void {
    for (tree.children(range) orelse unreachable) |child| {
        try writer.writeByte('\n');
        try renderNode(tree, child, depth + 1, writer);
    }
    try closeBranch(writer, depth);
}

fn closeBranch(writer: *Writer, depth: usize) Writer.Error!void {
    try writer.writeByte('\n');
    try indent(writer, depth);
    try writer.writeByte(')');
}

fn indent(writer: *Writer, depth: usize) Writer.Error!void {
    for (0..depth) |_| try writer.writeAll("  ");
}

fn dataName(data: boxes.Data) []const u8 {
    return switch (data) {
        .glyph_run => "glyph-run",
        .horizontal_list => "horizontal-list",
        .vertical_list => "vertical-list",
        .kern => "kern",
        .rule => "rule",
        .overlap => "overlap",
        .shifted => "shifted",
        .delimiter => "delimiter",
        .style_scope => "style-scope",
        .accessibility_boundary => "accessibility-boundary",
    };
}

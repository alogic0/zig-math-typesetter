//! Fixed-vocabulary HTML serializer for an already validated visual box tree.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const boxes = @import("../layout/box.zig");
const unit = @import("../layout/unit.zig");

pub const visual_classes = [_][]const u8{
    "zig-math-html",             "zig-math-inline",             "zig-math-display",
    "zig-math-list",             "zig-math-hbox",               "zig-math-hlist",
    "zig-math-vlist",            "zig-math-glyph",              "zig-math-kern",
    "zig-math-rule",             "zig-math-overlap",            "zig-math-shift",
    "zig-math-position",         "zig-math-anchor",             "zig-math-baseline",
    "zig-math-delimiter",        "zig-math-delimiter-vertical", "zig-math-delimiter-horizontal",
    "zig-math-assembled",        "zig-math-scope",              "zig-math-text",
    "zig-math-alpha-roman",      "zig-math-alpha-bold",         "zig-math-alpha-italic",
    "zig-math-alpha-sans_serif", "zig-math-alpha-monospace",    "zig-math-alpha-double_struck",
    "zig-math-alpha-script",     "zig-math-alpha-fraktur",      "zig-math-style-display",
    "zig-math-style-text",       "zig-math-style-script",       "zig-math-style-script_script",
    "zig-math-size-tiny",        "zig-math-size-script",        "zig-math-size-footnote",
    "zig-math-size-small",       "zig-math-size-normal",        "zig-math-size-large",
    "zig-math-size-large_2",     "zig-math-size-large_3",       "zig-math-size-huge",
    "zig-math-size-huge_2",      "zig-math-color-black",        "zig-math-color-white",
    "zig-math-color-red",        "zig-math-color-green",        "zig-math-color-blue",
    "zig-math-color-cyan",       "zig-math-color-magenta",      "zig-math-color-yellow",
    "zig-math-color-gray",       "zig-math-color-orange",       "zig-math-color-purple",
    "zig-math-color-brown",
};

pub const Error = Writer.Error || error{ InvalidTree, OutputLimitExceeded };

const Context = struct {
    tree: *const boxes.Tree,
    writer: *Writer,
    written: usize = 0,
    max_bytes: usize,

    fn writeAll(context: *Context, bytes: []const u8) Error!void {
        const next = std.math.add(usize, context.written, bytes.len) catch
            return error.OutputLimitExceeded;
        if (next > context.max_bytes) return error.OutputLimitExceeded;
        try context.writer.writeAll(bytes);
        context.written = next;
    }

    fn writeByte(context: *Context, byte: u8) Error!void {
        return context.writeAll(&.{byte});
    }

    fn writeGlyphScalar(context: *Context, scalar: u21) Error!void {
        switch (scalar) {
            '&' => return context.writeAll("&amp;"),
            '<' => return context.writeAll("&lt;"),
            '>' => return context.writeAll("&gt;"),
            else => {},
        }
        var encoded: [4]u8 = undefined;
        const len = std.unicode.utf8Encode(scalar, &encoded) catch
            return error.InvalidTree;
        try context.writeAll(encoded[0..len]);
    }

    fn renderNode(context: *Context, index: boxes.NodeIndex) Error!void {
        const node = context.tree.node(index) orelse return error.InvalidTree;
        switch (node.data) {
            .glyph_run => |range| {
                try context.renderGlyphRun(node, range, node.dimensions.depth.negate() catch
                    return error.InvalidTree);
            },
            .horizontal_list => |range| {
                try context.openBox("zig-math-hbox", node.dimensions);
                const row_dimensions: boxes.Dimensions = .{
                    .advance = node.dimensions.advance,
                    .height = node.dimensions.height,
                    .depth = .zero,
                };
                try context.openBox("zig-math-list zig-math-hlist", row_dimensions);
                try context.writeAll("<span class=\"zig-math-anchor\" style=\"height:");
                try context.writeDimension(node.dimensions.height);
                try context.writeAll("\"></span>");
                for (context.tree.children(range) orelse return error.InvalidTree) |child| {
                    const child_node = context.tree.node(child) orelse return error.InvalidTree;
                    switch (child_node.data) {
                        .glyph_run => |glyphs| try context.renderGlyphRun(
                            child_node,
                            glyphs,
                            .zero,
                        ),
                        .kern => try context.renderNode(child),
                        else => {
                            try context.writeAll("<span class=\"zig-math-baseline\" style=\"width:");
                            try context.writeDimension(child_node.dimensions.advance);
                            try context.writeAll(";height:");
                            try context.writeDimension(child_node.dimensions.height);
                            try context.writeAll("\">");
                            try context.writeAll("<span class=\"zig-math-anchor\" style=\"height:");
                            try context.writeDimension(child_node.dimensions.height);
                            try context.writeAll("\"></span>");
                            try context.renderNode(child);
                            try context.writeAll("</span>");
                        },
                    }
                }
                try context.writeAll("</span></span>");
            },
            .vertical_list => |range| try context.renderPositionedList(
                range,
                "zig-math-list zig-math-vlist",
                node.dimensions,
            ),
            .overlap => |range| try context.renderPositionedList(
                range,
                "zig-math-list zig-math-overlap",
                node.dimensions,
            ),
            .kern => |amount| {
                try context.writeAll("<span class=\"zig-math-kern\" style=\"width:");
                try context.writeDimension(amount);
                try context.writeAll("\"></span>");
            },
            .rule => {
                try context.openBox("zig-math-rule", node.dimensions);
                try context.writeAll("</span>");
            },
            .shifted => |shifted| {
                const body = context.tree.node(shifted.body) orelse return error.InvalidTree;
                var top = node.dimensions.height.sub(shifted.vertical) catch
                    return error.InvalidTree;
                top = top.sub(body.dimensions.height) catch return error.InvalidTree;
                try context.openBox("zig-math-shift", node.dimensions);
                try context.openPosition(shifted.horizontal, top, true);
                try context.renderNode(shifted.body);
                try context.writeAll("</span></span>");
            },
            .delimiter => |delimiter| {
                try context.writeAll("<span class=\"zig-math-delimiter");
                try context.writeAll(if (delimiter.axis == .vertical)
                    " zig-math-delimiter-vertical"
                else
                    " zig-math-delimiter-horizontal");
                if (delimiter.assembled) try context.writeAll(" zig-math-assembled");
                try context.writeAll("\" style=\"width:");
                try context.writeDimension(node.dimensions.advance);
                try context.writeAll(";height:");
                try context.writeDimension(node.dimensions.height.add(node.dimensions.depth) catch
                    return error.InvalidTree);
                try context.writeAll(";vertical-align:");
                try context.writeDimension(node.dimensions.depth.negate() catch return error.InvalidTree);
                try context.writeAll("\">");
                try context.renderChildren(delimiter.parts);
                try context.writeAll("</span>");
            },
            .style_scope => |scope| {
                try context.writeAll("<span class=\"zig-math-scope ");
                try context.writeAll(scopeClass(scope.kind));
                try context.writeAll("\">");
                try context.renderNode(scope.body);
                try context.writeAll("</span>");
            },
            .accessibility_boundary => |boundary| try context.renderNode(boundary.body),
        }
    }

    fn renderPositionedList(
        context: *Context,
        range: boxes.ChildRange,
        class: []const u8,
        dimensions: boxes.Dimensions,
    ) Error!void {
        try context.openBox(class, dimensions);
        for (context.tree.children(range) orelse return error.InvalidTree) |child| {
            const child_node = context.tree.node(child) orelse return error.InvalidTree;
            const top = dimensions.height.sub(child_node.dimensions.height) catch
                return error.InvalidTree;
            try context.openPosition(.zero, top, true);
            try context.renderNode(child);
            try context.writeAll("</span>");
        }
        try context.writeAll("</span>");
    }

    fn renderGlyphRun(
        context: *Context,
        node: *const boxes.Node,
        range: boxes.GlyphRange,
        vertical_align: unit.MathUnit,
    ) Error!void {
        const glyphs = context.tree.glyphs(range) orelse return error.InvalidTree;
        if (glyphs.len == 0) return error.InvalidTree;
        const font_size = glyphs[0].font_size;
        if (font_size.raw <= 0) return error.InvalidTree;
        for (glyphs[1..]) |glyph| if (glyph.font_size.raw != font_size.raw)
            return error.InvalidTree;
        try context.writeAll("<span class=\"zig-math-glyph\" style=\"font-size:");
        try context.writeDimension(font_size);
        try context.writeAll(";width:");
        try context.writeLocalDimension(node.dimensions.advance, font_size);
        try context.writeAll(";height:");
        try context.writeLocalDimension(
            node.dimensions.height.add(node.dimensions.depth) catch return error.InvalidTree,
            font_size,
        );
        try context.writeAll(";vertical-align:");
        try context.writeLocalDimension(vertical_align, font_size);
        try context.writeAll("\">");
        for (glyphs) |glyph| {
            const render_scalar = if (glyph.requires_exact_glyph)
                0xF0000 + @as(u21, glyph.glyph_id)
            else
                glyph.scalar;
            try context.writeGlyphScalar(render_scalar);
        }
        try context.writeAll("</span>");
    }

    fn openPosition(
        context: *Context,
        left: unit.MathUnit,
        top: unit.MathUnit,
        include_left: bool,
    ) Error!void {
        try context.writeAll("<span class=\"zig-math-position\" style=\"");
        if (include_left) {
            try context.writeAll("left:");
            try context.writeDimension(left);
            try context.writeByte(';');
        }
        try context.writeAll("top:");
        try context.writeDimension(top);
        try context.writeAll("\">");
    }

    fn renderChildren(context: *Context, range: boxes.ChildRange) Error!void {
        for (context.tree.children(range) orelse return error.InvalidTree) |child|
            try context.renderNode(child);
    }

    fn openBox(
        context: *Context,
        class: []const u8,
        dimensions: boxes.Dimensions,
    ) Error!void {
        try context.writeAll("<span class=\"");
        try context.writeAll(class);
        try context.writeAll("\" style=\"width:");
        try context.writeDimension(dimensions.advance);
        try context.writeAll(";height:");
        try context.writeDimension(dimensions.height.add(dimensions.depth) catch
            return error.InvalidTree);
        try context.writeAll(";vertical-align:");
        try context.writeDimension(dimensions.depth.negate() catch return error.InvalidTree);
        try context.writeAll("\">");
    }

    fn writeDimension(context: *Context, value: unit.MathUnit) Error!void {
        var buffer: [48]u8 = undefined;
        const formatted = formatDimension(&buffer, value) catch return error.InvalidTree;
        try context.writeAll(formatted);
    }

    fn writeLocalDimension(
        context: *Context,
        value: unit.MathUnit,
        font_size: unit.MathUnit,
    ) Error!void {
        const local = unit.MathUnit.fromRatio(
            value.raw,
            unit.MathUnit.per_em,
            font_size.raw,
        ) catch return error.InvalidTree;
        try context.writeDimension(local);
    }
};

pub fn renderVisual(
    tree: *const boxes.Tree,
    display: bool,
    max_bytes: usize,
    writer: *Writer,
) Error!void {
    var context: Context = .{
        .tree = tree,
        .writer = writer,
        .max_bytes = max_bytes,
    };
    try context.writeAll(if (display)
        "<span class=\"zig-math-html zig-math-display\" aria-hidden=\"true\">"
    else
        "<span class=\"zig-math-html zig-math-inline\" aria-hidden=\"true\">");
    try context.renderNode(tree.root());
    try context.writeAll("</span>");
}

pub fn renderVisualAlloc(
    allocator: Allocator,
    tree: *const boxes.Tree,
    display: bool,
    max_bytes: usize,
) (Allocator.Error || error{ InvalidTree, OutputLimitExceeded })![]u8 {
    var output: Writer.Allocating = .init(allocator);
    defer output.deinit();
    renderVisual(tree, display, max_bytes, &output.writer) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => |other| return other,
    };
    return output.toOwnedSlice();
}

fn scopeClass(kind: boxes.StyleScope.Kind) []const u8 {
    return switch (kind) {
        .alphabet => |value| switch (value) {
            .roman => "zig-math-alpha-roman",
            .bold => "zig-math-alpha-bold",
            .italic => "zig-math-alpha-italic",
            .sans_serif => "zig-math-alpha-sans_serif",
            .monospace => "zig-math-alpha-monospace",
            .double_struck => "zig-math-alpha-double_struck",
            .script => "zig-math-alpha-script",
            .fraktur => "zig-math-alpha-fraktur",
        },
        .math_style => |value| switch (value) {
            .display => "zig-math-style-display",
            .text => "zig-math-style-text",
            .script => "zig-math-style-script",
            .script_script => "zig-math-style-script_script",
        },
        .math_size => |value| switch (value) {
            .tiny => "zig-math-size-tiny",
            .script => "zig-math-size-script",
            .footnote => "zig-math-size-footnote",
            .small => "zig-math-size-small",
            .normal => "zig-math-size-normal",
            .large => "zig-math-size-large",
            .large_2 => "zig-math-size-large_2",
            .large_3 => "zig-math-size-large_3",
            .huge => "zig-math-size-huge",
            .huge_2 => "zig-math-size-huge_2",
        },
        .color => |value| switch (value) {
            .black => "zig-math-color-black",
            .white => "zig-math-color-white",
            .red => "zig-math-color-red",
            .green => "zig-math-color-green",
            .blue => "zig-math-color-blue",
            .cyan => "zig-math-color-cyan",
            .magenta => "zig-math-color-magenta",
            .yellow => "zig-math-color-yellow",
            .gray => "zig-math-color-gray",
            .orange => "zig-math-color-orange",
            .purple => "zig-math-color-purple",
            .brown => "zig-math-color-brown",
        },
        .text => "zig-math-text",
    };
}

fn formatDimension(buffer: []u8, value: unit.MathUnit) ![]const u8 {
    const negative = value.raw < 0;
    const magnitude: i64 = if (negative) -@as(i64, value.raw) else value.raw;
    const whole = @divTrunc(magnitude, unit.MathUnit.per_em);
    const fractional = @divTrunc(
        @mod(magnitude, unit.MathUnit.per_em) * 1_000_000,
        unit.MathUnit.per_em,
    );
    if (fractional == 0) return std.fmt.bufPrint(
        buffer,
        "{s}{d}em",
        .{ if (negative) "-" else "", whole },
    );
    var trimmed = fractional;
    var digits: usize = 6;
    while (@mod(trimmed, 10) == 0) : (digits -= 1) trimmed = @divTrunc(trimmed, 10);
    const prefix = try std.fmt.bufPrint(
        buffer,
        "{s}{d}.",
        .{ if (negative) "-" else "", whole },
    );
    var offset = prefix.len;
    var divisor: i64 = 100_000;
    var remainder = fractional;
    for (0..digits) |_| {
        buffer[offset] = @intCast('0' + @divTrunc(remainder, divisor));
        offset += 1;
        remainder = @mod(remainder, divisor);
        divisor = @divTrunc(divisor, 10);
    }
    @memcpy(buffer[offset .. offset + 2], "em");
    return buffer[0 .. offset + 2];
}

test "canonical dimensions are signed trimmed em values" {
    var buffer: [48]u8 = undefined;
    try std.testing.expectEqualStrings("0em", try formatDimension(&buffer, .zero));
    try std.testing.expectEqualStrings("1em", try formatDimension(&buffer, .one_em));
    try std.testing.expectEqualStrings("0.5em", try formatDimension(&buffer, .{ .raw = 32_768 }));
    try std.testing.expectEqualStrings("-0.333328em", try formatDimension(&buffer, .{ .raw = -21_845 }));
}

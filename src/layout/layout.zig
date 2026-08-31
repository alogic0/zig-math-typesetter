//! Converts the supported normalized leaf subset into visual layout boxes.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const command_registry = @import("../command_registry.zig");
const diagnostic = @import("../diagnostic.zig");
const normalize = @import("../normalize.zig");
const boxes = @import("box.zig");
const metrics_module = @import("metrics.zig");
const atom_spacing = @import("spacing.zig");
const unit = @import("unit.zig");

pub const FailureCode = enum(u8) {
    missing_glyph = 1,
    unsupported_node = 2,
    invalid_source_span = 3,
    invalid_utf8 = 4,
    invalid_document = 5,
};

pub const Failure = struct {
    code: FailureCode,
    span: diagnostic.Span,
    scalar: ?u21 = null,
};

pub const Result = union(enum) {
    tree: boxes.Tree,
    failure: Failure,

    pub fn deinit(result: *Result) void {
        switch (result.*) {
            .tree => |*tree| tree.deinit(),
            .failure => {},
        }
        result.* = undefined;
    }
};

pub const Error = boxes.BuildError || metrics_module.Error || unit.Error;

const InternalError = Error || error{LayoutFailure};

const BuiltNode = struct {
    index: boxes.NodeIndex,
    dimensions: boxes.Dimensions,
    atom_class: ?atom_spacing.AtomClass = null,
};

const Engine = struct {
    source: []const u8,
    normalized: *const normalize.Document,
    metrics: metrics_module.MetricSet,
    constants: metrics_module.MathConstants,
    builder: *boxes.Builder,
    failure: ?Failure = null,

    fn buildNode(engine: *Engine, normalized_index: normalize.NodeIndex) InternalError!BuiltNode {
        const node = engine.normalized.node(normalized_index) orelse
            return engine.fail(.invalid_document, .point(0), null);
        return switch (node.data) {
            .row => |range| engine.buildRow(node, range),
            .text => |span| engine.buildSourceAtom(node, span, .ordinary),
            .operator_name => |span| engine.buildSourceAtom(node, span, .operator),
            .spacing => |spacing| engine.buildSpacing(node, spacing),
            .symbol => |symbol| symbol: {
                const info = command_registry.lookupSymbol(symbol);
                var built = try engine.buildScalar(node, info.scalar, node.span);
                built.atom_class = symbolAtomClass(info.atom_class);
                break :symbol built;
            },
            .named_operator => |operator| engine.buildBytesAtom(
                node,
                command_registry.lookupNamedOperator(operator).text,
                node.span,
                .operator,
            ),
            .relax => engine.buildKern(.zero),
            .identifier, .number => engine.buildSourceAtom(node, node.span, .ordinary),
            .operator => engine.buildClassifiedSourceAtom(node, node.span, classifyOperator),
            .punctuation => engine.buildClassifiedSourceAtom(node, node.span, classifyPunctuation),
            .scripts,
            .fraction,
            .root,
            .parenthesized_modulo,
            .accent,
            .math_alphabet,
            .math_style,
            .math_size,
            .math_color,
            .overline,
            .underline,
            .overbrace,
            .underbrace,
            .overset,
            .underset,
            .fence,
            .table,
            .array,
            .table_row,
            .column_alignment,
            => engine.fail(.unsupported_node, node.span, null),
        };
    }

    fn buildRow(
        engine: *Engine,
        node: *const normalize.Node,
        range: normalize.ChildRange,
    ) InternalError!BuiltNode {
        const normalized_children = engine.normalized.children(range) orelse
            return engine.fail(.invalid_document, node.span, null);
        var items: ArrayList(BuiltNode) = .empty;
        defer items.deinit(engine.builder.allocator);
        var atom_classes: ArrayList(?atom_spacing.AtomClass) = .empty;
        defer atom_classes.deinit(engine.builder.allocator);
        for (normalized_children) |child| {
            const built = try engine.buildNode(child);
            try items.append(engine.builder.allocator, built);
            try atom_classes.append(engine.builder.allocator, built.atom_class);
        }

        atom_spacing.normalizeBinary(atom_classes.items);

        var child_indices: ArrayList(boxes.NodeIndex) = .empty;
        defer child_indices.deinit(engine.builder.allocator);
        var dimensions: boxes.Dimensions = .zero;
        var previous_atom: ?atom_spacing.AtomClass = null;
        for (items.items, atom_classes.items) |item, atom_class_value| {
            if (atom_class_value) |atom_class| {
                if (previous_atom) |previous| {
                    const automatic = atom_spacing.between(previous, atom_class, isTightStyle(node.style));
                    if (automatic != .none) {
                        const kern = try engine.buildAutomaticSpacing(node.style, automatic);
                        try appendBuilt(engine, &child_indices, &dimensions, kern);
                    }
                }
                previous_atom = atom_class;
            }
            try appendBuilt(engine, &child_indices, &dimensions, item);
        }
        return .{
            .index = try engine.builder.addHorizontalList(child_indices.items, dimensions),
            .dimensions = dimensions,
            .atom_class = .ordinary,
        };
    }

    fn buildSourceRun(
        engine: *Engine,
        node: *const normalize.Node,
        span: diagnostic.Span,
    ) InternalError!BuiltNode {
        const bytes = engine.sourceSlice(span) orelse
            return engine.fail(.invalid_source_span, node.span, null);
        return engine.buildBytes(node, bytes, span);
    }

    fn buildSourceAtom(
        engine: *Engine,
        node: *const normalize.Node,
        span: diagnostic.Span,
        atom_class: atom_spacing.AtomClass,
    ) InternalError!BuiltNode {
        var built = try engine.buildSourceRun(node, span);
        built.atom_class = atom_class;
        return built;
    }

    fn buildClassifiedSourceAtom(
        engine: *Engine,
        node: *const normalize.Node,
        span: diagnostic.Span,
        comptime classify: fn ([]const u8) atom_spacing.AtomClass,
    ) InternalError!BuiltNode {
        const bytes = engine.sourceSlice(span) orelse
            return engine.fail(.invalid_source_span, node.span, null);
        return engine.buildBytesAtom(node, bytes, span, classify(bytes));
    }

    fn buildBytes(
        engine: *Engine,
        node: *const normalize.Node,
        bytes: []const u8,
        source_span: diagnostic.Span,
    ) InternalError!BuiltNode {
        if (!std.unicode.utf8ValidateSlice(bytes))
            return engine.fail(.invalid_utf8, source_span, null);
        if (bytes.len == 0) return engine.buildKern(.zero);

        var glyphs: ArrayList(boxes.Glyph) = .empty;
        defer glyphs.deinit(engine.builder.allocator);
        var dimensions: boxes.Dimensions = .zero;
        var byte_offset: u32 = 0;
        var iterator = std.unicode.Utf8View.initUnchecked(bytes).iterator();
        while (iterator.nextCodepointSlice()) |codepoint| {
            const scalar = std.unicode.utf8Decode(codepoint) catch
                return engine.fail(.invalid_utf8, source_span, null);
            const scalar_span = engine.scalarSpan(source_span, byte_offset, codepoint.len) orelse
                return engine.fail(.invalid_source_span, source_span, null);
            const glyph_metrics = (try engine.metrics.glyph(scalar)) orelse
                return engine.fail(.missing_glyph, scalar_span, scalar);
            const scaled = try engine.scaleGlyph(glyph_metrics, node.style);
            try glyphs.append(engine.builder.allocator, boxes.Glyph.fromMetrics(scaled));
            dimensions.advance = try dimensions.advance.add(scaled.advance);
            dimensions.height = unit.MathUnit.max(dimensions.height, scaled.height);
            dimensions.depth = unit.MathUnit.max(dimensions.depth, scaled.depth);
            byte_offset = std.math.add(u32, byte_offset, @intCast(codepoint.len)) catch
                return engine.fail(.invalid_source_span, source_span, null);
        }
        return .{
            .index = try engine.builder.addGlyphRun(glyphs.items, dimensions),
            .dimensions = dimensions,
        };
    }

    fn buildBytesAtom(
        engine: *Engine,
        node: *const normalize.Node,
        bytes: []const u8,
        source_span: diagnostic.Span,
        atom_class: atom_spacing.AtomClass,
    ) InternalError!BuiltNode {
        var built = try engine.buildBytes(node, bytes, source_span);
        built.atom_class = atom_class;
        return built;
    }

    fn buildScalar(
        engine: *Engine,
        node: *const normalize.Node,
        scalar: u21,
        span: diagnostic.Span,
    ) InternalError!BuiltNode {
        const glyph_metrics = (try engine.metrics.glyph(scalar)) orelse
            return engine.fail(.missing_glyph, span, scalar);
        const scaled = try engine.scaleGlyph(glyph_metrics, node.style);
        return .{
            .index = try engine.builder.addGlyphRun(
                &.{boxes.Glyph.fromMetrics(scaled)},
                .{
                    .advance = scaled.advance,
                    .height = scaled.height,
                    .depth = scaled.depth,
                },
            ),
            .dimensions = .{
                .advance = scaled.advance,
                .height = scaled.height,
                .depth = scaled.depth,
            },
        };
    }

    fn buildSpacing(
        engine: *Engine,
        node: *const normalize.Node,
        spacing: command_registry.Spacing,
    ) InternalError!BuiltNode {
        const unscaled = try unit.MathUnit.fromRatio(spacing.units(), unit.MathUnit.per_em, 18);
        const amount = try engine.scaleUnit(unscaled, node.style);
        return engine.buildKern(amount);
    }

    fn buildAutomaticSpacing(
        engine: *Engine,
        style: normalize.Style,
        automatic: atom_spacing.Space,
    ) InternalError!BuiltNode {
        const unscaled = try unit.MathUnit.fromRatio(automatic.units(), unit.MathUnit.per_em, 18);
        return engine.buildKern(try engine.scaleUnit(unscaled, style));
    }

    fn buildKern(engine: *Engine, amount: unit.MathUnit) InternalError!BuiltNode {
        return .{
            .index = try engine.builder.addKern(amount),
            .dimensions = .{
                .advance = amount,
                .height = .zero,
                .depth = .zero,
            },
        };
    }

    fn scaleGlyph(
        engine: *Engine,
        glyph: metrics_module.GlyphMetrics,
        style: normalize.Style,
    ) InternalError!metrics_module.GlyphMetrics {
        return .{
            .scalar = glyph.scalar,
            .glyph_id = glyph.glyph_id,
            .advance = try engine.scaleUnit(glyph.advance, style),
            .height = try engine.scaleUnit(glyph.height, style),
            .depth = try engine.scaleUnit(glyph.depth, style),
            .italic_correction = try engine.scaleUnit(glyph.italic_correction, style),
            .skew = try engine.scaleUnit(glyph.skew, style),
        };
    }

    fn scaleUnit(
        engine: *Engine,
        value: unit.MathUnit,
        style: normalize.Style,
    ) InternalError!unit.MathUnit {
        const percent = stylePercent(engine.constants, style);
        return value.scale(percent, 100);
    }

    fn sourceSlice(engine: *Engine, span: diagnostic.Span) ?[]const u8 {
        const start: usize = @intCast(span.start);
        const end: usize = @intCast(span.end);
        if (start > end or end > engine.source.len) return null;
        return engine.source[start..end];
    }

    fn scalarSpan(
        engine: *Engine,
        source_span: diagnostic.Span,
        byte_offset: u32,
        byte_len: usize,
    ) ?diagnostic.Span {
        _ = engine;
        const start = std.math.add(u32, source_span.start, byte_offset) catch return null;
        const end = std.math.add(u32, start, std.math.cast(u32, byte_len) orelse return null) catch return null;
        if (end > source_span.end) return null;
        return .{ .start = start, .end = end };
    }

    fn fail(
        engine: *Engine,
        code: FailureCode,
        span: diagnostic.Span,
        scalar: ?u21,
    ) error{LayoutFailure} {
        engine.failure = .{ .code = code, .span = span, .scalar = scalar };
        return error.LayoutFailure;
    }
};

fn stylePercent(constants: metrics_module.MathConstants, style: normalize.Style) i32 {
    return switch (style) {
        .display, .text => 100,
        .script => constants.script_percent_scale_down,
        .script_script => constants.script_script_percent_scale_down,
    };
}

fn isTightStyle(style: normalize.Style) bool {
    return switch (style) {
        .display, .text => false,
        .script, .script_script => true,
    };
}

fn appendBuilt(
    engine: *Engine,
    child_indices: *ArrayList(boxes.NodeIndex),
    dimensions: *boxes.Dimensions,
    built: BuiltNode,
) InternalError!void {
    try child_indices.append(engine.builder.allocator, built.index);
    dimensions.advance = try dimensions.advance.add(built.dimensions.advance);
    dimensions.height = unit.MathUnit.max(dimensions.height, built.dimensions.height);
    dimensions.depth = unit.MathUnit.max(dimensions.depth, built.dimensions.depth);
}

fn symbolAtomClass(atom_class: command_registry.AtomClass) atom_spacing.AtomClass {
    return switch (atom_class) {
        .ordinary => .ordinary,
        .binary => .binary,
        .relation => .relation,
        .large_operator => .operator,
    };
}

fn classifyOperator(bytes: []const u8) atom_spacing.AtomClass {
    if (bytes.len != 1) return .ordinary;
    return switch (bytes[0]) {
        '+', '-', '*' => .binary,
        '=', '<', '>', '|' => .relation,
        else => .ordinary,
    };
}

fn classifyPunctuation(bytes: []const u8) atom_spacing.AtomClass {
    if (bytes.len != 1) return .ordinary;
    return switch (bytes[0]) {
        '(' => .opening,
        ')', '!', '?' => .closing,
        ',', ';' => .punctuation,
        ':' => .relation,
        else => .ordinary,
    };
}

pub fn layoutAlloc(
    allocator: Allocator,
    source: []const u8,
    normalized: *const normalize.Document,
    metric_set: metrics_module.MetricSet,
    limits: boxes.Limits,
    boundary_span: diagnostic.Span,
) Error!Result {
    const constants = try metric_set.constants();
    var builder = try boxes.Builder.init(allocator, limits);
    defer builder.deinit();
    var engine: Engine = .{
        .source = source,
        .normalized = normalized,
        .metrics = metric_set,
        .constants = constants,
        .builder = &builder,
    };
    _ = normalized.node(normalized.root()) orelse return .{ .failure = .{
        .code = .invalid_document,
        .span = .point(0),
    } };
    const visual_root = engine.buildNode(normalized.root()) catch |err| switch (err) {
        error.LayoutFailure => return .{ .failure = engine.failure.? },
        else => |other| return other,
    };
    const boundary = try builder.addAccessibilityBoundary(visual_root.index, boundary_span);
    return .{ .tree = try builder.finish(boundary) };
}

test "layout failure codes and style scales are stable" {
    try std.testing.expectEqual(@as(u8, 1), @backingInt(FailureCode.missing_glyph));
    try std.testing.expectEqual(@as(u8, 5), @backingInt(FailureCode.invalid_document));
    const constants = try metrics_module.stix_two_math.constants();
    try std.testing.expectEqual(@as(i32, 100), stylePercent(constants, .text));
    try std.testing.expectEqual(@as(i32, 70), stylePercent(constants, .script));
    try std.testing.expectEqual(@as(i32, 55), stylePercent(constants, .script_script));
    try std.testing.expectEqual(
        unit.MathUnit.fromRaw(45_875),
        try unit.MathUnit.one_em.scale(stylePercent(constants, .script), 100),
    );
}

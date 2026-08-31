//! Build-only adapter proving the optional metric and box core is freestanding.

const std = @import("std");
const math = @import("math_typesetter");

export fn mathLayoutMetricProbe(scalar: u32) i32 {
    if (scalar > 0x10ffff) return -1;
    const glyph = math.layout.metrics.stix_two_math.glyph(@intCast(scalar)) catch return -1;
    return if (glyph) |value| value.advance.raw else 0;
}

export fn mathLayoutUnitProbe(value: i32) i32 {
    const scaled = math.layout.unit.MathUnit.fromFontUnits(value, 1000) catch return -1;
    return scaled.raw;
}

export fn mathLayoutBoxProbe() usize {
    const value = (math.layout.metrics.stix_two_math.glyph('x') catch return 0) orelse return 0;
    var builder = math.layout.box.Builder.init(std.heap.wasm_allocator, .{}) catch return 0;
    defer builder.deinit();
    const glyph = builder.addGlyphRun(&.{math.layout.box.Glyph.fromMetrics(value)}, .{
        .advance = value.advance,
        .height = value.height,
        .depth = value.depth,
    }) catch return 0;
    var tree = builder.finish(glyph) catch return 0;
    defer tree.deinit();
    return tree.nodeCount();
}

export fn mathSemanticLayoutProbe() usize {
    var parsed = math.parse(
        std.heap.wasm_allocator,
        "x_2^3+\\int\\limits_0^1+\\frac{\\sqrt[3]{x}}{\\binom{n}{k}}+" ++
            "\\widehat{x+y}+\\overset{n}{x}+\\left(\\frac{x}{y}\\right)",
        .{},
    ) catch return 0;
    defer parsed.deinit();
    const document = switch (parsed) {
        .document => |*value| value,
        .diagnostic => return 0,
    };
    var result = math.layout.layoutAlloc(
        std.heap.wasm_allocator,
        document,
        math.layout.metrics.stix_two_math,
        .{},
    ) catch return 0;
    defer result.deinit();
    return switch (result) {
        .tree => |tree| tree.nodeCount(),
        .failure => 0,
    };
}

export fn mathTableLayoutProbe() usize {
    var parsed = math.parse(
        std.heap.wasm_allocator,
        "\\begin{array}{l|cr}a&b&c\\\\xx&y&z\\end{array}+" ++
            "\\begin{split}a&=b\\\\&=c\\end{split}+" ++
            "\\begin{multline}a+b\\\\c+d\\end{multline}",
        .{ .profile = .ams },
    ) catch return 0;
    defer parsed.deinit();
    const document = switch (parsed) {
        .document => |*value| value,
        .diagnostic => return 0,
    };
    var result = math.layout.layoutAlloc(
        std.heap.wasm_allocator,
        document,
        math.layout.metrics.stix_two_math,
        .{},
    ) catch return 0;
    defer result.deinit();
    return switch (result) {
        .tree => |tree| tree.nodeCount(),
        .failure => 0,
    };
}

export fn mathScopedLayoutProbe() usize {
    var parsed = math.parse(
        std.heap.wasm_allocator,
        "\\mathbf{xA1}+\\scriptstyle{y_2}+\\Huge{z}+" ++
            "\\color{purple}{q}+\\text{plain text}+\\pmod{n}",
        .{},
    ) catch return 0;
    defer parsed.deinit();
    const document = switch (parsed) {
        .document => |*value| value,
        .diagnostic => return 0,
    };
    var result = math.layout.layoutAlloc(
        std.heap.wasm_allocator,
        document,
        math.layout.metrics.stix_two_math,
        .{},
    ) catch return 0;
    defer result.deinit();
    return switch (result) {
        .tree => |tree| tree.nodeCount(),
        .failure => 0,
    };
}

export fn mathHtmlRenderProbe() usize {
    var result = math.renderHtmlAlloc(
        std.heap.wasm_allocator,
        "\\widehat{x+y}+\\frac{x}{y}+\\color{blue}{z}",
        .{},
        math.layout.metrics.stix_two_math,
        .{},
    ) catch return 0;
    defer result.deinit(std.heap.wasm_allocator);
    return switch (result) {
        .output => |output| output.len,
        .diagnostic, .layout_failure => 0,
    };
}

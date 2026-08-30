//! Build-only adapter proving that owned parsing and debug output compile freestanding.

const std = @import("std");
const internal = @import("math_typesetter_internal");

export fn mathTypesetterDebugOutputLength() u32 {
    var result = internal.parser.parseAlloc(
        std.heap.wasm_allocator,
        "\\left(\\overset{n}{\\sum}_{i=0}^n \\; \\frac{\\sqrt[3]{\\Gamma_i}}{2}\\right) \\Rightarrow \\infty",
        .{},
    ) catch return 0;
    defer result.deinit();
    return switch (result) {
        .document => |value| output: {
            var normalized = internal.normalize.normalizeAlloc(
                std.heap.wasm_allocator,
                &value,
                .{ .display_mode = .display_math },
            ) catch return 0;
            defer normalized.deinit();
            const mathml_output = internal.mathml.renderAlloc(
                std.heap.wasm_allocator,
                &value,
                &normalized,
                .{ .display_mode = .display_math },
            ) catch return 0;
            defer std.heap.wasm_allocator.free(mathml_output);
            break :output @intCast(mathml_output.len + normalized.nodeCount());
        },
        .diagnostic => 0,
    };
}

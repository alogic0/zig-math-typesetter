//! Build-only adapter proving that the public one-shot API compiles freestanding.

const std = @import("std");
const math = @import("math_typesetter");

export fn mathTypesetterVersionLength() usize {
    var result = math.renderMathMlWithMacrosAlloc(
        std.heap.wasm_allocator,
        "\\sq{\\alpha_i}",
        &.{.{ .name = "sq", .replacement = "#1^2", .argument_count = 1 }},
        .{},
    ) catch return 0;
    defer result.deinit(std.heap.wasm_allocator);
    return switch (result) {
        .output => |output| output.len + math.version.len,
        .diagnostic => 0,
    };
}

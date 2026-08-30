//! Build-only adapter proving that owned parsing compiles freestanding.

const std = @import("std");
const parser = @import("math_typesetter_internal");

export fn mathTypesetterParsedNodeCount() u32 {
    var result = parser.parseAlloc(std.heap.wasm_allocator, "\\alpha_{i} \\le \\pi^2", .{}) catch return 0;
    defer result.deinit();
    return switch (result) {
        .document => |value| @intCast(value.tree().nodeCount()),
        .diagnostic => 0,
    };
}

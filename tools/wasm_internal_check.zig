//! Build-only adapter proving that owned document creation compiles freestanding.

const std = @import("std");
const document = @import("math_typesetter_internal");

export fn mathTypesetterDocumentTokenCount() u32 {
    var result = document.create(std.heap.wasm_allocator, "x_1", .{}) catch return 0;
    defer result.deinit();
    return switch (result) {
        .document => |value| @intCast(value.tokenCount()),
        .diagnostic => 0,
    };
}

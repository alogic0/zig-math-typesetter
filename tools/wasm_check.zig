//! Build-only adapter proving that the public one-shot API compiles freestanding.

const std = @import("std");
const math = @import("math_typesetter");

export fn mathTypesetterVersionLength() usize {
    var declaration_result = math.parseMacroDeclarationsAlloc(
        std.heap.wasm_allocator,
        "\\newcommand{\\sq}[1]{#1^2}",
        .{},
    ) catch return 0;
    defer declaration_result.deinit();
    const definitions = switch (declaration_result) {
        .declarations => |declarations| declarations.definitions,
        .diagnostic => return 0,
    };
    var result = math.renderMathMlWithMacrosAlloc(
        std.heap.wasm_allocator,
        "\\sq{\\alpha_i}",
        definitions,
        .{},
    ) catch return 0;
    defer result.deinit(std.heap.wasm_allocator);
    return switch (result) {
        .output => |output| output.len + math.version.len,
        .diagnostic => 0,
    };
}

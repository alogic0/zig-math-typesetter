//! Build-only adapter proving that the internal lexer compiles freestanding.

const std = @import("std");
const lexer = @import("math_typesetter_lexer");

export fn mathTypesetterLexerTokenCount() u32 {
    var result = lexer.lexAlloc(std.heap.wasm_allocator, "x_1", .{}) catch return 0;
    defer result.deinit(std.heap.wasm_allocator);
    return switch (result) {
        .tokens => |tokens| @intCast(tokens.len),
        .diagnostic => 0,
    };
}

//! Build-only adapter proving that the public package compiles freestanding.

const math = @import("math_typesetter");

export fn mathTypesetterVersionLength() usize {
    return math.version.len;
}

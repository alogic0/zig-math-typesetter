//! Internal pipeline aggregation for tests and freestanding build checks.

const std = @import("std");

pub const parser = @import("parser.zig");
pub const macro_expander = @import("macro_expander.zig");
pub const macro_declarations = @import("macro_declarations.zig");
pub const command_registry = @import("command_registry.zig");
pub const math_alphabet = @import("math_alphabet.zig");
pub const normalize = @import("normalize.zig");
pub const debug = @import("render/debug.zig");
pub const mathml = @import("render/mathml.zig");

test "internal parser normalization and debug backend load" {
    std.testing.refAllDecls(parser);
    std.testing.refAllDecls(macro_expander);
    std.testing.refAllDecls(macro_declarations);
    std.testing.refAllDecls(command_registry);
    std.testing.refAllDecls(math_alphabet);
    std.testing.refAllDecls(normalize);
    std.testing.refAllDecls(debug);
    std.testing.refAllDecls(mathml);
}

//! Internal pipeline aggregation for tests and freestanding build checks.

const std = @import("std");

pub const parser = @import("parser.zig");
pub const debug = @import("render/debug.zig");

test "internal parser and debug backend load" {
    std.testing.refAllDecls(parser);
    std.testing.refAllDecls(debug);
}

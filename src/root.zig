//! Public package root for the Zig math typesetter.
//!
//! The repository is currently a design scaffold. Public parsing and rendering
//! declarations will be introduced with the first implementation milestone.

const std = @import("std");

pub const version = "0.0.0";

test "package scaffold loads" {
    std.testing.refAllDecls(@This());
    try std.testing.expectEqualStrings("0.0.0", version);
}

//! Public package root for the Zig math typesetter.
//!
//! No public type in the current contract owns allocated memory. Future parsed
//! documents will own their source and tree storage, while slices returned by
//! allocating render functions will belong to the caller.

const std = @import("std");

pub const version = "0.0.0";

pub const diagnostic = @import("diagnostic.zig");
pub const limits = @import("limits.zig");
pub const options = @import("options.zig");

pub const Span = diagnostic.Span;
pub const DiagnosticCode = diagnostic.Code;
pub const Diagnostic = diagnostic.Diagnostic;
pub const Limits = limits.Limits;
pub const LimitCounter = limits.Counter;
pub const DisplayMode = options.DisplayMode;
pub const Profile = options.Profile;
pub const MacroPolicy = options.MacroPolicy;
pub const Options = options.Options;

test "public contract and internal lexer load" {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(@import("lexer.zig"));
    try std.testing.expectEqualStrings("0.0.0", version);
}

//! Public package root for the Zig math typesetter.
//!
//! The current public contract contains only plain configuration and diagnostic
//! types. The internal parsed document owns its source, token, and semantic-tree
//! storage until the parser establishes the complete public `Document` contract.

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

test "public contract and internal pipeline load" {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(@import("internal.zig"));
    try std.testing.expectEqualStrings("0.0.0", version);
}

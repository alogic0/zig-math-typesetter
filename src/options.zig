//! Public parsing and rendering options.

const std = @import("std");
const Limits = @import("limits.zig").Limits;

pub const DisplayMode = enum(u8) {
    inline_math,
    display_math,
};

/// Compatibility profiles describe implemented syntax sets, not complete TeX
/// or LaTeX dialects. Profiles are cumulative: `ams` includes `core`.
pub const Profile = enum(u8) {
    core,
    ams,

    pub fn includes(profile: Profile, required: Profile) bool {
        return @intFromEnum(profile) >= @intFromEnum(required);
    }
};

pub const MacroPolicy = enum(u8) {
    disabled,
    enabled,
};

pub const Options = struct {
    display_mode: DisplayMode = .inline_math,
    /// Permissive mode may accept documented syntax conveniences in the
    /// future. It never enables trust-bearing commands or disables limits.
    strict: bool = true,
    profile: Profile = .core,
    macro_policy: MacroPolicy = .disabled,
    limits: Limits = .{},
};

test "options default to the safe core profile" {
    const options: Options = .{};

    try std.testing.expectEqual(DisplayMode.inline_math, options.display_mode);
    try std.testing.expect(options.strict);
    try std.testing.expectEqual(Profile.core, options.profile);
    try std.testing.expectEqual(MacroPolicy.disabled, options.macro_policy);
    try std.testing.expectEqual(@as(u32, 1024), options.limits.max_macro_expansions);
}

test "AMS profile includes the core command surface" {
    try std.testing.expect(Profile.core.includes(.core));
    try std.testing.expect(!Profile.core.includes(.ams));
    try std.testing.expect(Profile.ams.includes(.core));
    try std.testing.expect(Profile.ams.includes(.ams));
}

test "display mode and limits are configurable" {
    const options: Options = .{
        .display_mode = .display_math,
        .limits = .{ .max_source_bytes = 1024 },
    };

    try std.testing.expectEqual(DisplayMode.display_math, options.display_mode);
    try std.testing.expectEqual(@as(u32, 1024), options.limits.max_source_bytes);
}

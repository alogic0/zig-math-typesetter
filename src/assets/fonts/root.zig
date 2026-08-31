//! Packaged browser-font identity and integrity tests.

const std = @import("std");

pub const asset_id = "stix-two-math-2.13-html-v4";
pub const source_sha256 = "2e0331951fd61efb60e4247db7e1b6b7f516f224987d6290c1d45437809a0977";
pub const woff2_sha256 = "a126ea63cf5e9772223bc1275f53bce9333aa75f26d53bd2283a836c47a24760";
pub const woff2_size = 539_912;
pub const relative_path = "fonts/ZigMathSTIX.woff2";

test "packaged WOFF2 has the reviewed identity and budget" {
    const bytes = @embedFile("ZigMathSTIX.woff2");
    try std.testing.expectEqual(@as(usize, woff2_size), bytes.len);
    try std.testing.expectEqualStrings("wOF2", bytes[0..4]);
    try std.testing.expect(bytes.len < 1_500_000);
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    var encoded: [digest.len * 2]u8 = undefined;
    _ = std.fmt.bufPrint(&encoded, "{x}", .{digest}) catch unreachable;
    try std.testing.expectEqualStrings(woff2_sha256, &encoded);
}

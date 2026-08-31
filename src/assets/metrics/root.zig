//! Reviewed, generated metric assets. No font parser is linked at runtime.

const std = @import("std");

pub const types = @import("types.zig");
pub const stix_two_math = @import("stix_two_math.zig");

test "STIX metric table is sorted and structurally valid" {
    try std.testing.expectEqualStrings("stix-two-math-2.13", stix_two_math.asset_id);
    try std.testing.expectEqual(@as(u16, 1000), stix_two_math.units_per_em);
    try std.testing.expect(stix_two_math.glyphs.len > 2500);
    try std.testing.expect(stix_two_math.constants.get(.fraction_rule_thickness) > 0);
    try std.testing.expect(stix_two_math.constants.get(.radical_rule_thickness) > 0);

    var previous: ?u21 = null;
    for (stix_two_math.glyphs) |glyph| {
        if (previous) |scalar| try std.testing.expect(scalar < glyph.scalar);
        try std.testing.expect(glyph.height >= 0);
        try std.testing.expect(glyph.depth >= 0);
        previous = glyph.scalar;
    }
}

test "STIX metric table covers representative layout primitives" {
    const required = [_]u21{ 'A', 'x', '0', '+', '=', 'α', '∀', '∃', '∑', '∫', '√', '(', ')', 0x1d434, 0x1d7ff };
    for (required) |scalar| {
        var found = false;
        for (stix_two_math.glyphs) |glyph| {
            if (glyph.scalar == scalar) {
                found = true;
                break;
            }
            if (glyph.scalar > scalar) break;
        }
        try std.testing.expect(found);
    }
}

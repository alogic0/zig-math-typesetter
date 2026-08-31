//! Public fixed-point metrics and owned visual box-tree foundation.

const std = @import("std");

pub const unit = @import("unit.zig");
pub const metrics = @import("metrics.zig");
pub const box = @import("box.zig");
pub const spacing = @import("spacing.zig");
pub const debug = @import("debug.zig");
pub const engine = @import("layout.zig");

fn buildRepresentativeTree(allocator: std.mem.Allocator) !box.Tree {
    const x_metrics = (try metrics.stix_two_math.glyph('x')).?;
    var builder = try box.Builder.init(allocator, .{});
    defer builder.deinit();
    const glyph = try builder.addGlyphRun(&.{box.Glyph.fromMetrics(x_metrics)}, .{
        .advance = x_metrics.advance,
        .height = x_metrics.height,
        .depth = x_metrics.depth,
    });
    const kern = try builder.addKern(unit.MathUnit.fromRaw(1024));
    const row = try builder.addHorizontalList(&.{ glyph, kern }, .{
        .advance = try x_metrics.advance.add(unit.MathUnit.fromRaw(1024)),
        .height = x_metrics.height,
        .depth = x_metrics.depth,
    });
    const root = try builder.addAccessibilityBoundary(row, .{ .start = 0, .end = 1 });
    return builder.finish(root);
}

test "debug layout output is deterministic" {
    var tree = try buildRepresentativeTree(std.testing.allocator);
    defer tree.deinit();
    const first = try debug.renderAlloc(std.testing.allocator, &tree);
    defer std.testing.allocator.free(first);
    const second = try debug.renderAlloc(std.testing.allocator, &tree);
    defer std.testing.allocator.free(second);
    try std.testing.expectEqualStrings(first, second);
    try std.testing.expectEqualStrings(
        "(accessibility-boundary index=3 advance=32415 height=30998 depth=0 span=0..1\n" ++
            "  (horizontal-list index=2 advance=32415 height=30998 depth=0\n" ++
            "    (glyph-run index=0 advance=31391 height=30998 depth=0\n" ++
            "      (glyph scalar=U+0078 glyph-id=279 advance=31391 italic=0 skew=720)\n" ++
            "    )\n" ++
            "    (kern index=1 advance=1024 height=0 depth=0 amount=1024)\n" ++
            "  )\n" ++
            ")",
        first,
    );
}

fn exerciseAllocationFailures(allocator: std.mem.Allocator) !void {
    var tree = try buildRepresentativeTree(allocator);
    defer tree.deinit();
    const output = try debug.renderAlloc(allocator, &tree);
    defer allocator.free(output);
}

test "layout ownership cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseAllocationFailures,
        .{},
    );
}

test "public layout declarations load" {
    std.testing.refAllDecls(@This());
}

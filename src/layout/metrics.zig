//! Immutable metric-provider contract backed by generated design-unit tables.

const std = @import("std");
const generated = @import("../assets/metrics/root.zig");
const raw_types = generated.types;
const unit = @import("unit.zig");

pub const MathUnit = unit.MathUnit;

pub const MetricSetId = enum {
    stix_two_math_2_13,

    pub fn assetId(id: MetricSetId) []const u8 {
        return switch (id) {
            .stix_two_math_2_13 => generated.stix_two_math.asset_id,
        };
    }
};

pub const GlyphMetrics = struct {
    scalar: u21,
    glyph_id: u16,
    advance: MathUnit,
    height: MathUnit,
    depth: MathUnit,
    italic_correction: MathUnit,
    skew: MathUnit,
};

pub const MathConstants = struct {
    script_percent_scale_down: i16,
    script_script_percent_scale_down: i16,
    delimited_sub_formula_min_height: MathUnit,
    display_operator_min_height: MathUnit,
    values: [raw_types.constant_count]MathUnit,
    radical_degree_bottom_raise_percent: i16,
    min_connector_overlap: MathUnit,

    pub fn get(constants: MathConstants, name: raw_types.Constant) MathUnit {
        return constants.values[@backingInt(name)];
    }
};

pub const Constant = raw_types.Constant;

const Data = struct {
    id: MetricSetId,
    units_per_em: u16,
    raw_glyphs: []const raw_types.RawGlyphMetrics,
    raw_constants: raw_types.RawMathConstants,
};

/// A validated immutable metric set. Its backing `Data` type is private so
/// callers cannot construct a provider that bypasses generation-time checks.
pub const MetricSet = struct {
    data: *const Data,

    pub fn id(set: MetricSet) MetricSetId {
        return set.data.id;
    }

    pub fn glyph(set: MetricSet, scalar: u21) Error!?GlyphMetrics {
        var low: usize = 0;
        var high: usize = set.data.raw_glyphs.len;
        while (low < high) {
            const middle = low + (high - low) / 2;
            const raw = set.data.raw_glyphs[middle];
            if (scalar < raw.scalar) {
                high = middle;
            } else if (scalar > raw.scalar) {
                low = middle + 1;
            } else {
                return try set.convertGlyph(raw);
            }
        }
        return null;
    }

    pub fn constants(set: MetricSet) Error!MathConstants {
        if (set.data.units_per_em == 0) return error.InvalidMetricSet;
        var result: MathConstants = undefined;
        result.script_percent_scale_down = set.data.raw_constants.script_percent_scale_down;
        result.script_script_percent_scale_down = set.data.raw_constants.script_script_percent_scale_down;
        if (result.script_percent_scale_down <= 0 or result.script_percent_scale_down > 100 or
            result.script_script_percent_scale_down <= 0 or
            result.script_script_percent_scale_down > result.script_percent_scale_down)
        {
            return error.InvalidMetricSet;
        }
        result.delimited_sub_formula_min_height = try set.convert(set.data.raw_constants.delimited_sub_formula_min_height);
        result.display_operator_min_height = try set.convert(set.data.raw_constants.display_operator_min_height);
        for (&result.values, set.data.raw_constants.values) |*destination, source| {
            destination.* = try set.convert(source);
        }
        result.radical_degree_bottom_raise_percent = set.data.raw_constants.radical_degree_bottom_raise_percent;
        result.min_connector_overlap = try set.convert(set.data.raw_constants.min_connector_overlap);
        return result;
    }

    pub fn validate(set: MetricSet) Error!void {
        if (set.data.units_per_em == 0 or set.data.raw_glyphs.len == 0) return error.InvalidMetricSet;
        var previous: ?u21 = null;
        for (set.data.raw_glyphs) |raw| {
            if (previous) |scalar| if (scalar >= raw.scalar) return error.InvalidMetricSet;
            if (raw.height < 0 or raw.depth < 0) return error.InvalidMetricSet;
            _ = try set.convertGlyph(raw);
            previous = raw.scalar;
        }
        _ = try set.constants();
    }

    fn convertGlyph(set: MetricSet, raw: raw_types.RawGlyphMetrics) Error!GlyphMetrics {
        if (raw.height < 0 or raw.depth < 0) return error.InvalidMetricSet;
        return .{
            .scalar = raw.scalar,
            .glyph_id = raw.glyph_id,
            .advance = try set.convert(raw.advance),
            .height = try set.convert(raw.height),
            .depth = try set.convert(raw.depth),
            .italic_correction = try set.convert(raw.italic_correction),
            .skew = try set.convert(raw.skew),
        };
    }

    fn convert(set: MetricSet, value: anytype) Error!MathUnit {
        return MathUnit.fromFontUnits(@as(i32, value), set.data.units_per_em) catch |err| switch (err) {
            error.InvalidScale => error.InvalidMetricSet,
            error.Overflow => error.Overflow,
        };
    }
};

pub const Error = error{ InvalidMetricSet, Overflow };

const stix_two_math_data: Data = .{
    .id = .stix_two_math_2_13,
    .units_per_em = generated.stix_two_math.units_per_em,
    .raw_glyphs = &generated.stix_two_math.glyphs,
    .raw_constants = generated.stix_two_math.constants,
};

pub const stix_two_math: MetricSet = .{ .data = &stix_two_math_data };

test "compiled metric set provides fixed point glyphs and constants" {
    try stix_two_math.validate();
    const x = (try stix_two_math.glyph('x')).?;
    try std.testing.expectEqual(@as(u21, 'x'), x.scalar);
    try std.testing.expect(x.advance.raw > 0);
    try std.testing.expect(x.height.raw > 0);
    const constants_value = try stix_two_math.constants();
    try std.testing.expect(constants_value.get(.axis_height).raw > 0);
    try std.testing.expect(constants_value.get(.radical_kern_after_degree).raw < 0);
    try std.testing.expectEqualStrings(
        "stix-two-math-2.13",
        stix_two_math.id().assetId(),
    );
}

test "missing glyph and forged metric data are explicit" {
    try std.testing.expectEqual(@as(?GlyphMetrics, null), try stix_two_math.glyph(0x10ffff));
    const invalid_data: Data = .{
        .id = .stix_two_math_2_13,
        .units_per_em = 0,
        .raw_glyphs = stix_two_math_data.raw_glyphs[0..1],
        .raw_constants = stix_two_math_data.raw_constants,
    };
    const invalid: MetricSet = .{ .data = &invalid_data };
    try std.testing.expectError(error.InvalidMetricSet, invalid.validate());
}

//! Bounds-checked reader for the OpenType data needed by metric generation.

const std = @import("std");
const metric_types = @import("metric_types");

pub const RawGlyphMetrics = metric_types.RawGlyphMetrics;
pub const RawMathConstants = metric_types.RawMathConstants;

pub const Variant = struct {
    metrics: RawGlyphMetrics,
    advance: u16,
};

pub const AssemblyPart = struct {
    metrics: RawGlyphMetrics,
    start_connector: u16,
    end_connector: u16,
    full_advance: u16,
    extender: bool,
};

pub const Construction = struct {
    variants: []Variant,
    parts: []AssemblyPart,
};

pub const Error = error{
    InvalidFont,
    MissingTable,
    UnsupportedFont,
    InvalidTable,
    Overflow,
};

const Table = struct {
    offset: usize,
    length: usize,
};

pub const Font = struct {
    data: []const u8,
    units_per_em: u16,
    num_glyphs: u16,
    number_of_h_metrics: u16,
    loca_is_long: bool,
    cmap: Table,
    head: Table,
    hmtx: Table,
    loca: Table,
    glyf: Table,
    math: Table,

    pub fn init(data: []const u8) Error!Font {
        if (data.len < 12) return error.InvalidFont;
        const scaler = try readU32(data, 0);
        if (scaler != 0x00010000) return error.UnsupportedFont;

        const table_count = try readU16(data, 4);
        const directory_len = try checkedMul(@as(usize, table_count), 16);
        _ = try slice(data, 12, directory_len);

        const cmap = (try findTable(data, table_count, "cmap")) orelse return error.MissingTable;
        const head = (try findTable(data, table_count, "head")) orelse return error.MissingTable;
        const hhea = (try findTable(data, table_count, "hhea")) orelse return error.MissingTable;
        const hmtx = (try findTable(data, table_count, "hmtx")) orelse return error.MissingTable;
        const maxp = (try findTable(data, table_count, "maxp")) orelse return error.MissingTable;
        const loca = (try findTable(data, table_count, "loca")) orelse return error.MissingTable;
        const glyf = (try findTable(data, table_count, "glyf")) orelse return error.MissingTable;
        const math = (try findTable(data, table_count, "MATH")) orelse return error.MissingTable;

        _ = try tableSlice(data, head, 54);
        _ = try tableSlice(data, hhea, 36);
        _ = try tableSlice(data, maxp, 6);
        _ = try tableSlice(data, math, 10);

        const units_per_em = try readTableU16(data, head, 18);
        if (units_per_em < 16 or units_per_em > 16_384) return error.InvalidTable;
        const loca_format = try readTableI16(data, head, 50);
        if (loca_format != 0 and loca_format != 1) return error.UnsupportedFont;

        const num_glyphs = try readTableU16(data, maxp, 4);
        if (num_glyphs == 0) return error.InvalidTable;
        const number_of_h_metrics = try readTableU16(data, hhea, 34);
        if (number_of_h_metrics == 0 or number_of_h_metrics > num_glyphs) return error.InvalidTable;

        const required_hmtx = try checkedAdd(
            try checkedMul(@as(usize, number_of_h_metrics), 4),
            try checkedMul(@as(usize, num_glyphs - number_of_h_metrics), 2),
        );
        _ = try tableSlice(data, hmtx, required_hmtx);
        const required_loca = try checkedMul(
            @as(usize, num_glyphs) + 1,
            if (loca_format == 1) @as(usize, 4) else 2,
        );
        _ = try tableSlice(data, loca, required_loca);

        var font: Font = .{
            .data = data,
            .units_per_em = units_per_em,
            .num_glyphs = num_glyphs,
            .number_of_h_metrics = number_of_h_metrics,
            .loca_is_long = loca_format == 1,
            .cmap = cmap,
            .head = head,
            .hmtx = hmtx,
            .loca = loca,
            .glyf = glyf,
            .math = math,
        };
        _ = try font.cmapSubtable();
        _ = try font.mathConstants();
        return font;
    }

    pub fn mathConstants(font: Font) Error!RawMathConstants {
        const major = try readTableU16(font.data, font.math, 0);
        const minor = try readTableU16(font.data, font.math, 2);
        if (major != 1 or minor != 0) return error.UnsupportedFont;
        const constants_offset = try readTableU16(font.data, font.math, 4);
        const constants_start = try checkedAdd(font.math.offset, constants_offset);
        const constants_table = Table{
            .offset = constants_start,
            .length = try remainingIn(font.math, constants_start),
        };
        _ = try tableSlice(font.data, constants_table, 214);

        var result: RawMathConstants = undefined;
        result.script_percent_scale_down = try readTableI16(font.data, constants_table, 0);
        result.script_script_percent_scale_down = try readTableI16(font.data, constants_table, 2);
        result.delimited_sub_formula_min_height = try readTableU16(font.data, constants_table, 4);
        result.display_operator_min_height = try readTableU16(font.data, constants_table, 6);
        for (&result.values, 0..) |*value, index| {
            value.* = try readTableI16(font.data, constants_table, 8 + index * 4);
        }
        result.radical_degree_bottom_raise_percent = try readTableI16(
            font.data,
            constants_table,
            8 + metric_types.constant_count * 4,
        );

        const variants_offset = try readTableU16(font.data, font.math, 8);
        if (variants_offset == 0) return error.InvalidTable;
        const variants_start = try checkedAdd(font.math.offset, variants_offset);
        const variants_table = Table{
            .offset = variants_start,
            .length = try remainingIn(font.math, variants_start),
        };
        result.min_connector_overlap = try readTableU16(font.data, variants_table, 0);
        return result;
    }

    pub fn glyphMetrics(font: Font, scalar: u21) Error!?RawGlyphMetrics {
        const glyph_id = try font.glyphIndex(scalar) orelse return null;
        return try font.glyphMetricsById(scalar, glyph_id);
    }

    fn glyphMetricsById(font: Font, scalar: u21, glyph_id: u16) Error!RawGlyphMetrics {
        if (glyph_id >= font.num_glyphs) return error.InvalidTable;

        const advance_index = if (glyph_id < font.number_of_h_metrics)
            @as(usize, glyph_id) * 4
        else
            @as(usize, font.number_of_h_metrics - 1) * 4;
        const advance = try readTableU16(font.data, font.hmtx, advance_index);

        const start = try font.glyphOffset(glyph_id);
        const end = try font.glyphOffset(glyph_id + 1);
        if (end < start or end > font.glyf.length) return error.InvalidTable;
        var y_min: i16 = 0;
        var y_max: i16 = 0;
        if (end != start) {
            const glyph = Table{
                .offset = try checkedAdd(font.glyf.offset, start),
                .length = end - start,
            };
            _ = try tableSlice(font.data, glyph, 10);
            y_min = try readTableI16(font.data, glyph, 4);
            y_max = try readTableI16(font.data, glyph, 8);
        }
        const height_i32 = @max(@as(i32, y_max), 0);
        const depth_i32 = @max(-@as(i32, y_min), 0);
        const italic = try font.mathGlyphValue(glyph_id, .italic);
        const attachment = try font.mathGlyphValue(glyph_id, .top_accent);
        const default_attachment: i32 = @divTrunc(@as(i32, advance), 2);
        const skew_i32 = @as(i32, attachment orelse @intCast(default_attachment)) - default_attachment;

        return .{
            .scalar = scalar,
            .glyph_id = glyph_id,
            .advance = advance,
            .height = std.math.cast(i16, height_i32) orelse return error.Overflow,
            .depth = std.math.cast(i16, depth_i32) orelse return error.Overflow,
            .italic_correction = italic orelse 0,
            .skew = std.math.cast(i16, skew_i32) orelse return error.Overflow,
        };
    }

    pub fn mathConstructionAlloc(
        font: Font,
        allocator: std.mem.Allocator,
        scalar: u21,
        axis: metric_types.Axis,
    ) (Error || std.mem.Allocator.Error)!?Construction {
        const base_glyph = try font.glyphIndex(scalar) orelse return null;
        const variants_offset = try readTableU16(font.data, font.math, 8);
        if (variants_offset == 0) return null;
        const variants_start = try checkedAdd(font.math.offset, variants_offset);
        const variants_table = Table{
            .offset = variants_start,
            .length = try remainingIn(font.math, variants_start),
        };
        _ = try tableSlice(font.data, variants_table, 10);
        const coverage_offset = try readTableU16(
            font.data,
            variants_table,
            if (axis == .vertical) 2 else 4,
        );
        const vertical_count = try readTableU16(font.data, variants_table, 6);
        const axis_count = try readTableU16(
            font.data,
            variants_table,
            if (axis == .vertical) 6 else 8,
        );
        if (coverage_offset == 0 or axis_count == 0) return null;
        const coverage_start = try checkedAdd(variants_table.offset, coverage_offset);
        const coverage = Table{
            .offset = coverage_start,
            .length = try remainingIn(variants_table, coverage_start),
        };
        const coverage_index = try coverageIndex(font.data, coverage, base_glyph) orelse return null;
        if (coverage_index >= axis_count) return error.InvalidTable;
        const construction_offsets = try checkedAdd(
            10,
            try checkedMul(if (axis == .vertical) @as(usize, coverage_index) else @as(usize, vertical_count) + coverage_index, 2),
        );
        const construction_offset = try readTableU16(font.data, variants_table, construction_offsets);
        if (construction_offset == 0) return error.InvalidTable;
        const construction_start = try checkedAdd(variants_table.offset, construction_offset);
        const construction = Table{
            .offset = construction_start,
            .length = try remainingIn(variants_table, construction_start),
        };
        _ = try tableSlice(font.data, construction, 4);
        const assembly_offset = try readTableU16(font.data, construction, 0);
        const variant_count = try readTableU16(font.data, construction, 2);
        _ = try tableSlice(font.data, construction, try checkedAdd(4, try checkedMul(variant_count, 4)));

        const variants = try allocator.alloc(Variant, variant_count);
        errdefer allocator.free(variants);
        for (variants, 0..) |*variant, index| {
            const record = 4 + index * 4;
            const glyph_id = try readTableU16(font.data, construction, record);
            variant.* = .{
                .metrics = try font.glyphMetricsById(scalar, glyph_id),
                .advance = try readTableU16(font.data, construction, record + 2),
            };
        }

        var parts: []AssemblyPart = &.{};
        if (assembly_offset != 0) {
            const assembly_start = try checkedAdd(construction.offset, assembly_offset);
            const assembly = Table{
                .offset = assembly_start,
                .length = try remainingIn(construction, assembly_start),
            };
            _ = try tableSlice(font.data, assembly, 6);
            const part_count = try readTableU16(font.data, assembly, 4);
            _ = try tableSlice(font.data, assembly, try checkedAdd(6, try checkedMul(part_count, 10)));
            parts = try allocator.alloc(AssemblyPart, part_count);
            errdefer allocator.free(parts);
            for (parts, 0..) |*part, index| {
                const record = 6 + index * 10;
                const glyph_id = try readTableU16(font.data, assembly, record);
                part.* = .{
                    .metrics = try font.glyphMetricsById(scalar, glyph_id),
                    .start_connector = try readTableU16(font.data, assembly, record + 2),
                    .end_connector = try readTableU16(font.data, assembly, record + 4),
                    .full_advance = try readTableU16(font.data, assembly, record + 6),
                    .extender = (try readTableU16(font.data, assembly, record + 8) & 1) != 0,
                };
            }
        }
        return .{ .variants = variants, .parts = parts };
    }

    fn glyphOffset(font: Font, glyph_id: u16) Error!usize {
        if (glyph_id > font.num_glyphs) return error.InvalidTable;
        if (font.loca_is_long) {
            return try readTableU32(font.data, font.loca, @as(usize, glyph_id) * 4);
        }
        return try checkedMul(try readTableU16(font.data, font.loca, @as(usize, glyph_id) * 2), 2);
    }

    fn cmapSubtable(font: Font) Error!Table {
        _ = try tableSlice(font.data, font.cmap, 4);
        const count = try readTableU16(font.data, font.cmap, 2);
        _ = try tableSlice(font.data, font.cmap, try checkedAdd(4, try checkedMul(count, 8)));

        var format_12: ?Table = null;
        var format_4: ?Table = null;
        for (0..count) |index| {
            const record_offset = 4 + index * 8;
            const platform = try readTableU16(font.data, font.cmap, record_offset);
            const encoding = try readTableU16(font.data, font.cmap, record_offset + 2);
            if (platform != 0 and !(platform == 3 and (encoding == 1 or encoding == 10))) continue;
            const relative = try readTableU32(font.data, font.cmap, record_offset + 4);
            const start = try checkedAdd(font.cmap.offset, relative);
            const available = try remainingIn(font.cmap, start);
            const candidate = Table{ .offset = start, .length = available };
            const format = try readTableU16(font.data, candidate, 0);
            if (format == 12) {
                const length = try readTableU32(font.data, candidate, 4);
                _ = try tableSlice(font.data, candidate, length);
                format_12 = .{ .offset = start, .length = length };
            } else if (format == 4 and format_4 == null) {
                const length = try readTableU16(font.data, candidate, 2);
                _ = try tableSlice(font.data, candidate, length);
                format_4 = .{ .offset = start, .length = length };
            }
        }
        return format_12 orelse format_4 orelse error.UnsupportedFont;
    }

    fn glyphIndex(font: Font, scalar: u21) Error!?u16 {
        const cmap = try font.cmapSubtable();
        const format = try readTableU16(font.data, cmap, 0);
        return switch (format) {
            12 => font.glyphIndexFormat12(cmap, scalar),
            4 => if (scalar <= 0xffff) font.glyphIndexFormat4(cmap, @intCast(scalar)) else null,
            else => error.UnsupportedFont,
        };
    }

    fn glyphIndexFormat12(font: Font, cmap: Table, scalar: u21) Error!?u16 {
        _ = try tableSlice(font.data, cmap, 16);
        const group_count = try readTableU32(font.data, cmap, 12);
        _ = try tableSlice(font.data, cmap, try checkedAdd(16, try checkedMul(group_count, 12)));
        var low: usize = 0;
        var high: usize = group_count;
        while (low < high) {
            const middle = low + (high - low) / 2;
            const offset = 16 + middle * 12;
            const first = try readTableU32(font.data, cmap, offset);
            const last = try readTableU32(font.data, cmap, offset + 4);
            if (first > last or last > 0x10ffff) return error.InvalidTable;
            if (scalar < first) {
                high = middle;
            } else if (scalar > last) {
                low = middle + 1;
            } else {
                const start_glyph = try readTableU32(font.data, cmap, offset + 8);
                const glyph = try checkedAdd(start_glyph, scalar - first);
                if (glyph == 0) return null;
                return std.math.cast(u16, glyph) orelse return error.InvalidTable;
            }
        }
        return null;
    }

    fn glyphIndexFormat4(font: Font, cmap: Table, scalar: u16) Error!?u16 {
        _ = try tableSlice(font.data, cmap, 16);
        const seg_count_x2 = try readTableU16(font.data, cmap, 6);
        if (seg_count_x2 == 0 or seg_count_x2 % 2 != 0) return error.InvalidTable;
        const seg_count = seg_count_x2 / 2;
        const end_codes = 14;
        const start_codes = try checkedAdd(end_codes, try checkedAdd(seg_count_x2, 2));
        const deltas = try checkedAdd(start_codes, seg_count_x2);
        const range_offsets = try checkedAdd(deltas, seg_count_x2);
        _ = try tableSlice(font.data, cmap, try checkedAdd(range_offsets, seg_count_x2));

        for (0..seg_count) |index| {
            const end = try readTableU16(font.data, cmap, end_codes + index * 2);
            if (scalar > end) continue;
            const start = try readTableU16(font.data, cmap, start_codes + index * 2);
            if (scalar < start) return null;
            const delta_bits = try readTableU16(font.data, cmap, deltas + index * 2);
            const range_offset = try readTableU16(font.data, cmap, range_offsets + index * 2);
            var glyph: u16 = undefined;
            if (range_offset == 0) {
                glyph = scalar +% delta_bits;
            } else {
                const word_offset = range_offsets + index * 2;
                const glyph_offset = try checkedAdd(
                    try checkedAdd(word_offset, range_offset),
                    try checkedMul(@as(usize, scalar - start), 2),
                );
                glyph = try readTableU16(font.data, cmap, glyph_offset);
                if (glyph != 0) glyph +%= delta_bits;
            }
            return if (glyph == 0) null else glyph;
        }
        return null;
    }

    const MathGlyphValue = enum { italic, top_accent };

    fn mathGlyphValue(font: Font, glyph_id: u16, value_kind: MathGlyphValue) Error!?i16 {
        const glyph_info_offset = try readTableU16(font.data, font.math, 6);
        if (glyph_info_offset == 0) return null;
        const glyph_info_start = try checkedAdd(font.math.offset, glyph_info_offset);
        const glyph_info = Table{
            .offset = glyph_info_start,
            .length = try remainingIn(font.math, glyph_info_start),
        };
        _ = try tableSlice(font.data, glyph_info, 8);
        const subtable_offset = try readTableU16(
            font.data,
            glyph_info,
            if (value_kind == .italic) 0 else 2,
        );
        if (subtable_offset == 0) return null;
        const subtable_start = try checkedAdd(glyph_info.offset, subtable_offset);
        const subtable = Table{
            .offset = subtable_start,
            .length = try remainingIn(glyph_info, subtable_start),
        };
        _ = try tableSlice(font.data, subtable, 4);
        const coverage_offset = try readTableU16(font.data, subtable, 0);
        const count = try readTableU16(font.data, subtable, 2);
        _ = try tableSlice(font.data, subtable, try checkedAdd(4, try checkedMul(count, 4)));
        const coverage_start = try checkedAdd(subtable.offset, coverage_offset);
        const coverage = Table{
            .offset = coverage_start,
            .length = try remainingIn(subtable, coverage_start),
        };
        const index = try coverageIndex(font.data, coverage, glyph_id) orelse return null;
        if (index >= count) return error.InvalidTable;
        return @as(?i16, try readTableI16(font.data, subtable, 4 + @as(usize, index) * 4));
    }
};

fn coverageIndex(data: []const u8, coverage: Table, glyph_id: u16) Error!?u16 {
    const format = try readTableU16(data, coverage, 0);
    const count = try readTableU16(data, coverage, 2);
    return switch (format) {
        1 => format_1: {
            _ = try tableSlice(data, coverage, try checkedAdd(4, try checkedMul(count, 2)));
            var low: usize = 0;
            var high: usize = count;
            while (low < high) {
                const middle = low + (high - low) / 2;
                const current = try readTableU16(data, coverage, 4 + middle * 2);
                if (glyph_id < current) high = middle else if (glyph_id > current) low = middle + 1 else {
                    break :format_1 @intCast(middle);
                }
            }
            break :format_1 null;
        },
        2 => format_2: {
            _ = try tableSlice(data, coverage, try checkedAdd(4, try checkedMul(count, 6)));
            for (0..count) |range_index| {
                const offset = 4 + range_index * 6;
                const first = try readTableU16(data, coverage, offset);
                const last = try readTableU16(data, coverage, offset + 2);
                const start_index = try readTableU16(data, coverage, offset + 4);
                if (first > last) return error.InvalidTable;
                if (glyph_id < first) break;
                if (glyph_id <= last) {
                    const result = @as(u32, start_index) + glyph_id - first;
                    break :format_2 std.math.cast(u16, result) orelse return error.Overflow;
                }
            }
            break :format_2 null;
        },
        else => error.UnsupportedFont,
    };
}

fn findTable(data: []const u8, count: u16, tag: *const [4]u8) Error!?Table {
    for (0..count) |index| {
        const record = 12 + index * 16;
        if (!std.mem.eql(u8, data[record .. record + 4], tag)) continue;
        const offset = try readU32(data, record + 8);
        const length = try readU32(data, record + 12);
        _ = try slice(data, offset, length);
        return .{ .offset = offset, .length = length };
    }
    return null;
}

fn remainingIn(parent: Table, child_start: usize) Error!usize {
    const parent_end = try checkedAdd(parent.offset, parent.length);
    if (child_start < parent.offset or child_start > parent_end) return error.InvalidTable;
    return parent_end - child_start;
}

fn tableSlice(data: []const u8, table: Table, required: usize) Error![]const u8 {
    if (required > table.length) return error.InvalidTable;
    return slice(data, table.offset, required);
}

fn slice(data: []const u8, offset: usize, length: usize) Error![]const u8 {
    const end = checkedAdd(offset, length) catch return error.Overflow;
    if (end > data.len) return error.InvalidTable;
    return data[offset..end];
}

fn readTableU16(data: []const u8, table: Table, relative: usize) Error!u16 {
    if (relative > table.length or table.length - relative < 2) return error.InvalidTable;
    return readU16(data, try checkedAdd(table.offset, relative));
}

fn readTableI16(data: []const u8, table: Table, relative: usize) Error!i16 {
    return @bitCast(try readTableU16(data, table, relative));
}

fn readTableU32(data: []const u8, table: Table, relative: usize) Error!u32 {
    if (relative > table.length or table.length - relative < 4) return error.InvalidTable;
    return readU32(data, try checkedAdd(table.offset, relative));
}

fn readU16(data: []const u8, offset: usize) Error!u16 {
    const bytes = try slice(data, offset, 2);
    return std.mem.readInt(u16, bytes[0..2], .big);
}

fn readU32(data: []const u8, offset: usize) Error!u32 {
    const bytes = try slice(data, offset, 4);
    return std.mem.readInt(u32, bytes[0..4], .big);
}

fn checkedAdd(a: anytype, b: anytype) Error!usize {
    return std.math.add(usize, @intCast(a), @intCast(b)) catch error.Overflow;
}

fn checkedMul(a: anytype, b: anytype) Error!usize {
    return std.math.mul(usize, @intCast(a), @intCast(b)) catch error.Overflow;
}

test "rejects truncated and forged table directories" {
    try std.testing.expectError(error.InvalidFont, Font.init(&.{ 0, 1, 0 }));

    var directory: [28]u8 = @splat(0);
    std.mem.writeInt(u32, directory[0..4], 0x00010000, .big);
    std.mem.writeInt(u16, directory[4..6], 1, .big);
    @memcpy(directory[12..16], "head");
    std.mem.writeInt(u32, directory[20..24], 0xfffffff0, .big);
    std.mem.writeInt(u32, directory[24..28], 64, .big);
    try std.testing.expectError(error.InvalidTable, Font.init(&directory));
}

test "coverage formats are bounds checked" {
    const format_one = [_]u8{ 0, 1, 0, 2, 0, 3, 0, 7 };
    try std.testing.expectEqual(@as(?u16, 0), try coverageIndex(&format_one, .{ .offset = 0, .length = 8 }, 3));
    try std.testing.expectEqual(@as(?u16, 1), try coverageIndex(&format_one, .{ .offset = 0, .length = 8 }, 7));
    try std.testing.expectEqual(@as(?u16, null), try coverageIndex(&format_one, .{ .offset = 0, .length = 8 }, 5));

    const malformed = [_]u8{ 0, 2, 0, 1, 0, 8, 0, 7, 0, 0 };
    try std.testing.expectError(error.InvalidTable, coverageIndex(&malformed, .{ .offset = 0, .length = 10 }, 7));
}

test "checked arithmetic reports overflow" {
    try std.testing.expectError(error.Overflow, checkedAdd(std.math.maxInt(usize), 1));
    try std.testing.expectError(error.Overflow, checkedMul(std.math.maxInt(usize), 2));
}

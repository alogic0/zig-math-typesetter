//! Compact, generator-facing font metrics in OpenType design units.

pub const Constant = enum(u8) {
    math_leading,
    axis_height,
    accent_base_height,
    flattened_accent_base_height,
    subscript_shift_down,
    subscript_top_max,
    subscript_baseline_drop_min,
    superscript_shift_up,
    superscript_shift_up_cramped,
    superscript_bottom_min,
    superscript_baseline_drop_max,
    sub_superscript_gap_min,
    superscript_bottom_max_with_subscript,
    space_after_script,
    upper_limit_gap_min,
    upper_limit_baseline_rise_min,
    lower_limit_gap_min,
    lower_limit_baseline_drop_min,
    stack_top_shift_up,
    stack_top_display_style_shift_up,
    stack_bottom_shift_down,
    stack_bottom_display_style_shift_down,
    stack_gap_min,
    stack_display_style_gap_min,
    stretch_stack_top_shift_up,
    stretch_stack_bottom_shift_down,
    stretch_stack_gap_above_min,
    stretch_stack_gap_below_min,
    fraction_numerator_shift_up,
    fraction_numerator_display_style_shift_up,
    fraction_denominator_shift_down,
    fraction_denominator_display_style_shift_down,
    fraction_numerator_gap_min,
    fraction_numerator_display_style_gap_min,
    fraction_rule_thickness,
    fraction_denominator_gap_min,
    fraction_denominator_display_style_gap_min,
    skewed_fraction_horizontal_gap,
    skewed_fraction_vertical_gap,
    overbar_vertical_gap,
    overbar_rule_thickness,
    overbar_extra_ascender,
    underbar_vertical_gap,
    underbar_rule_thickness,
    underbar_extra_descender,
    radical_vertical_gap,
    radical_display_style_vertical_gap,
    radical_rule_thickness,
    radical_extra_ascender,
    radical_kern_before_degree,
    radical_kern_after_degree,
};

pub const constant_count = @typeInfo(Constant).@"enum".field_names.len;

pub const RawMathConstants = struct {
    script_percent_scale_down: i16,
    script_script_percent_scale_down: i16,
    delimited_sub_formula_min_height: u16,
    display_operator_min_height: u16,
    values: [constant_count]i16,
    radical_degree_bottom_raise_percent: i16,
    min_connector_overlap: u16,

    pub fn get(constants: RawMathConstants, name: Constant) i16 {
        return constants.values[@backingInt(name)];
    }
};

pub const RawGlyphMetrics = struct {
    scalar: u21,
    glyph_id: u16,
    advance: u16,
    height: i16,
    depth: i16,
    italic_correction: i16,
    skew: i16,
};

pub const Axis = enum(u8) {
    vertical,
    horizontal,
};

pub const RawVariant = struct {
    glyph_id: u16,
    advance: u16,
    size: u16,
    height: i16,
    depth: i16,
    italic_correction: i16,
    skew: i16,
};

pub const RawAssemblyPart = struct {
    glyph_id: u16,
    advance: u16,
    height: i16,
    depth: i16,
    start_connector: u16,
    end_connector: u16,
    full_advance: u16,
    extender: bool,
};

pub const RawConstruction = struct {
    scalar: u21,
    axis: Axis,
    variants_start: u16,
    variants_len: u16,
    parts_start: u16,
    parts_len: u16,
};

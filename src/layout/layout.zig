//! Converts supported normalized math expressions into visual layout boxes.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArrayList = std.ArrayList;
const command_registry = @import("../command_registry.zig");
const ast = @import("../ast.zig");
const diagnostic = @import("../diagnostic.zig");
const math_alphabet = @import("../math_alphabet.zig");
const normalize = @import("../normalize.zig");
const boxes = @import("box.zig");
const metrics_module = @import("metrics.zig");
const atom_spacing = @import("spacing.zig");
const unit = @import("unit.zig");

pub const FailureCode = enum(u8) {
    missing_glyph = 1,
    unsupported_node = 2,
    invalid_source_span = 3,
    invalid_utf8 = 4,
    invalid_document = 5,
};

pub const Failure = struct {
    code: FailureCode,
    span: diagnostic.Span,
    scalar: ?u21 = null,
};

pub const Result = union(enum) {
    tree: boxes.Tree,
    failure: Failure,

    pub fn deinit(result: *Result) void {
        switch (result.*) {
            .tree => |*tree| tree.deinit(),
            .failure => {},
        }
        result.* = undefined;
    }
};

pub const Error = boxes.BuildError || metrics_module.Error || unit.Error;

const InternalError = Error || error{LayoutFailure};

const BuiltNode = struct {
    index: boxes.NodeIndex,
    dimensions: boxes.Dimensions,
    atom_class: ?atom_spacing.AtomClass = null,
    italic_correction: unit.MathUnit = .zero,
};

const Engine = struct {
    source: []const u8,
    normalized: *const normalize.Document,
    metrics: metrics_module.MetricSet,
    constants: metrics_module.MathConstants,
    builder: *boxes.Builder,
    // MathML renders an unqualified <mi> in mathematical italic. Map visual
    // identifiers to the same Unicode alphabet so the metric glyph and the
    // browser glyph remain identical across backends.
    alphabet: ?command_registry.MathAlphabet = .italic,
    size_percent: i32 = 100,
    failure: ?Failure = null,

    fn buildNode(engine: *Engine, normalized_index: normalize.NodeIndex) InternalError!BuiltNode {
        const node = engine.normalized.node(normalized_index) orelse
            return engine.fail(.invalid_document, .point(0), null);
        return switch (node.data) {
            .row => |range| engine.buildRow(node, range),
            .text => |span| engine.buildText(node, span),
            .operator_name => |span| engine.buildUprightSourceAtom(node, span, .operator, false),
            .spacing => |spacing| engine.buildSpacing(node, spacing),
            .symbol => |symbol| symbol: {
                const info = command_registry.lookupSymbol(symbol);
                const scalar = if (info.role == .identifier)
                    engine.mapAlphabetScalar(info.scalar)
                else
                    info.scalar;
                var built = try engine.buildScalar(node, scalar, node.span);
                built.atom_class = symbolAtomClass(info.atom_class);
                break :symbol built;
            },
            .named_operator => |operator| engine.buildBytesAtom(
                node,
                command_registry.lookupNamedOperator(operator).text,
                node.span,
                .operator,
                false,
            ),
            .relax => engine.buildKern(.zero),
            .identifier => engine.buildSourceAtom(node, node.span, .ordinary, true),
            .number => engine.buildUprightSourceAtom(node, node.span, .ordinary, true),
            .operator => engine.buildClassifiedSourceAtom(node, node.span, classifyOperator),
            .punctuation => engine.buildClassifiedSourceAtom(node, node.span, classifyPunctuation),
            .scripts => |scripts| engine.buildScripts(node, scripts),
            .fraction => |fraction| engine.buildFraction(node, fraction),
            .root => |root| engine.buildRoot(node, root),
            .accent => |accent| engine.buildAccent(node, accent),
            .math_alphabet => |alphabet| engine.buildAlphabet(node, alphabet),
            .math_style => |styled| engine.buildMathStyle(node, styled),
            .math_size => |sized| engine.buildMathSize(node, sized),
            .math_color => |colored| engine.buildMathColor(node, colored),
            .overline => |body| engine.buildBar(node, body, .over),
            .underline => |body| engine.buildBar(node, body, .under),
            .overbrace => |body| engine.buildBrace(node, body, .over),
            .underbrace => |body| engine.buildBrace(node, body, .under),
            .overset => |annotation| engine.buildAnnotation(node, annotation, .over),
            .underset => |annotation| engine.buildAnnotation(node, annotation, .under),
            .fence => |fence| engine.buildFence(node, fence),
            .table => |table| engine.buildTable(node, table, null),
            .array => |array| engine.buildArray(node, array),
            .parenthesized_modulo => |body| engine.buildParenthesizedModulo(node, body),
            .table_row,
            .column_alignment,
            => engine.fail(.unsupported_node, node.span, null),
        };
    }

    fn buildRow(
        engine: *Engine,
        node: *const normalize.Node,
        range: normalize.ChildRange,
    ) InternalError!BuiltNode {
        const normalized_children = engine.normalized.children(range) orelse
            return engine.fail(.invalid_document, node.span, null);
        var items: ArrayList(BuiltNode) = .empty;
        defer items.deinit(engine.builder.allocator);
        var atom_classes: ArrayList(?atom_spacing.AtomClass) = .empty;
        defer atom_classes.deinit(engine.builder.allocator);
        for (normalized_children) |child| {
            const built = try engine.buildNode(child);
            try items.append(engine.builder.allocator, built);
            try atom_classes.append(engine.builder.allocator, built.atom_class);
        }

        atom_spacing.normalizeBinary(atom_classes.items);

        var child_indices: ArrayList(boxes.NodeIndex) = .empty;
        defer child_indices.deinit(engine.builder.allocator);
        var dimensions: boxes.Dimensions = .zero;
        var previous_atom: ?atom_spacing.AtomClass = null;
        var italic_correction: unit.MathUnit = .zero;
        for (items.items, atom_classes.items) |item, atom_class_value| {
            if (atom_class_value) |atom_class| {
                if (previous_atom) |previous| {
                    const automatic = atom_spacing.between(previous, atom_class, isTightStyle(node.style));
                    if (automatic != .none) {
                        const kern = try engine.buildAutomaticSpacing(node.style, automatic);
                        try appendBuilt(engine, &child_indices, &dimensions, kern);
                    }
                }
                previous_atom = atom_class;
                italic_correction = item.italic_correction;
            }
            try appendBuilt(engine, &child_indices, &dimensions, item);
        }
        return .{
            .index = try engine.builder.addHorizontalList(child_indices.items, dimensions),
            .dimensions = dimensions,
            .atom_class = .ordinary,
            .italic_correction = italic_correction,
        };
    }

    fn buildScripts(
        engine: *Engine,
        node: *const normalize.Node,
        scripts: normalize.Scripts,
    ) InternalError!BuiltNode {
        if (scripts.subscript == null and scripts.superscript == null)
            return engine.fail(.invalid_document, node.span, null);
        const base = try engine.buildNode(scripts.base);
        const subscript: ?BuiltNode = if (scripts.subscript) |index|
            try engine.buildNode(index)
        else
            null;
        const superscript: ?BuiltNode = if (scripts.superscript) |index|
            try engine.buildNode(index)
        else
            null;
        const atom_class: atom_spacing.AtomClass = if (scripts.promoted_operator)
            .operator
        else
            base.atom_class orelse .ordinary;
        return switch (scripts.placement) {
            .side => engine.buildSideScripts(
                node.style,
                base,
                subscript,
                superscript,
                atom_class,
            ),
            .limits => engine.buildLimits(
                node.style,
                base,
                subscript,
                superscript,
                atom_class,
            ),
        };
    }

    fn buildSideScripts(
        engine: *Engine,
        style: normalize.Style,
        base: BuiltNode,
        subscript: ?BuiltNode,
        superscript: ?BuiltNode,
        atom_class: atom_spacing.AtomClass,
    ) InternalError!BuiltNode {
        var superscript_shift = unit.MathUnit.zero;
        if (superscript) |sup| {
            superscript_shift = maxUnit(
                try engine.mathConstant(.superscript_shift_up, style),
                try base.dimensions.height.sub(
                    try engine.mathConstant(.superscript_baseline_drop_max, style),
                ),
            );
            superscript_shift = maxUnit(
                superscript_shift,
                try sup.dimensions.depth.add(
                    try engine.mathConstant(.superscript_bottom_min, style),
                ),
            );
        }

        var subscript_shift = unit.MathUnit.zero;
        if (subscript) |sub| {
            subscript_shift = maxUnit(
                try engine.mathConstant(.subscript_shift_down, style),
                try base.dimensions.depth.add(
                    try engine.mathConstant(.subscript_baseline_drop_min, style),
                ),
            );
            subscript_shift = maxUnit(
                subscript_shift,
                try sub.dimensions.height.sub(
                    try engine.mathConstant(.subscript_top_max, style),
                ),
            );
        }

        if (subscript != null and superscript != null) {
            const sub = subscript.?;
            const sup = superscript.?;
            superscript_shift = maxUnit(
                superscript_shift,
                try sup.dimensions.depth.add(
                    try engine.mathConstant(.superscript_bottom_max_with_subscript, style),
                ),
            );
            var gap = try superscript_shift.add(subscript_shift);
            gap = try gap.sub(sup.dimensions.depth);
            gap = try gap.sub(sub.dimensions.height);
            const minimum_gap = try engine.mathConstant(.sub_superscript_gap_min, style);
            if (gap.raw < minimum_gap.raw) {
                subscript_shift = try subscript_shift.add(try minimum_gap.sub(gap));
            }
        }

        var shifted_scripts: [2]BuiltNode = undefined;
        var shifted_count: usize = 0;
        if (subscript) |sub| {
            shifted_scripts[shifted_count] = try engine.buildShifted(
                sub,
                .zero,
                try subscript_shift.negate(),
            );
            shifted_count += 1;
        }
        if (superscript) |sup| {
            shifted_scripts[shifted_count] = try engine.buildShifted(
                sup,
                maxUnit(base.italic_correction, .zero),
                superscript_shift,
            );
            shifted_count += 1;
        }
        const shifted_slice = shifted_scripts[0..shifted_count];
        const stack_dimensions = overlayDimensions(shifted_slice);
        var stack_indices: [2]boxes.NodeIndex = undefined;
        for (shifted_slice, 0..) |shifted, index| stack_indices[index] = shifted.index;
        const stack: BuiltNode = .{
            .index = try engine.builder.addVerticalList(
                stack_indices[0..shifted_count],
                stack_dimensions,
            ),
            .dimensions = stack_dimensions,
        };
        const after = try engine.buildKern(
            try engine.mathConstant(.space_after_script, style),
        );
        const children = [_]BuiltNode{ base, stack, after };
        const dimensions = try horizontalDimensions(&children);
        return .{
            .index = try engine.builder.addHorizontalList(
                &.{ base.index, stack.index, after.index },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = atom_class,
        };
    }

    fn buildLimits(
        engine: *Engine,
        style: normalize.Style,
        base: BuiltNode,
        subscript: ?BuiltNode,
        superscript: ?BuiltNode,
        atom_class: atom_spacing.AtomClass,
    ) InternalError!BuiltNode {
        const italic_absolute = try absoluteUnit(base.italic_correction);
        var advance = base.dimensions.advance;
        if (subscript) |sub| advance = maxUnit(advance, sub.dimensions.advance);
        if (superscript) |sup| advance = maxUnit(advance, sup.dimensions.advance);
        advance = try advance.add(italic_absolute);
        const italic_half = try base.italic_correction.scale(1, 2);

        var shifted: [3]BuiltNode = undefined;
        var shifted_count: usize = 0;
        shifted[shifted_count] = try engine.buildShifted(
            base,
            try centerOffset(advance, base.dimensions.advance),
            .zero,
        );
        shifted_count += 1;
        if (subscript) |sub| {
            var horizontal = try centerOffset(advance, sub.dimensions.advance);
            horizontal = try horizontal.sub(italic_half);
            var shift_down = try base.dimensions.depth.add(sub.dimensions.height);
            shift_down = try shift_down.add(
                try engine.mathConstant(.lower_limit_gap_min, style),
            );
            shift_down = maxUnit(
                shift_down,
                try engine.mathConstant(.lower_limit_baseline_drop_min, style),
            );
            shifted[shifted_count] = try engine.buildShifted(
                sub,
                horizontal,
                try shift_down.negate(),
            );
            shifted_count += 1;
        }
        if (superscript) |sup| {
            var horizontal = try centerOffset(advance, sup.dimensions.advance);
            horizontal = try horizontal.add(italic_half);
            var shift_up = try base.dimensions.height.add(sup.dimensions.depth);
            shift_up = try shift_up.add(
                try engine.mathConstant(.upper_limit_gap_min, style),
            );
            shift_up = maxUnit(
                shift_up,
                try engine.mathConstant(.upper_limit_baseline_rise_min, style),
            );
            shifted[shifted_count] = try engine.buildShifted(sup, horizontal, shift_up);
            shifted_count += 1;
        }

        const shifted_slice = shifted[0..shifted_count];
        var dimensions = overlayDimensions(shifted_slice);
        dimensions.advance = advance;
        var indices: [3]boxes.NodeIndex = undefined;
        for (shifted_slice, 0..) |item, index| indices[index] = item.index;
        return .{
            .index = try engine.builder.addVerticalList(indices[0..shifted_count], dimensions),
            .dimensions = dimensions,
            .atom_class = atom_class,
        };
    }

    fn buildFraction(
        engine: *Engine,
        node: *const normalize.Node,
        fraction: normalize.Fraction,
    ) InternalError!BuiltNode {
        const numerator = try engine.buildNode(fraction.numerator);
        const denominator = try engine.buildNode(fraction.denominator);
        const style = fractionLayoutStyle(fraction.kind, node.style);
        const core = if (fraction.kind == .binomial)
            try engine.buildFractionStack(style, numerator, denominator)
        else
            try engine.buildRuledFraction(style, numerator, denominator);
        if (fraction.kind != .binomial) return core;

        const left = try engine.buildFixedDelimiter(node, '(');
        const right = try engine.buildFixedDelimiter(node, ')');
        const children = [_]BuiltNode{ left, core, right };
        const dimensions = try horizontalDimensions(&children);
        return .{
            .index = try engine.builder.addHorizontalList(
                &.{ left.index, core.index, right.index },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = .ordinary,
        };
    }

    fn buildRuledFraction(
        engine: *Engine,
        style: normalize.Style,
        numerator: BuiltNode,
        denominator: BuiltNode,
    ) InternalError!BuiltNode {
        const display = style == .display;
        const rule_thickness = try engine.mathConstant(.fraction_rule_thickness, style);
        const half_rule = try rule_thickness.scale(1, 2);
        const axis = try engine.mathConstant(.axis_height, style);
        const numerator_gap = try engine.mathConstant(
            if (display)
                .fraction_numerator_display_style_gap_min
            else
                .fraction_numerator_gap_min,
            style,
        );
        const denominator_gap = try engine.mathConstant(
            if (display)
                .fraction_denominator_display_style_gap_min
            else
                .fraction_denominator_gap_min,
            style,
        );

        var numerator_shift = try engine.mathConstant(
            if (display)
                .fraction_numerator_display_style_shift_up
            else
                .fraction_numerator_shift_up,
            style,
        );
        var numerator_clearance = try axis.add(half_rule);
        numerator_clearance = try numerator_clearance.add(numerator_gap);
        numerator_clearance = try numerator_clearance.add(numerator.dimensions.depth);
        numerator_shift = maxUnit(numerator_shift, numerator_clearance);

        var denominator_shift = try engine.mathConstant(
            if (display)
                .fraction_denominator_display_style_shift_down
            else
                .fraction_denominator_shift_down,
            style,
        );
        var denominator_clearance = try denominator.dimensions.height.sub(axis);
        denominator_clearance = try denominator_clearance.add(half_rule);
        denominator_clearance = try denominator_clearance.add(denominator_gap);
        denominator_shift = maxUnit(denominator_shift, denominator_clearance);

        const advance = maxUnit(
            numerator.dimensions.advance,
            denominator.dimensions.advance,
        );
        const shifted_numerator = try engine.buildShifted(
            numerator,
            try centerOffset(advance, numerator.dimensions.advance),
            numerator_shift,
        );
        const shifted_denominator = try engine.buildShifted(
            denominator,
            try centerOffset(advance, denominator.dimensions.advance),
            try denominator_shift.negate(),
        );
        const rule: BuiltNode = .{
            .index = try engine.builder.addRule(.{
                .advance = advance,
                .height = rule_thickness,
                .depth = .zero,
            }),
            .dimensions = .{
                .advance = advance,
                .height = rule_thickness,
                .depth = .zero,
            },
        };
        const shifted_rule = try engine.buildShifted(
            rule,
            .zero,
            try axis.sub(half_rule),
        );
        const children = [_]BuiltNode{
            shifted_numerator,
            shifted_rule,
            shifted_denominator,
        };
        var dimensions = overlayDimensions(&children);
        dimensions.advance = advance;
        return .{
            .index = try engine.builder.addVerticalList(
                &.{
                    shifted_numerator.index,
                    shifted_rule.index,
                    shifted_denominator.index,
                },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = .ordinary,
        };
    }

    fn buildFractionStack(
        engine: *Engine,
        style: normalize.Style,
        numerator: BuiltNode,
        denominator: BuiltNode,
    ) InternalError!BuiltNode {
        const display = style == .display;
        var numerator_shift = try engine.mathConstant(
            if (display) .stack_top_display_style_shift_up else .stack_top_shift_up,
            style,
        );
        var denominator_shift = try engine.mathConstant(
            if (display) .stack_bottom_display_style_shift_down else .stack_bottom_shift_down,
            style,
        );
        const minimum_gap = try engine.mathConstant(
            if (display) .stack_display_style_gap_min else .stack_gap_min,
            style,
        );
        var actual_gap = try numerator_shift.add(denominator_shift);
        actual_gap = try actual_gap.sub(numerator.dimensions.depth);
        actual_gap = try actual_gap.sub(denominator.dimensions.height);
        if (actual_gap.raw < minimum_gap.raw) {
            const missing = try minimum_gap.sub(actual_gap);
            const lower_adjustment = try missing.scale(1, 2);
            numerator_shift = try numerator_shift.add(try missing.sub(lower_adjustment));
            denominator_shift = try denominator_shift.add(lower_adjustment);
        }

        const advance = maxUnit(
            numerator.dimensions.advance,
            denominator.dimensions.advance,
        );
        const shifted_numerator = try engine.buildShifted(
            numerator,
            try centerOffset(advance, numerator.dimensions.advance),
            numerator_shift,
        );
        const shifted_denominator = try engine.buildShifted(
            denominator,
            try centerOffset(advance, denominator.dimensions.advance),
            try denominator_shift.negate(),
        );
        const children = [_]BuiltNode{ shifted_numerator, shifted_denominator };
        var dimensions = overlayDimensions(&children);
        dimensions.advance = advance;
        return .{
            .index = try engine.builder.addVerticalList(
                &.{ shifted_numerator.index, shifted_denominator.index },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = .ordinary,
        };
    }

    fn buildRoot(
        engine: *Engine,
        node: *const normalize.Node,
        root: normalize.Root,
    ) InternalError!BuiltNode {
        const radicand = try engine.buildNode(root.radicand);
        const index: ?BuiltNode = if (root.index) |index_node|
            try engine.buildNode(index_node)
        else
            null;
        const gap = try engine.mathConstant(
            if (node.style == .display)
                .radical_display_style_vertical_gap
            else
                .radical_vertical_gap,
            node.style,
        );
        const rule_thickness = try engine.mathConstant(.radical_rule_thickness, node.style);
        const extra_ascender = try engine.mathConstant(.radical_extra_ascender, node.style);
        var radical_target = try radicand.dimensions.height.add(radicand.dimensions.depth);
        radical_target = try radical_target.add(gap);
        radical_target = try radical_target.add(rule_thickness);
        const radical = try engine.buildStretchy(node, '√', .vertical, radical_target);
        const rule: BuiltNode = .{
            .index = try engine.builder.addRule(.{
                .advance = radicand.dimensions.advance,
                .height = rule_thickness,
                .depth = .zero,
            }),
            .dimensions = .{
                .advance = radicand.dimensions.advance,
                .height = rule_thickness,
                .depth = .zero,
            },
        };
        const rule_vertical = try radicand.dimensions.height.add(gap);
        const shifted_rule = try engine.buildShifted(rule, .zero, rule_vertical);
        const body_children = [_]BuiltNode{ radicand, shifted_rule };
        var body_dimensions = overlayDimensions(&body_children);
        body_dimensions.advance = radicand.dimensions.advance;
        body_dimensions.height = try body_dimensions.height.add(extra_ascender);
        const body: BuiltNode = .{
            .index = try engine.builder.addVerticalList(
                &.{ radicand.index, shifted_rule.index },
                body_dimensions,
            ),
            .dimensions = body_dimensions,
        };
        const radical_vertical = try radical.dimensions.depth.sub(radicand.dimensions.depth);
        const shifted_radical = try engine.buildShifted(radical, .zero, radical_vertical);
        const radical_children = [_]BuiltNode{ shifted_radical, body };
        const radical_dimensions = try horizontalDimensions(&radical_children);
        const radical_body: BuiltNode = .{
            .index = try engine.builder.addHorizontalList(
                &.{ shifted_radical.index, body.index },
                radical_dimensions,
            ),
            .dimensions = radical_dimensions,
            .atom_class = .ordinary,
        };
        if (index == null) return radical_body;

        const degree = index.?;
        const total_height = try radical_dimensions.height.add(radical_dimensions.depth);
        const degree_bottom = try total_height.scale(
            engine.constants.radical_degree_bottom_raise_percent,
            100,
        );
        const shifted_degree = try engine.buildShifted(
            degree,
            .zero,
            try degree_bottom.add(degree.dimensions.depth),
        );
        const before = try engine.buildKern(
            try engine.mathConstant(.radical_kern_before_degree, node.style),
        );
        const after = try engine.buildKern(
            try engine.mathConstant(.radical_kern_after_degree, node.style),
        );
        const indexed_children = [_]BuiltNode{ before, shifted_degree, after, radical_body };
        const indexed_dimensions = try horizontalDimensions(&indexed_children);
        return .{
            .index = try engine.builder.addHorizontalList(
                &.{ before.index, shifted_degree.index, after.index, radical_body.index },
                indexed_dimensions,
            ),
            .dimensions = indexed_dimensions,
            .atom_class = .ordinary,
        };
    }

    const VerticalSide = enum { over, under };

    fn buildAccent(
        engine: *Engine,
        node: *const normalize.Node,
        accent: normalize.Accent,
    ) InternalError!BuiltNode {
        const body = try engine.buildNode(accent.body);
        const info = command_registry.lookupAccent(accent.kind);
        const scalar: u21 = switch (accent.kind) {
            .wide_hat => 0x0302,
            .wide_tilde => 0x0303,
            else => info.scalar,
        };
        const accent_box = if (info.wide)
            try engine.buildStretchy(node, scalar, .horizontal, body.dimensions.advance)
        else
            try engine.buildScalar(node, scalar, node.span);
        var horizontal = try centerOffset(body.dimensions.advance, accent_box.dimensions.advance);
        if (!info.wide) horizontal = try horizontal.add(body.italic_correction);
        var vertical = try body.dimensions.height.add(accent_box.dimensions.depth);
        vertical = maxUnit(vertical, try engine.mathConstant(.accent_base_height, node.style));
        const shifted_accent = try engine.buildShifted(accent_box, horizontal, vertical);
        const children = [_]BuiltNode{ body, shifted_accent };
        var dimensions = overlayDimensions(&children);
        dimensions.advance = maxUnit(body.dimensions.advance, accent_box.dimensions.advance);
        return .{
            .index = try engine.builder.addVerticalList(
                &.{ body.index, shifted_accent.index },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = .ordinary,
            .italic_correction = body.italic_correction,
        };
    }

    fn buildAnnotation(
        engine: *Engine,
        node: *const normalize.Node,
        annotation: normalize.Annotation,
        side: VerticalSide,
    ) InternalError!BuiltNode {
        const base = try engine.buildNode(annotation.base);
        const label = try engine.buildNode(annotation.annotation);
        const advance = maxUnit(base.dimensions.advance, label.dimensions.advance);
        const gap = try engine.mathConstant(
            if (side == .over) .stack_gap_min else .stack_gap_min,
            node.style,
        );
        const label_vertical = if (side == .over)
            try base.dimensions.height.add(try gap.add(label.dimensions.depth))
        else
            try (try base.dimensions.depth.add(try gap.add(label.dimensions.height))).negate();
        const shifted_base = try engine.buildShifted(
            base,
            try centerOffset(advance, base.dimensions.advance),
            .zero,
        );
        const shifted_label = try engine.buildShifted(
            label,
            try centerOffset(advance, label.dimensions.advance),
            label_vertical,
        );
        const children = [_]BuiltNode{ shifted_base, shifted_label };
        var dimensions = overlayDimensions(&children);
        dimensions.advance = advance;
        return .{
            .index = try engine.builder.addVerticalList(
                &.{ shifted_base.index, shifted_label.index },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = .ordinary,
        };
    }

    fn buildBar(
        engine: *Engine,
        node: *const normalize.Node,
        body_index: normalize.NodeIndex,
        side: VerticalSide,
    ) InternalError!BuiltNode {
        const body = try engine.buildNode(body_index);
        const thickness = try engine.mathConstant(
            if (side == .over) .overbar_rule_thickness else .underbar_rule_thickness,
            node.style,
        );
        const gap = try engine.mathConstant(
            if (side == .over) .overbar_vertical_gap else .underbar_vertical_gap,
            node.style,
        );
        const extra = try engine.mathConstant(
            if (side == .over) .overbar_extra_ascender else .underbar_extra_descender,
            node.style,
        );
        const rule: BuiltNode = .{
            .index = try engine.builder.addRule(.{
                .advance = body.dimensions.advance,
                .height = thickness,
                .depth = .zero,
            }),
            .dimensions = .{
                .advance = body.dimensions.advance,
                .height = thickness,
                .depth = .zero,
            },
        };
        const vertical = if (side == .over)
            try body.dimensions.height.add(try gap.add(extra))
        else
            try (try body.dimensions.depth.add(try gap.add(try thickness.add(extra)))).negate();
        const shifted_rule = try engine.buildShifted(rule, .zero, vertical);
        const children = [_]BuiltNode{ body, shifted_rule };
        var dimensions = overlayDimensions(&children);
        dimensions.advance = body.dimensions.advance;
        return .{
            .index = try engine.builder.addVerticalList(
                &.{ body.index, shifted_rule.index },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = .ordinary,
        };
    }

    fn buildBrace(
        engine: *Engine,
        node: *const normalize.Node,
        body_index: normalize.NodeIndex,
        side: VerticalSide,
    ) InternalError!BuiltNode {
        const body = try engine.buildNode(body_index);
        const brace_scalar: u21 = if (side == .over) 0x23de else 0x23df;
        const brace = try engine.buildStretchy(
            node,
            brace_scalar,
            .horizontal,
            body.dimensions.advance,
        );
        const gap = try engine.mathConstant(
            if (side == .over) .stretch_stack_gap_above_min else .stretch_stack_gap_below_min,
            node.style,
        );
        const vertical = if (side == .over)
            try body.dimensions.height.add(try gap.add(brace.dimensions.depth))
        else
            try (try body.dimensions.depth.add(try gap.add(brace.dimensions.height))).negate();
        const shifted_brace = try engine.buildShifted(
            brace,
            try centerOffset(body.dimensions.advance, brace.dimensions.advance),
            vertical,
        );
        const children = [_]BuiltNode{ body, shifted_brace };
        var dimensions = overlayDimensions(&children);
        dimensions.advance = maxUnit(body.dimensions.advance, brace.dimensions.advance);
        return .{
            .index = try engine.builder.addVerticalList(
                &.{ body.index, shifted_brace.index },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = .ordinary,
        };
    }

    fn buildFence(
        engine: *Engine,
        node: *const normalize.Node,
        fence: normalize.Fence,
    ) InternalError!BuiltNode {
        const body = try engine.buildNode(fence.body);
        var target = try body.dimensions.height.add(body.dimensions.depth);
        target = maxUnit(target, try engine.scaleUnit(
            engine.constants.delimited_sub_formula_min_height,
            node.style,
        ));
        var children: [3]BuiltNode = undefined;
        var count: usize = 0;
        if (fenceScalar(fence.left)) |scalar| {
            children[count] = try engine.buildStretchy(node, scalar, .vertical, target);
            count += 1;
        }
        children[count] = body;
        count += 1;
        if (fenceScalar(fence.right)) |scalar| {
            children[count] = try engine.buildStretchy(node, scalar, .vertical, target);
            count += 1;
        }
        const dimensions = try horizontalDimensions(children[0..count]);
        var indices: [3]boxes.NodeIndex = undefined;
        for (children[0..count], 0..) |child, index| indices[index] = child.index;
        return .{
            .index = try engine.builder.addHorizontalList(indices[0..count], dimensions),
            .dimensions = dimensions,
            .atom_class = .inner,
        };
    }

    fn buildArray(
        engine: *Engine,
        node: *const normalize.Node,
        array: normalize.Array,
    ) InternalError!BuiltNode {
        const table_node = engine.normalized.node(array.table) orelse
            return engine.fail(.invalid_document, node.span, null);
        const table = switch (table_node.data) {
            .table => |value| value,
            else => return engine.fail(.invalid_document, node.span, null),
        };
        return engine.buildTable(table_node, table, array.columns);
    }

    fn buildTable(
        engine: *Engine,
        node: *const normalize.Node,
        table: normalize.Table,
        array_columns: ?normalize.ChildRange,
    ) InternalError!BuiltNode {
        const row_indices = engine.normalized.children(table.rows) orelse
            return engine.fail(.invalid_document, node.span, null);
        if (row_indices.len == 0) return engine.buildKern(.zero);

        var cells: ArrayList(BuiltNode) = .empty;
        defer cells.deinit(engine.builder.allocator);
        var row_starts: ArrayList(usize) = .empty;
        defer row_starts.deinit(engine.builder.allocator);
        var row_lengths: ArrayList(usize) = .empty;
        defer row_lengths.deinit(engine.builder.allocator);
        var column_widths: ArrayList(unit.MathUnit) = .empty;
        defer column_widths.deinit(engine.builder.allocator);
        var row_heights: ArrayList(unit.MathUnit) = .empty;
        defer row_heights.deinit(engine.builder.allocator);
        var row_depths: ArrayList(unit.MathUnit) = .empty;
        defer row_depths.deinit(engine.builder.allocator);

        const use_display_strut = switch (table.kind) {
            .aligned, .aligned_at, .split, .gathered, .multline => true,
            else => false,
        };
        const minimum_row_height = if (use_display_strut)
            try engine.scaleUnit(
                try unit.MathUnit.fromRatio(17, unit.MathUnit.per_em, 20),
                node.style,
            )
        else
            unit.MathUnit.zero;
        const minimum_row_depth = if (use_display_strut)
            try engine.scaleUnit(
                try unit.MathUnit.fromRatio(7, unit.MathUnit.per_em, 20),
                node.style,
            )
        else
            unit.MathUnit.zero;

        for (row_indices) |row_index| {
            const row_node = engine.normalized.node(row_index) orelse
                return engine.fail(.invalid_document, node.span, null);
            const row = switch (row_node.data) {
                .table_row => |value| value,
                else => return engine.fail(.invalid_document, row_node.span, null),
            };
            const normalized_cells = engine.normalized.children(row.cells) orelse
                return engine.fail(.invalid_document, row_node.span, null);
            try row_starts.append(engine.builder.allocator, cells.items.len);
            try row_lengths.append(engine.builder.allocator, normalized_cells.len);
            while (column_widths.items.len < normalized_cells.len)
                try column_widths.append(engine.builder.allocator, .zero);
            var height = unit.MathUnit.zero;
            var depth = unit.MathUnit.zero;
            for (normalized_cells, 0..) |cell_index, column| {
                const cell = try engine.buildNode(cell_index);
                try cells.append(engine.builder.allocator, cell);
                column_widths.items[column] = maxUnit(
                    column_widths.items[column],
                    cell.dimensions.advance,
                );
                height = maxUnit(height, cell.dimensions.height);
                depth = maxUnit(depth, cell.dimensions.depth);
            }
            height = maxUnit(height, minimum_row_height);
            depth = maxUnit(depth, minimum_row_depth);
            try row_heights.append(engine.builder.allocator, height);
            try row_depths.append(engine.builder.allocator, depth);
        }

        const columns = if (array_columns) |range|
            engine.normalized.children(range) orelse
                return engine.fail(.invalid_document, node.span, null)
        else
            null;
        if (columns) |values| if (values.len != column_widths.items.len)
            return engine.fail(.invalid_document, node.span, null);

        const half_em = try engine.scaleUnit(
            try unit.MathUnit.fromRatio(1, unit.MathUnit.per_em, 2),
            node.style,
        );
        const leading = try engine.mathConstant(.math_leading, node.style);
        const separator_thickness = try engine.mathConstant(.fraction_rule_thickness, node.style);
        const first_column: usize = if (engine.normalized.hasEmptyLeadingAlignmentColumn(table)) 1 else 0;
        var built_rows: ArrayList(BuiltNode) = .empty;
        defer built_rows.deinit(engine.builder.allocator);
        for (row_indices, 0..) |_, row_number| {
            var children: ArrayList(BuiltNode) = .empty;
            defer children.deinit(engine.builder.allocator);
            const start = row_starts.items[row_number];
            const len = row_lengths.items[row_number];
            for (cells.items[start + first_column .. start + len], first_column..) |cell, column| {
                if (column != first_column) {
                    try children.append(engine.builder.allocator, try engine.buildKern(half_em));
                    if (columns) |values| {
                        const metadata = engine.normalized.node(values[column - 1]) orelse
                            return engine.fail(.invalid_document, node.span, null);
                        const alignment = switch (metadata.data) {
                            .column_alignment => |value| value,
                            else => return engine.fail(.invalid_document, metadata.span, null),
                        };
                        if (alignment.hasSeparator()) {
                            const rule_dimensions: boxes.Dimensions = .{
                                .advance = separator_thickness,
                                .height = row_heights.items[row_number],
                                .depth = row_depths.items[row_number],
                            };
                            try children.append(engine.builder.allocator, .{
                                .index = try engine.builder.addRule(rule_dimensions),
                                .dimensions = rule_dimensions,
                            });
                            try children.append(engine.builder.allocator, try engine.buildKern(half_em));
                        }
                    }
                }
                const alignment = try engine.tableAlignment(
                    node,
                    table.kind,
                    columns,
                    column,
                    row_number,
                    row_indices.len,
                );
                const horizontal = switch (alignment) {
                    .left => unit.MathUnit.zero,
                    .center => try centerOffset(column_widths.items[column], cell.dimensions.advance),
                    .right => try column_widths.items[column].sub(cell.dimensions.advance),
                    else => unreachable,
                };
                const aligned = try engine.buildShifted(cell, horizontal, .zero);
                var padded_dimensions = aligned.dimensions;
                padded_dimensions.advance = column_widths.items[column];
                const padded: BuiltNode = .{
                    .index = try engine.builder.addHorizontalList(&.{aligned.index}, padded_dimensions),
                    .dimensions = padded_dimensions,
                };
                try children.append(engine.builder.allocator, padded);
                if (column + 1 != len)
                    try children.append(engine.builder.allocator, try engine.buildKern(half_em));
            }
            var dimensions = try horizontalDimensions(children.items);
            dimensions.height = maxUnit(dimensions.height, row_heights.items[row_number]);
            dimensions.depth = maxUnit(dimensions.depth, row_depths.items[row_number]);
            var indices: ArrayList(boxes.NodeIndex) = .empty;
            defer indices.deinit(engine.builder.allocator);
            for (children.items) |child| try indices.append(engine.builder.allocator, child.index);
            try built_rows.append(engine.builder.allocator, .{
                .index = try engine.builder.addHorizontalList(indices.items, dimensions),
                .dimensions = dimensions,
            });
        }

        var total = unit.MathUnit.zero;
        for (built_rows.items, 0..) |row, index| {
            total = try total.add(try row.dimensions.height.add(row.dimensions.depth));
            if (index + 1 != built_rows.items.len) total = try total.add(leading);
        }
        const axis_height = try engine.mathConstant(.axis_height, node.style);
        var table_height = try total.scale(1, 2);
        table_height = try table_height.add(axis_height);
        const table_depth = maxUnit(try total.sub(table_height), .zero);
        var positioned: ArrayList(BuiltNode) = .empty;
        defer positioned.deinit(engine.builder.allocator);
        var consumed = unit.MathUnit.zero;
        var table_advance = unit.MathUnit.zero;
        for (built_rows.items, 0..) |row, index| {
            var vertical = try table_height.sub(consumed);
            vertical = try vertical.sub(row.dimensions.height);
            const horizontal = try centerOffset(
                tableAdvance(built_rows.items),
                row.dimensions.advance,
            );
            const shifted = try engine.buildShifted(row, horizontal, vertical);
            try positioned.append(engine.builder.allocator, shifted);
            table_advance = maxUnit(table_advance, shifted.dimensions.advance);
            consumed = try consumed.add(try row.dimensions.height.add(row.dimensions.depth));
            if (index + 1 != built_rows.items.len) consumed = try consumed.add(leading);
        }
        var positioned_indices: ArrayList(boxes.NodeIndex) = .empty;
        defer positioned_indices.deinit(engine.builder.allocator);
        for (positioned.items) |row| try positioned_indices.append(engine.builder.allocator, row.index);
        const core_dimensions: boxes.Dimensions = .{
            .advance = table_advance,
            .height = table_height,
            .depth = table_depth,
        };
        const core: BuiltNode = .{
            .index = try engine.builder.addVerticalList(positioned_indices.items, core_dimensions),
            .dimensions = core_dimensions,
            .atom_class = .inner,
        };
        return engine.wrapTableDelimiters(node, table.kind, core);
    }

    fn tableAlignment(
        engine: *Engine,
        node: *const normalize.Node,
        kind: ast.TableKind,
        columns: ?[]const normalize.NodeIndex,
        column: usize,
        row: usize,
        row_count: usize,
    ) InternalError!ast.ColumnAlignment {
        return switch (kind) {
            .aligned, .aligned_at, .split => if (column % 2 == 0) .right else .left,
            .multline => if (row_count == 1)
                .center
            else if (row == 0)
                .left
            else if (row + 1 == row_count)
                .right
            else
                .center,
            .array => if (columns) |values| metadata: {
                const metadata_node = engine.normalized.node(values[column]) orelse
                    return engine.fail(.invalid_document, node.span, null);
                break :metadata switch (metadata_node.data) {
                    .column_alignment => |value| value.withoutSeparator(),
                    else => return engine.fail(.invalid_document, metadata_node.span, null),
                };
            } else return engine.fail(.invalid_document, node.span, null),
            .cases => if (column == 0) .left else .left,
            else => .center,
        };
    }

    fn wrapTableDelimiters(
        engine: *Engine,
        node: *const normalize.Node,
        kind: ast.TableKind,
        core: BuiltNode,
    ) InternalError!BuiltNode {
        const delimiters: struct { left: ?u21, right: ?u21 } = switch (kind) {
            .parenthesized_matrix => .{ .left = '(', .right = ')' },
            .bracketed_matrix => .{ .left = '[', .right = ']' },
            .braced_matrix => .{ .left = '{', .right = '}' },
            .determinant => .{ .left = '|', .right = '|' },
            .double_determinant => .{ .left = 0x2016, .right = 0x2016 },
            .cases => .{ .left = '{', .right = null },
            else => return core,
        };
        const target = try core.dimensions.height.add(core.dimensions.depth);
        var children: [3]BuiltNode = undefined;
        var count: usize = 0;
        if (delimiters.left) |scalar| {
            children[count] = try engine.buildStretchy(node, scalar, .vertical, target);
            count += 1;
        }
        children[count] = core;
        count += 1;
        if (delimiters.right) |scalar| {
            children[count] = try engine.buildStretchy(node, scalar, .vertical, target);
            count += 1;
        }
        const dimensions = try horizontalDimensions(children[0..count]);
        var indices: [3]boxes.NodeIndex = undefined;
        for (children[0..count], 0..) |child, index| indices[index] = child.index;
        return .{
            .index = try engine.builder.addHorizontalList(indices[0..count], dimensions),
            .dimensions = dimensions,
            .atom_class = .inner,
        };
    }

    fn buildStretchy(
        engine: *Engine,
        node: *const normalize.Node,
        scalar: u21,
        axis: metrics_module.Axis,
        target: unit.MathUnit,
    ) InternalError!BuiltNode {
        const construction = (try engine.metrics.construction(scalar, axis)) orelse
            return engine.buildFixedDelimiter(node, scalar);
        var largest: ?metrics_module.Variant = null;
        for (0..construction.variants.len) |index| {
            const candidate = (try construction.variant(index)).?;
            largest = candidate;
            if ((try engine.scaleUnit(candidate.size, node.style)).raw >= target.raw) {
                return engine.buildVariantDelimiter(node, scalar, axis, candidate.glyph, false);
            }
        }
        if (construction.parts.len == 0) {
            if (largest) |candidate|
                return engine.buildVariantDelimiter(node, scalar, axis, candidate.glyph, false);
            return engine.buildFixedDelimiter(node, scalar);
        }

        var fixed_size = unit.MathUnit.zero;
        var extender_size = unit.MathUnit.zero;
        var extender_count: usize = 0;
        for (0..construction.parts.len) |index| {
            const part = (try construction.part(index)).?;
            const size = try engine.scaleUnit(part.full_advance, node.style);
            if (part.extender) {
                extender_size = try extender_size.add(size);
                extender_count += 1;
            } else fixed_size = try fixed_size.add(size);
        }
        var repetitions: usize = 1;
        if (extender_size.raw > 0 and target.raw > fixed_size.raw) {
            const missing: i64 = @as(i64, target.raw) - fixed_size.raw;
            repetitions = @intCast(@max(@as(i64, 1), @divTrunc(missing + extender_size.raw - 1, extender_size.raw)));
        }
        const part_count = construction.parts.len - extender_count + extender_count * repetitions;
        if (part_count > engine.builder.limits.max_delimiter_parts)
            return error.DelimiterPartLimitExceeded;
        var parts: ArrayList(BuiltNode) = .empty;
        defer parts.deinit(engine.builder.allocator);
        for (0..construction.parts.len) |index| {
            const part = (try construction.part(index)).?;
            const copies = if (part.extender) repetitions else 1;
            for (0..copies) |_| {
                const scaled = try engine.scaleGlyph(part.glyph, node.style);
                try parts.append(
                    engine.builder.allocator,
                    try engine.buildGlyphMetrics(scaled, node.style),
                );
            }
        }
        var dimensions: boxes.Dimensions = .zero;
        var indices: ArrayList(boxes.NodeIndex) = .empty;
        defer indices.deinit(engine.builder.allocator);
        for (parts.items) |part| {
            try indices.append(engine.builder.allocator, part.index);
            if (axis == .horizontal) {
                dimensions.advance = try dimensions.advance.add(part.dimensions.advance);
                dimensions.height = maxUnit(dimensions.height, part.dimensions.height);
                dimensions.depth = maxUnit(dimensions.depth, part.dimensions.depth);
            } else {
                dimensions.advance = maxUnit(dimensions.advance, part.dimensions.advance);
            }
        }
        if (axis == .vertical) {
            const axis_height = try engine.mathConstant(.axis_height, node.style);
            dimensions.height = try target.scale(1, 2);
            dimensions.height = try dimensions.height.add(axis_height);
            dimensions.depth = maxUnit(try target.sub(dimensions.height), .zero);
        }
        return .{
            .index = try engine.builder.addDelimiter(
                if (axis == .vertical) .vertical else .horizontal,
                scalar,
                indices.items,
                true,
                dimensions,
            ),
            .dimensions = dimensions,
        };
    }

    fn buildVariantDelimiter(
        engine: *Engine,
        node: *const normalize.Node,
        scalar: u21,
        axis: metrics_module.Axis,
        glyph: metrics_module.GlyphMetrics,
        assembled: bool,
    ) InternalError!BuiltNode {
        const scaled = try engine.scaleGlyph(glyph, node.style);
        const part = try engine.buildGlyphMetrics(scaled, node.style);
        return .{
            .index = try engine.builder.addDelimiter(
                if (axis == .vertical) .vertical else .horizontal,
                scalar,
                &.{part.index},
                assembled,
                part.dimensions,
            ),
            .dimensions = part.dimensions,
        };
    }

    fn buildGlyphMetrics(
        engine: *Engine,
        glyph: metrics_module.GlyphMetrics,
        style: normalize.Style,
    ) InternalError!BuiltNode {
        const dimensions: boxes.Dimensions = .{
            .advance = glyph.advance,
            .height = glyph.height,
            .depth = glyph.depth,
        };
        return .{
            .index = try engine.builder.addGlyphRun(
                &.{try engine.boxGlyph(glyph, style)},
                dimensions,
            ),
            .dimensions = dimensions,
            .italic_correction = glyph.italic_correction,
        };
    }

    fn buildFixedDelimiter(
        engine: *Engine,
        node: *const normalize.Node,
        scalar: u21,
    ) InternalError!BuiltNode {
        const glyph = try engine.buildScalar(node, scalar, node.span);
        return .{
            .index = try engine.builder.addDelimiter(
                .vertical,
                scalar,
                &.{glyph.index},
                false,
                glyph.dimensions,
            ),
            .dimensions = glyph.dimensions,
        };
    }

    fn buildShifted(
        engine: *Engine,
        body: BuiltNode,
        horizontal: unit.MathUnit,
        vertical: unit.MathUnit,
    ) InternalError!BuiltNode {
        const dimensions = try shiftedDimensions(body.dimensions, horizontal, vertical);
        return .{
            .index = try engine.builder.addShifted(
                body.index,
                horizontal,
                vertical,
                dimensions,
            ),
            .dimensions = dimensions,
        };
    }

    fn mathConstant(
        engine: *Engine,
        name: metrics_module.Constant,
        style: normalize.Style,
    ) InternalError!unit.MathUnit {
        return engine.scaleUnit(engine.constants.get(name), style);
    }

    fn buildText(
        engine: *Engine,
        node: *const normalize.Node,
        span: diagnostic.Span,
    ) InternalError!BuiltNode {
        const body = try engine.buildUprightSourceAtom(node, span, .ordinary, false);
        return engine.wrapStyleScope(body, .text);
    }

    fn buildAlphabet(
        engine: *Engine,
        node: *const normalize.Node,
        alphabet: normalize.Alphabet,
    ) InternalError!BuiltNode {
        const previous = engine.alphabet;
        engine.alphabet = alphabet.kind;
        defer engine.alphabet = previous;
        const body = try engine.buildNode(alphabet.body);
        _ = node;
        return engine.wrapStyleScope(body, .{ .alphabet = alphabet.kind });
    }

    fn buildMathStyle(
        engine: *Engine,
        node: *const normalize.Node,
        styled: normalize.Styled,
    ) InternalError!BuiltNode {
        const body = try engine.buildNode(styled.body);
        _ = node;
        return engine.wrapStyleScope(body, .{ .math_style = styled.kind });
    }

    fn buildMathSize(
        engine: *Engine,
        node: *const normalize.Node,
        sized: normalize.Sized,
    ) InternalError!BuiltNode {
        const previous = engine.size_percent;
        engine.size_percent = sizePercent(sized.kind);
        defer engine.size_percent = previous;
        const body = try engine.buildNode(sized.body);
        _ = node;
        return engine.wrapStyleScope(body, .{ .math_size = sized.kind });
    }

    fn buildMathColor(
        engine: *Engine,
        node: *const normalize.Node,
        colored: normalize.Colored,
    ) InternalError!BuiltNode {
        const body = try engine.buildNode(colored.body);
        _ = node;
        return engine.wrapStyleScope(body, .{ .color = colored.kind });
    }

    fn wrapStyleScope(
        engine: *Engine,
        body: BuiltNode,
        kind: boxes.StyleScope.Kind,
    ) InternalError!BuiltNode {
        return .{
            .index = try engine.builder.addStyleScope(body.index, kind),
            .dimensions = body.dimensions,
            .atom_class = body.atom_class,
            .italic_correction = body.italic_correction,
        };
    }

    fn buildParenthesizedModulo(
        engine: *Engine,
        node: *const normalize.Node,
        body_index: normalize.NodeIndex,
    ) InternalError!BuiltNode {
        const left = try engine.buildFixedDelimiter(node, '(');
        const name = try engine.buildBytesAtom(node, "mod", node.span, .operator, false);
        const gap = try engine.buildKern(try engine.scaleUnit(
            try unit.MathUnit.fromRatio(1, unit.MathUnit.per_em, 3),
            node.style,
        ));
        const body = try engine.buildNode(body_index);
        const right = try engine.buildFixedDelimiter(node, ')');
        const children = [_]BuiltNode{ left, name, gap, body, right };
        const dimensions = try horizontalDimensions(&children);
        return .{
            .index = try engine.builder.addHorizontalList(
                &.{ left.index, name.index, gap.index, body.index, right.index },
                dimensions,
            ),
            .dimensions = dimensions,
            .atom_class = .inner,
        };
    }

    fn buildSourceRun(
        engine: *Engine,
        node: *const normalize.Node,
        span: diagnostic.Span,
        apply_alphabet: bool,
    ) InternalError!BuiltNode {
        const bytes = engine.sourceSlice(span) orelse
            return engine.fail(.invalid_source_span, node.span, null);
        return engine.buildBytes(node, bytes, span, apply_alphabet);
    }

    fn buildSourceAtom(
        engine: *Engine,
        node: *const normalize.Node,
        span: diagnostic.Span,
        atom_class: atom_spacing.AtomClass,
        apply_alphabet: bool,
    ) InternalError!BuiltNode {
        var built = try engine.buildSourceRun(node, span, apply_alphabet);
        built.atom_class = atom_class;
        return built;
    }

    fn buildUprightSourceAtom(
        engine: *Engine,
        node: *const normalize.Node,
        span: diagnostic.Span,
        atom_class: atom_spacing.AtomClass,
        apply_alphabet: bool,
    ) InternalError!BuiltNode {
        var built = try engine.buildSourceAtom(node, span, atom_class, apply_alphabet);
        built.italic_correction = .zero;
        return built;
    }

    fn buildClassifiedSourceAtom(
        engine: *Engine,
        node: *const normalize.Node,
        span: diagnostic.Span,
        comptime classify: fn ([]const u8) atom_spacing.AtomClass,
    ) InternalError!BuiltNode {
        const bytes = engine.sourceSlice(span) orelse
            return engine.fail(.invalid_source_span, node.span, null);
        var built = try engine.buildBytesAtom(node, bytes, span, classify(bytes), false);
        built.italic_correction = .zero;
        return built;
    }

    fn buildBytes(
        engine: *Engine,
        node: *const normalize.Node,
        bytes: []const u8,
        source_span: diagnostic.Span,
        apply_alphabet: bool,
    ) InternalError!BuiltNode {
        if (!std.unicode.utf8ValidateSlice(bytes))
            return engine.fail(.invalid_utf8, source_span, null);
        if (bytes.len == 0) return engine.buildKern(.zero);

        var glyphs: ArrayList(boxes.Glyph) = .empty;
        defer glyphs.deinit(engine.builder.allocator);
        var dimensions: boxes.Dimensions = .zero;
        var italic_correction: unit.MathUnit = .zero;
        var byte_offset: u32 = 0;
        var iterator = std.unicode.Utf8View.initUnchecked(bytes).iterator();
        while (iterator.nextCodepointSlice()) |codepoint| {
            const source_scalar = std.unicode.utf8Decode(codepoint) catch
                return engine.fail(.invalid_utf8, source_span, null);
            const scalar = if (apply_alphabet)
                engine.mapAlphabetScalar(source_scalar)
            else
                source_scalar;
            const scalar_span = engine.scalarSpan(source_span, byte_offset, codepoint.len) orelse
                return engine.fail(.invalid_source_span, source_span, null);
            const glyph_metrics = (try engine.metrics.glyph(scalar)) orelse
                return engine.fail(.missing_glyph, scalar_span, scalar);
            const scaled = try engine.scaleGlyph(glyph_metrics, node.style);
            try glyphs.append(engine.builder.allocator, try engine.boxGlyph(scaled, node.style));
            dimensions.advance = try dimensions.advance.add(scaled.advance);
            dimensions.height = unit.MathUnit.max(dimensions.height, scaled.height);
            dimensions.depth = unit.MathUnit.max(dimensions.depth, scaled.depth);
            italic_correction = scaled.italic_correction;
            byte_offset = std.math.add(u32, byte_offset, @intCast(codepoint.len)) catch
                return engine.fail(.invalid_source_span, source_span, null);
        }
        return .{
            .index = try engine.builder.addGlyphRun(glyphs.items, dimensions),
            .dimensions = dimensions,
            .italic_correction = italic_correction,
        };
    }

    fn buildBytesAtom(
        engine: *Engine,
        node: *const normalize.Node,
        bytes: []const u8,
        source_span: diagnostic.Span,
        atom_class: atom_spacing.AtomClass,
        apply_alphabet: bool,
    ) InternalError!BuiltNode {
        var built = try engine.buildBytes(node, bytes, source_span, apply_alphabet);
        built.atom_class = atom_class;
        built.italic_correction = .zero;
        return built;
    }

    fn buildScalar(
        engine: *Engine,
        node: *const normalize.Node,
        scalar: u21,
        span: diagnostic.Span,
    ) InternalError!BuiltNode {
        const glyph_metrics = (try engine.metrics.glyph(scalar)) orelse
            return engine.fail(.missing_glyph, span, scalar);
        const scaled = try engine.scaleGlyph(glyph_metrics, node.style);
        return .{
            .index = try engine.builder.addGlyphRun(
                &.{try engine.boxGlyph(scaled, node.style)},
                .{
                    .advance = scaled.advance,
                    .height = scaled.height,
                    .depth = scaled.depth,
                },
            ),
            .dimensions = .{
                .advance = scaled.advance,
                .height = scaled.height,
                .depth = scaled.depth,
            },
            .italic_correction = scaled.italic_correction,
        };
    }

    fn buildSpacing(
        engine: *Engine,
        node: *const normalize.Node,
        spacing: command_registry.Spacing,
    ) InternalError!BuiltNode {
        const unscaled = try unit.MathUnit.fromRatio(spacing.units(), unit.MathUnit.per_em, 18);
        const amount = try engine.scaleUnit(unscaled, node.style);
        return engine.buildKern(amount);
    }

    fn buildAutomaticSpacing(
        engine: *Engine,
        style: normalize.Style,
        automatic: atom_spacing.Space,
    ) InternalError!BuiltNode {
        const unscaled = try unit.MathUnit.fromRatio(automatic.units(), unit.MathUnit.per_em, 18);
        return engine.buildKern(try engine.scaleUnit(unscaled, style));
    }

    fn buildKern(engine: *Engine, amount: unit.MathUnit) InternalError!BuiltNode {
        return .{
            .index = try engine.builder.addKern(amount),
            .dimensions = .{
                .advance = amount,
                .height = .zero,
                .depth = .zero,
            },
        };
    }

    fn scaleGlyph(
        engine: *Engine,
        glyph: metrics_module.GlyphMetrics,
        style: normalize.Style,
    ) InternalError!metrics_module.GlyphMetrics {
        return .{
            .scalar = glyph.scalar,
            .glyph_id = glyph.glyph_id,
            .requires_exact_glyph = glyph.requires_exact_glyph,
            .advance = try engine.scaleUnit(glyph.advance, style),
            .height = try engine.scaleUnit(glyph.height, style),
            .depth = try engine.scaleUnit(glyph.depth, style),
            .italic_correction = try engine.scaleUnit(glyph.italic_correction, style),
            .skew = try engine.scaleUnit(glyph.skew, style),
        };
    }

    fn boxGlyph(
        engine: *Engine,
        glyph: metrics_module.GlyphMetrics,
        style: normalize.Style,
    ) InternalError!boxes.Glyph {
        var result = boxes.Glyph.fromMetrics(glyph);
        result.font_size = try engine.scaleUnit(.one_em, style);
        return result;
    }

    fn scaleUnit(
        engine: *Engine,
        value: unit.MathUnit,
        style: normalize.Style,
    ) InternalError!unit.MathUnit {
        const percent = stylePercent(engine.constants, style);
        return (try value.scale(percent, 100)).scale(engine.size_percent, 100);
    }

    fn mapAlphabetScalar(engine: *Engine, scalar: u21) u21 {
        return if (engine.alphabet) |alphabet|
            math_alphabet.mapScalar(alphabet, scalar)
        else
            scalar;
    }

    fn sourceSlice(engine: *Engine, span: diagnostic.Span) ?[]const u8 {
        const start: usize = @intCast(span.start);
        const end: usize = @intCast(span.end);
        if (start > end or end > engine.source.len) return null;
        return engine.source[start..end];
    }

    fn scalarSpan(
        engine: *Engine,
        source_span: diagnostic.Span,
        byte_offset: u32,
        byte_len: usize,
    ) ?diagnostic.Span {
        _ = engine;
        const start = std.math.add(u32, source_span.start, byte_offset) catch return null;
        const end = std.math.add(u32, start, std.math.cast(u32, byte_len) orelse return null) catch return null;
        if (end > source_span.end) return null;
        return .{ .start = start, .end = end };
    }

    fn fail(
        engine: *Engine,
        code: FailureCode,
        span: diagnostic.Span,
        scalar: ?u21,
    ) error{LayoutFailure} {
        engine.failure = .{ .code = code, .span = span, .scalar = scalar };
        return error.LayoutFailure;
    }
};

fn maxUnit(left: unit.MathUnit, right: unit.MathUnit) unit.MathUnit {
    return unit.MathUnit.max(left, right);
}

fn absoluteUnit(value: unit.MathUnit) unit.Error!unit.MathUnit {
    return if (value.raw < 0) value.negate() else value;
}

fn centerOffset(
    container_advance: unit.MathUnit,
    body_advance: unit.MathUnit,
) unit.Error!unit.MathUnit {
    return (try container_advance.sub(body_advance)).scale(1, 2);
}

fn shiftedDimensions(
    body: boxes.Dimensions,
    horizontal: unit.MathUnit,
    vertical: unit.MathUnit,
) unit.Error!boxes.Dimensions {
    const top = try body.height.add(vertical);
    const bottom = try vertical.sub(body.depth);
    return .{
        .advance = try body.advance.add(maxUnit(horizontal, .zero)),
        .height = maxUnit(top, .zero),
        .depth = maxUnit(try bottom.negate(), .zero),
    };
}

fn overlayDimensions(children: []const BuiltNode) boxes.Dimensions {
    var dimensions: boxes.Dimensions = .zero;
    for (children) |child| {
        dimensions.advance = maxUnit(dimensions.advance, child.dimensions.advance);
        dimensions.height = maxUnit(dimensions.height, child.dimensions.height);
        dimensions.depth = maxUnit(dimensions.depth, child.dimensions.depth);
    }
    return dimensions;
}

fn horizontalDimensions(children: []const BuiltNode) unit.Error!boxes.Dimensions {
    var dimensions: boxes.Dimensions = .zero;
    for (children) |child| {
        dimensions.advance = try dimensions.advance.add(child.dimensions.advance);
        dimensions.height = maxUnit(dimensions.height, child.dimensions.height);
        dimensions.depth = maxUnit(dimensions.depth, child.dimensions.depth);
    }
    return dimensions;
}

fn tableAdvance(rows: []const BuiltNode) unit.MathUnit {
    var advance = unit.MathUnit.zero;
    for (rows) |row| advance = maxUnit(advance, row.dimensions.advance);
    return advance;
}

fn fractionLayoutStyle(
    kind: command_registry.FractionKind,
    inherited: normalize.Style,
) normalize.Style {
    return switch (kind) {
        .display => .display,
        .text => .text,
        .standard, .binomial => inherited,
    };
}

fn stylePercent(constants: metrics_module.MathConstants, style: normalize.Style) i32 {
    return switch (style) {
        .display, .text => 100,
        .script => constants.script_percent_scale_down,
        .script_script => constants.script_script_percent_scale_down,
    };
}

fn sizePercent(size: command_registry.MathSize) i32 {
    return switch (size) {
        .tiny => 50,
        .script => 70,
        .footnote => 80,
        .small => 85,
        .normal => 100,
        .large => 120,
        .large_2 => 144,
        .large_3 => 173,
        .huge => 207,
        .huge_2 => 249,
    };
}

fn isTightStyle(style: normalize.Style) bool {
    return switch (style) {
        .display, .text => false,
        .script, .script_script => true,
    };
}

fn appendBuilt(
    engine: *Engine,
    child_indices: *ArrayList(boxes.NodeIndex),
    dimensions: *boxes.Dimensions,
    built: BuiltNode,
) InternalError!void {
    try child_indices.append(engine.builder.allocator, built.index);
    dimensions.advance = try dimensions.advance.add(built.dimensions.advance);
    dimensions.height = unit.MathUnit.max(dimensions.height, built.dimensions.height);
    dimensions.depth = unit.MathUnit.max(dimensions.depth, built.dimensions.depth);
}

fn symbolAtomClass(atom_class: command_registry.AtomClass) atom_spacing.AtomClass {
    return switch (atom_class) {
        .ordinary => .ordinary,
        .binary => .binary,
        .relation => .relation,
        .large_operator => .operator,
    };
}

fn fenceScalar(delimiter: @import("../ast.zig").FenceDelimiter) ?u21 {
    return switch (delimiter) {
        .left_parenthesis => '(',
        .right_parenthesis => ')',
        .left_bracket => '[',
        .right_bracket => ']',
        .left_brace => '{',
        .right_brace => '}',
        .vertical_bar => '|',
        .left_angle => 0x27e8,
        .right_angle => 0x27e9,
        .left_floor => 0x230a,
        .right_floor => 0x230b,
        .left_ceiling => 0x2308,
        .right_ceiling => 0x2309,
        .double_vertical => 0x2016,
        .invisible => null,
    };
}

fn classifyOperator(bytes: []const u8) atom_spacing.AtomClass {
    if (bytes.len != 1) return .ordinary;
    return switch (bytes[0]) {
        '+', '-', '*' => .binary,
        '=', '<', '>', '|' => .relation,
        else => .ordinary,
    };
}

fn classifyPunctuation(bytes: []const u8) atom_spacing.AtomClass {
    if (bytes.len != 1) return .ordinary;
    return switch (bytes[0]) {
        '(' => .opening,
        ')', '!', '?' => .closing,
        ',', ';' => .punctuation,
        ':' => .relation,
        else => .ordinary,
    };
}

pub fn layoutAlloc(
    allocator: Allocator,
    source: []const u8,
    normalized: *const normalize.Document,
    metric_set: metrics_module.MetricSet,
    limits: boxes.Limits,
    boundary_span: diagnostic.Span,
) Error!Result {
    const constants = try metric_set.constants();
    var builder = try boxes.Builder.init(allocator, limits);
    defer builder.deinit();
    var engine: Engine = .{
        .source = source,
        .normalized = normalized,
        .metrics = metric_set,
        .constants = constants,
        .builder = &builder,
    };
    _ = normalized.node(normalized.root()) orelse return .{ .failure = .{
        .code = .invalid_document,
        .span = .point(0),
    } };
    const visual_root = engine.buildNode(normalized.root()) catch |err| switch (err) {
        error.LayoutFailure => return .{ .failure = engine.failure.? },
        else => |other| return other,
    };
    const boundary = try builder.addAccessibilityBoundary(visual_root.index, boundary_span);
    return .{ .tree = try builder.finish(boundary) };
}

test "layout failure codes and style scales are stable" {
    try std.testing.expectEqual(@as(u8, 1), @backingInt(FailureCode.missing_glyph));
    try std.testing.expectEqual(@as(u8, 5), @backingInt(FailureCode.invalid_document));
    const constants = try metrics_module.stix_two_math.constants();
    try std.testing.expectEqual(@as(i32, 100), stylePercent(constants, .text));
    try std.testing.expectEqual(@as(i32, 70), stylePercent(constants, .script));
    try std.testing.expectEqual(@as(i32, 55), stylePercent(constants, .script_script));
    try std.testing.expectEqual(
        unit.MathUnit.fromRaw(45_875),
        try unit.MathUnit.one_em.scale(stylePercent(constants, .script), 100),
    );
}

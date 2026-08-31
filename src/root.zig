//! Public parsing, normalization, and safe MathML rendering API.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const internal_macro_declarations = @import("macro_declarations.zig");
const internal_macros = @import("macro_expander.zig");
const internal_normalize = @import("normalize.zig");
const internal_parser = @import("parser.zig");
const internal_layout = @import("layout/root.zig");
const html_renderer = @import("render/html.zig");
const mathml_renderer = @import("render/mathml.zig");

pub const version = "0.4.0";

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
pub const MacroDefinition = internal_macros.Definition;
pub const MacroDefinitionError = internal_macros.DefinitionError;
pub const MacroSessionInitError = internal_macros.InitError;
pub const MacroDeclarationDiagnosticCode = internal_macro_declarations.DiagnosticCode;
pub const MacroDeclarationDiagnostic = internal_macro_declarations.Diagnostic;
pub const MacroDeclarations = internal_macro_declarations.Declarations;
pub const MacroDeclarationResult = internal_macro_declarations.Result;

/// Internal metadata exposed only while compiling tests so the executable
/// conformance corpus can derive coverage from the authoritative registry.
pub const test_support = if (builtin.is_test) struct {
    pub const command_registry = @import("command_registry.zig");
} else struct {};

/// Owns the copied source, tokens, parser tree, and normalized tree for one
/// expression. Rendering borrows this document and may be repeated.
pub const Document = struct {
    parsed: internal_parser.ParsedDocument,
    normalized: internal_normalize.Document,
    render_options: Options,
    original_source: ?[]u8 = null,
    original_allocator: ?Allocator = null,
    expanded_origins: ?[]Span = null,

    pub fn deinit(document: *Document) void {
        if (document.expanded_origins) |origins| document.original_allocator.?.free(origins);
        if (document.original_source) |original| document.original_allocator.?.free(original);
        document.normalized.deinit();
        document.parsed.deinit();
        document.* = undefined;
    }

    pub fn source(document: Document) []const u8 {
        return document.original_source orelse document.parsed.source();
    }

    pub fn optionsValue(document: Document) Options {
        return document.render_options;
    }

    fn mapInternalSpan(document: Document, span: Span) Span {
        const origins = document.expanded_origins orelse return span;
        if (origins.len == 0 or span.start >= origins.len) {
            return Span.point(@intCast(document.source().len));
        }
        const start: usize = @intCast(span.start);
        if (span.isEmpty()) return origins[start];
        const requested_end: usize = @intCast(span.end);
        const end = @min(requested_end, origins.len);
        var mapped = origins[start];
        for (origins[start + 1 .. end]) |origin| {
            mapped.start = @min(mapped.start, origin.start);
            mapped.end = @max(mapped.end, origin.end);
        }
        return mapped;
    }
};

/// Optional pre-1.0 fixed-point visual layout API. It currently accepts rows,
/// metric-backed leaves, automatic and explicit spacing, scripts, operator
/// limits, fractions, roots, accents, annotations, bars, braces, and stretchy
/// fences; other normalized structures return a typed `unsupported_node`
/// failure.
pub const layout = struct {
    pub const unit = internal_layout.unit;
    pub const metrics = internal_layout.metrics;
    pub const box = internal_layout.box;
    pub const spacing = internal_layout.spacing;
    pub const debug = internal_layout.debug;
    pub const FailureCode = internal_layout.engine.FailureCode;
    pub const Failure = internal_layout.engine.Failure;
    pub const LayoutResult = internal_layout.engine.Result;
    pub const LayoutError = internal_layout.engine.Error;

    pub fn layoutAlloc(
        allocator: Allocator,
        document: *const Document,
        metric_set: metrics.MetricSet,
        layout_limits: box.Limits,
    ) LayoutError!LayoutResult {
        var result = try internal_layout.engine.layoutAlloc(
            allocator,
            document.parsed.source(),
            &document.normalized,
            metric_set,
            layout_limits,
            .{ .start = 0, .end = @intCast(document.source().len) },
        );
        switch (result) {
            .failure => |*failure| failure.span = document.mapInternalSpan(failure.span),
            .tree => {},
        }
        return result;
    }
};

/// A caller-owned, reusable set of validated macro definitions. Expansion
/// counters and diagnostics remain isolated per expression.
pub const MacroSession = struct {
    internal: internal_macros.Session,

    pub fn init(
        allocator: Allocator,
        definitions: []const MacroDefinition,
        macro_limits: Limits,
    ) MacroSessionInitError!MacroSession {
        return .{ .internal = try internal_macros.Session.init(
            allocator,
            definitions,
            macro_limits,
        ) };
    }

    pub fn deinit(session: *MacroSession) void {
        session.internal.deinit();
        session.* = undefined;
    }

    pub fn parse(
        session: *const MacroSession,
        allocator: Allocator,
        source: []const u8,
        parse_options: Options,
    ) Allocator.Error!ParseResult {
        return parseWithSession(allocator, source, parse_options, &session.internal);
    }

    pub fn renderMathMlAlloc(
        session: *const MacroSession,
        allocator: Allocator,
        source: []const u8,
        render_options: Options,
    ) Allocator.Error!RenderResult {
        var parse_result = try session.parse(allocator, source, render_options);
        defer parse_result.deinit();
        return renderParsedAlloc(allocator, &parse_result);
    }

    pub fn renderHtmlAlloc(
        session: *const MacroSession,
        allocator: Allocator,
        source: []const u8,
        render_options: Options,
        metric_set: layout.metrics.MetricSet,
        layout_limits: layout.box.Limits,
    ) (layout.LayoutError || error{ InvalidTree, OutputLimitExceeded })!HtmlRenderResult {
        var parse_result = try session.parse(allocator, source, render_options);
        defer parse_result.deinit();
        return renderParsedHtmlAlloc(allocator, &parse_result, metric_set, layout_limits);
    }
};

pub const ParseResult = union(enum) {
    document: Document,
    diagnostic: Diagnostic,

    pub fn deinit(result: *ParseResult) void {
        switch (result.*) {
            .document => |*document| document.deinit(),
            .diagnostic => {},
        }
        result.* = undefined;
    }
};

pub const RenderResult = union(enum) {
    output: []u8,
    diagnostic: Diagnostic,

    pub fn deinit(result: *RenderResult, allocator: Allocator) void {
        switch (result.*) {
            .output => |output| allocator.free(output),
            .diagnostic => {},
        }
        result.* = undefined;
    }
};

pub const HtmlRenderResult = union(enum) {
    output: []u8,
    diagnostic: Diagnostic,
    layout_failure: layout.Failure,

    pub fn deinit(result: *HtmlRenderResult, allocator: Allocator) void {
        switch (result.*) {
            .output => |output| allocator.free(output),
            .diagnostic, .layout_failure => {},
        }
        result.* = undefined;
    }
};

/// Parses a separate, restricted declaration buffer containing only
/// `\newcommand{\name}[N]{replacement}` declarations and trivia.
pub fn parseMacroDeclarationsAlloc(
    allocator: Allocator,
    source: []const u8,
    macro_limits: Limits,
) Allocator.Error!MacroDeclarationResult {
    return internal_macro_declarations.parseAlloc(allocator, source, macro_limits);
}

/// Copies, parses, and normalizes one delimiter-free expression.
pub fn parse(
    allocator: Allocator,
    source: []const u8,
    parse_options: Options,
) Allocator.Error!ParseResult {
    const parsed_result = try internal_parser.parseAllocWithProfile(
        allocator,
        source,
        parse_options.limits,
        parse_options.profile,
    );
    return switch (parsed_result) {
        .diagnostic => |failure| .{ .diagnostic = failure },
        .document => |parsed_value| document_result: {
            var parsed = parsed_value;
            errdefer parsed.deinit();
            const normalized = try internal_normalize.normalizeAlloc(
                allocator,
                &parsed,
                parse_options,
            );
            break :document_result .{ .document = .{
                .parsed = parsed,
                .normalized = normalized,
                .render_options = parse_options,
            } };
        },
    };
}

/// Creates an isolated macro session, expands one expression, and returns an
/// owned parsed document or an original-source diagnostic.
pub fn parseWithMacros(
    allocator: Allocator,
    source: []const u8,
    definitions: []const MacroDefinition,
    parse_options: Options,
) MacroSessionInitError!ParseResult {
    var session = try MacroSession.init(allocator, definitions, parse_options.limits);
    defer session.deinit();
    return session.parse(allocator, source, parse_options);
}

fn parseWithSession(
    allocator: Allocator,
    source: []const u8,
    parse_options: Options,
    session: *const internal_macros.Session,
) Allocator.Error!ParseResult {
    var expansion_result = try internal_macros.expandAlloc(
        allocator,
        source,
        session,
        parse_options.limits,
    );
    defer expansion_result.deinit();
    return switch (expansion_result) {
        .diagnostic => |failure| .{ .diagnostic = failure },
        .output => |*expanded| parsed_result: {
            var effective_options = parse_options;
            effective_options.macro_policy = .enabled;
            effective_options.limits.max_source_bytes = parse_options.limits.max_expanded_bytes;
            effective_options.limits.max_tokens = parse_options.limits.max_expanded_tokens;
            const parsed_result = try parse(allocator, expanded.source(), effective_options);
            switch (parsed_result) {
                .diagnostic => |failure| break :parsed_result .{ .diagnostic = expanded.mapDiagnostic(failure, source.len) },
                .document => |document_value| {
                    var document = document_value;
                    errdefer document.deinit();
                    document.original_allocator = allocator;
                    document.original_source = try allocator.dupe(u8, source);
                    document.expanded_origins = expanded.takeOrigins();
                    document.render_options = parse_options;
                    document.render_options.macro_policy = .enabled;
                    break :parsed_result .{ .document = document };
                },
            }
        },
    };
}

pub const mathml = struct {
    /// Renders a fully parsed document without allocating in the backend.
    pub fn render(document: *const Document, writer: *Writer) Writer.Error!void {
        return mathml_renderer.render(
            &document.parsed,
            &document.normalized,
            document.render_options,
            writer,
        );
    }

    /// Returns allocator-owned MathML for a fully parsed document.
    pub fn renderAlloc(allocator: Allocator, document: *const Document) Allocator.Error![]u8 {
        return mathml_renderer.renderAlloc(
            allocator,
            &document.parsed,
            &document.normalized,
            document.render_options,
        );
    }
};

pub const html = struct {
    pub const Error = html_renderer.Error;
    pub const asset_id = "stix-two-math-2.13-html-v5";
    pub const font_asset_path = "fonts/ZigMathSTIX.woff2";
    pub const font_asset_sha256 = "a126ea63cf5e9772223bc1275f53bce9333aa75f26d53bd2283a836c47a24760";
    pub const stylesheet_sha256 = "03dffa2950c2e42c5c972ee83234664ccd56e28efca60a8321430a02e357ae35";
    pub const stylesheet = @embedFile("assets/math.css");
    pub const classes = &html_renderer.visual_classes;

    /// Emits the visual subtree only. Controlled hosts may use this low-level
    /// API when they provide an equivalent semantic representation.
    pub fn renderVisual(
        tree: *const layout.box.Tree,
        display_mode: DisplayMode,
        writer: *Writer,
    ) Error!void {
        return html_renderer.renderVisual(
            tree,
            display_mode == .display_math,
            treeOutputLimit(tree),
            writer,
        );
    }

    /// Emits fixed visual HTML followed by safe MathML in one composite root.
    pub fn render(
        document: *const Document,
        tree: *const layout.box.Tree,
        writer: *Writer,
    ) Error!void {
        try writer.writeAll("<span class=\"zig-math-composite\">");
        try html_renderer.renderVisual(
            tree,
            document.render_options.display_mode == .display_math,
            treeOutputLimit(tree),
            writer,
        );
        try mathml.render(document, writer);
        try writer.writeAll("</span>");
    }

    pub fn renderAlloc(
        allocator: Allocator,
        document: *const Document,
        tree: *const layout.box.Tree,
    ) (Allocator.Error || error{ InvalidTree, OutputLimitExceeded })![]u8 {
        var output: Writer.Allocating = .init(allocator);
        defer output.deinit();
        render(document, tree, &output.writer) catch |err| switch (err) {
            error.WriteFailed => return error.OutOfMemory,
            else => |other| return other,
        };
        if (output.written().len > treeOutputLimit(tree))
            return error.OutputLimitExceeded;
        return output.toOwnedSlice();
    }

    fn treeOutputLimit(tree: *const layout.box.Tree) usize {
        return tree.outputLimit();
    }
};

/// One-shot parse, fixed-point layout, and accessible composite HTML output.
pub fn renderHtmlAlloc(
    allocator: Allocator,
    source: []const u8,
    render_options: Options,
    metric_set: layout.metrics.MetricSet,
    layout_limits: layout.box.Limits,
) (layout.LayoutError || error{ InvalidTree, OutputLimitExceeded })!HtmlRenderResult {
    var parse_result = try parse(allocator, source, render_options);
    defer parse_result.deinit();
    return renderParsedHtmlAlloc(allocator, &parse_result, metric_set, layout_limits);
}

fn renderParsedHtmlAlloc(
    allocator: Allocator,
    parse_result: *ParseResult,
    metric_set: layout.metrics.MetricSet,
    layout_limits: layout.box.Limits,
) (layout.LayoutError || error{ InvalidTree, OutputLimitExceeded })!HtmlRenderResult {
    return switch (parse_result.*) {
        .diagnostic => |failure| .{ .diagnostic = failure },
        .document => |*document| result: {
            var layout_result = try layout.layoutAlloc(
                allocator,
                document,
                metric_set,
                layout_limits,
            );
            defer layout_result.deinit();
            break :result switch (layout_result) {
                .failure => |failure| .{ .layout_failure = failure },
                .tree => |*tree| .{
                    .output = try html.renderAlloc(allocator, document, tree),
                },
            };
        },
    };
}

/// One-shot parse, normalize, and allocating MathML render operation.
pub fn renderMathMlAlloc(
    allocator: Allocator,
    source: []const u8,
    render_options: Options,
) Allocator.Error!RenderResult {
    var parse_result = try parse(allocator, source, render_options);
    defer parse_result.deinit();
    return renderParsedAlloc(allocator, &parse_result);
}

/// One-shot rendering with an isolated caller-provided macro table.
pub fn renderMathMlWithMacrosAlloc(
    allocator: Allocator,
    source: []const u8,
    definitions: []const MacroDefinition,
    render_options: Options,
) MacroSessionInitError!RenderResult {
    var parse_result = try parseWithMacros(allocator, source, definitions, render_options);
    defer parse_result.deinit();
    return renderParsedAlloc(allocator, &parse_result);
}

fn renderParsedAlloc(allocator: Allocator, parse_result: *ParseResult) Allocator.Error!RenderResult {
    return switch (parse_result.*) {
        .diagnostic => |failure| .{ .diagnostic = failure },
        .document => |*document| .{
            .output = try mathml.renderAlloc(allocator, document),
        },
    };
}

fn expectDocument(result: ParseResult) !Document {
    return switch (result) {
        .document => |document| document,
        .diagnostic => error.UnexpectedDiagnostic,
    };
}

test "public staged rendering is owned repeatable and deterministic" {
    var input = [_]u8{ '\\', 'f', 'r', 'a', 'c', '{', 'x', '}', '{', '2', '}' };
    var result = try parse(std.testing.allocator, &input, .{});
    defer result.deinit();
    const document = try expectDocument(result);
    input[6] = 'y';
    try std.testing.expectEqualStrings("\\frac{x}{2}", document.source());

    const first = try mathml.renderAlloc(std.testing.allocator, &document);
    defer std.testing.allocator.free(first);
    const second = try mathml.renderAlloc(std.testing.allocator, &document);
    defer std.testing.allocator.free(second);
    try std.testing.expectEqualStrings(first, second);
    try std.testing.expectEqualStrings(
        "<math class=\"zig-math\" display=\"inline\"><mrow>" ++
            "<mfrac><mrow><mi>x</mi></mrow><mrow><mn>2</mn></mrow></mfrac>" ++
            "</mrow></math>",
        first,
    );
}

test "one-shot rendering agrees with staged rendering" {
    const source = "\\sum_i^n";
    const render_options: Options = .{ .display_mode = .display_math };
    var staged_result = try parse(std.testing.allocator, source, render_options);
    defer staged_result.deinit();
    const document = try expectDocument(staged_result);
    const staged = try mathml.renderAlloc(std.testing.allocator, &document);
    defer std.testing.allocator.free(staged);

    var one_shot = try renderMathMlAlloc(std.testing.allocator, source, render_options);
    defer one_shot.deinit(std.testing.allocator);
    const output = switch (one_shot) {
        .output => |value| value,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    try std.testing.expectEqualStrings(staged, output);
}

test "public APIs preserve diagnostics without output" {
    var parse_result = try parse(std.testing.allocator, "\\unknown", .{});
    defer parse_result.deinit();
    const parse_failure = switch (parse_result) {
        .diagnostic => |failure| failure,
        .document => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(DiagnosticCode.unknown_command, parse_failure.code);

    var render_result = try renderMathMlAlloc(std.testing.allocator, "\\frac{x}", .{});
    defer render_result.deinit(std.testing.allocator);
    const render_failure = switch (render_result) {
        .diagnostic => |failure| failure,
        .output => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(DiagnosticCode.missing_argument, render_failure.code);
}

test "generic macro APIs render the documented Fourier example" {
    const definitions = [_]MacroDefinition{.{
        .name = "\\f",
        .replacement = "#1f(#2)",
        .argument_count = 2,
    }};
    const source =
        \\% \f is defined as #1f(#2) using the macro
        \\\f\relax{x} = \int_{-\infty}^\infty
        \\    \f\hat\xi\,e^{2 \pi i \xi x}
        \\    \,d\xi
    ;
    var result = try renderMathMlWithMacrosAlloc(
        std.testing.allocator,
        source,
        &definitions,
        .{ .display_mode = .display_math },
    );
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    try std.testing.expect(std.mem.indexOf(u8, output, "<mi>f</mi><mo>(</mo><mi>x</mi><mo>)</mo>") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "<mover><mi>f</mi><mo>^</mo></mover>") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "<mi>ξ</mi>") != null);
}

test "public declaration API creates a reusable macro session" {
    var declaration_result = try parseMacroDeclarationsAlloc(
        std.testing.allocator,
        "\\newcommand{\\f}[2]{#1f(#2)}",
        .{},
    );
    defer declaration_result.deinit();
    const definitions = switch (declaration_result) {
        .declarations => |declarations| declarations.definitions,
        .diagnostic => return error.UnexpectedDiagnostic,
    };

    var session = try MacroSession.init(std.testing.allocator, definitions, .{});
    defer session.deinit();
    var result = try session.renderMathMlAlloc(std.testing.allocator, "\\f{x}{y}", .{});
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "<mi>x</mi><mi>f</mi><mo>(</mo><mi>y</mi>",
    ) != null);
}

test "macro session renders accessible HTML" {
    const definitions = [_]MacroDefinition{.{
        .name = "\\sq",
        .replacement = "#1^2",
        .argument_count = 1,
    }};
    var session = try MacroSession.init(std.testing.allocator, &definitions, .{});
    defer session.deinit();
    var result = try session.renderHtmlAlloc(
        std.testing.allocator,
        "\\sq{x}",
        .{},
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic => return error.UnexpectedDiagnostic,
        .layout_failure => return error.UnexpectedLayoutFailure,
    };
    try std.testing.expect(std.mem.indexOf(u8, output, "class=\"zig-math-html ") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "<msup>") != null);
}

test "macro sessions persist definitions but isolate expression counters" {
    var session = try MacroSession.init(std.testing.allocator, &.{.{
        .name = "sq",
        .replacement = "#1^2",
        .argument_count = 1,
    }}, .{});
    defer session.deinit();

    for ([_][]const u8{ "\\sq{x}", "\\sq{y}" }) |source| {
        var result = try session.renderMathMlAlloc(std.testing.allocator, source, .{
            .limits = .{ .max_macro_expansions = 1 },
        });
        defer result.deinit(std.testing.allocator);
        switch (result) {
            .output => {},
            .diagnostic => return error.UnexpectedDiagnostic,
        }
    }
}

test "macro documents retain the caller's original source" {
    var input = [_]u8{ '\\', 'i', 'd' };
    var result = try parseWithMacros(std.testing.allocator, &input, &.{.{
        .name = "id",
        .replacement = "x",
    }}, .{});
    defer result.deinit();
    const document = try expectDocument(result);
    input[1] = 'x';
    try std.testing.expectEqualStrings("\\id", document.source());
    try std.testing.expectEqual(MacroPolicy.enabled, document.optionsValue().macro_policy);
}

test "expanded parsing uses expanded byte and token limits" {
    var result = try renderMathMlWithMacrosAlloc(std.testing.allocator, "\\a", &.{.{
        .name = "a",
        .replacement = "x+y",
    }}, .{ .limits = .{
        .max_source_bytes = 2,
        .max_tokens = 2,
        .max_expanded_bytes = 3,
        .max_expanded_tokens = 4,
    } });
    defer result.deinit(std.testing.allocator);
    switch (result) {
        .output => {},
        .diagnostic => return error.UnexpectedDiagnostic,
    }
}

test "macro parse diagnostics map to the original invocation" {
    var result = try parseWithMacros(std.testing.allocator, "a+\\bad", &.{.{
        .name = "bad",
        .replacement = "\\unknown",
    }}, .{});
    defer result.deinit();
    const failure = switch (result) {
        .diagnostic => |value| value,
        .document => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(DiagnosticCode.unknown_command, failure.code);
    try std.testing.expectEqual(Span{ .start = 2, .end = 6 }, failure.span);
}

test "public staged writer propagates failure" {
    var result = try parse(std.testing.allocator, "x+1", .{});
    defer result.deinit();
    const document = try expectDocument(result);
    var buffer: [12]u8 = undefined;
    var writer: Writer = .fixed(&buffer);
    try std.testing.expectError(error.WriteFailed, mathml.render(&document, &writer));
}

test "accessible HTML rendering is exact safe and deterministic" {
    var parse_result = try parse(std.testing.allocator, "x", .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try html.renderAlloc(std.testing.allocator, &document, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expectEqualStrings(
        "<span class=\"zig-math-composite\">" ++
            "<span class=\"zig-math-html zig-math-inline\" aria-hidden=\"true\">" ++
            "<span class=\"zig-math-hbox\" style=\"width:0.55899em;height:0.488983em;vertical-align:-0.009994em\">" ++
            "<span class=\"zig-math-list zig-math-hlist\" style=\"width:0.55899em;height:0.478988em;vertical-align:0em\">" ++
            "<span class=\"zig-math-anchor\" style=\"height:0.478988em\"></span>" ++
            "<span class=\"zig-math-glyph\" style=\"font-size:1em;width:0.55899em;height:0.488983em;vertical-align:0em\">𝑥</span>" ++
            "</span></span></span><math class=\"zig-math\" display=\"inline\"><mrow><mi>x</mi></mrow></math></span>",
        output,
    );

    var small_buffer: [20]u8 = undefined;
    var writer: Writer = .fixed(&small_buffer);
    try std.testing.expectError(error.WriteFailed, html.render(&document, tree, &writer));
}

test "HTML paints implicit scripts and explicit sizes at their layout scale" {
    var result = try renderHtmlAlloc(
        std.testing.allocator,
        "x_2^3+\\Huge{Z}",
        .{},
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    };
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, output, "font-size:0.699996em"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, output, "font-size:2.48999em"));
    try std.testing.expect(std.mem.indexOf(u8, output, "class=\"zig-math-position\"") != null);
}

test "HTML expresses scaled glyph boxes in the glyph local em" {
    var result = try renderHtmlAlloc(
        std.testing.allocator,
        "\\frac{4a}{2}",
        .{},
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    };
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "font-size:0.699996em;width:0.494995em;height:0.644989em;vertical-align:0em\">4",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        output,
        "font-size:0.699996em;width:0.346496em",
    ) == null);
}

test "HTML leaves horizontal glyph runs in browser baseline flow" {
    var result = try renderHtmlAlloc(
        std.testing.allocator,
        "-b-4ac",
        .{},
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    };
    try std.testing.expectEqual(@as(usize, 0), std.mem.count(u8, output, "zig-math-position"));
}

test "HTML uses Unicode text for mapped glyphs and private text for exact variants" {
    var ordinary = try renderHtmlAlloc(
        std.testing.allocator,
        "x<α",
        .{},
        layout.metrics.stix_two_math,
        .{},
    );
    defer ordinary.deinit(std.testing.allocator);
    const ordinary_output = switch (ordinary) {
        .output => |value| value,
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    };
    try std.testing.expect(std.mem.indexOf(u8, ordinary_output, ">𝑥</span>") != null);
    try std.testing.expect(std.mem.indexOf(u8, ordinary_output, ">&lt;</span>") != null);
    try std.testing.expect(std.mem.indexOf(u8, ordinary_output, ">𝛼</span>") != null);

    var variant = try renderHtmlAlloc(
        std.testing.allocator,
        "\\left(\\frac{1}{2}\\right)",
        .{ .display_mode = .display_math },
        layout.metrics.stix_two_math,
        .{},
    );
    defer variant.deinit(std.testing.allocator);
    const variant_output = switch (variant) {
        .output => |value| value,
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    };
    var iterator = std.unicode.Utf8View.initUnchecked(variant_output).iterator();
    var found_private = false;
    while (iterator.nextCodepointSlice()) |codepoint| {
        const scalar = std.unicode.utf8Decode(codepoint) catch unreachable;
        if (scalar >= 0xF0000 and scalar <= 0xFFFFD) found_private = true;
    }
    try std.testing.expect(found_private);
}

test "HTML selects a taller exact radical for a fraction radicand" {
    var result = try renderHtmlAlloc(
        std.testing.allocator,
        "\\sqrt{\\frac{1}{2}}",
        .{},
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    };
    var iterator = std.unicode.Utf8View.initUnchecked(output).iterator();
    var found_tall_radical = false;
    while (iterator.nextCodepointSlice()) |codepoint| {
        const scalar = std.unicode.utf8Decode(codepoint) catch unreachable;
        if (scalar > 0xF0000 + 1657 and scalar <= 0xFFFFD) found_tall_radical = true;
    }
    try std.testing.expect(found_tall_radical);
}

test "one-shot HTML keeps hostile text out of visual markup" {
    var result = try renderHtmlAlloc(
        std.testing.allocator,
        "\\text{<script>&}",
        .{},
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    };
    try std.testing.expect(std.mem.indexOf(u8, output, "aria-hidden=\"true\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "<script>") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "&lt;script&gt;&amp;") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "data-") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "id=\"") == null);
}

test "HTML omits padding for a wholly empty leading aligned column" {
    var result = try renderHtmlAlloc(
        std.testing.allocator,
        "\\begin{aligned}&x\\\\&y\\end{aligned}",
        .{ .profile = .ams },
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit(std.testing.allocator);
    const output = switch (result) {
        .output => |value| value,
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    };
    try std.testing.expectEqual(@as(usize, 0), std.mem.count(u8, output, "zig-math-kern"));
    try std.testing.expectEqual(@as(usize, 0), std.mem.count(u8, output, "<mrow></mrow>"));
}

test "HTML stylesheet anchors flex rows to their metric baseline" {
    try std.testing.expect(std.mem.indexOf(
        u8,
        html.stylesheet,
        ".zig-math-hlist{align-items:baseline;display:inline-flex;white-space:nowrap}",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        html.stylesheet,
        ".zig-math-anchor{width:0}",
    ) != null);
}

test "AMS display rows retain a minimum line strut" {
    var parse_result = try parse(
        std.testing.allocator,
        "\\begin{aligned}x\\\\y\\end{aligned}",
        .{ .profile = .ams, .display_mode = .display_math },
    );
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const dimensions = tree.node(tree.root()).?.dimensions;
    const total = try dimensions.height.add(dimensions.depth);
    const two_display_struts = try layout.unit.MathUnit.fromRatio(
        12,
        layout.unit.MathUnit.per_em,
        5,
    );
    try std.testing.expect(total.raw >= two_display_struts.raw);
}

test "HTML output limits fail before returning markup" {
    try std.testing.expectError(error.OutputLimitExceeded, renderHtmlAlloc(
        std.testing.allocator,
        "x",
        .{},
        layout.metrics.stix_two_math,
        .{ .max_output_bytes = 64 },
    ));
}

test "public leaf layout builds deterministic metric-backed rows" {
    var parse_result = try parse(std.testing.allocator, "x+1\\,\\alpha", .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expectEqualStrings(
        "(accessibility-boundary index=8 advance=194645 height=41877 depth=2621 span=0..11\n" ++
            "  (horizontal-list index=7 advance=194645 height=41877 depth=2621\n" ++
            "    (glyph-run index=0 advance=36634 height=31391 depth=655\n" ++
            "      (glyph scalar=U+1D465 glyph-id=3354 advance=36634 italic=655 skew=4325)\n" ++
            "    )\n" ++
            "    (kern index=5 advance=14563 height=0 depth=0 amount=14563)\n" ++
            "    (glyph-run index=1 advance=47185 height=36569 depth=2621\n" ++
            "      (glyph scalar=U+002B glyph-id=1196 advance=47185 italic=0 skew=0)\n" ++
            "    )\n" ++
            "    (kern index=6 advance=14563 height=0 depth=0 amount=14563)\n" ++
            "    (glyph-run index=2 advance=32440 height=41877 depth=0\n" ++
            "      (glyph scalar=U+0031 glyph-id=1138 advance=32440 italic=0 skew=-458)\n" ++
            "    )\n" ++
            "    (kern index=3 advance=10922 height=0 depth=0 amount=10922)\n" ++
            "    (glyph-run index=4 advance=38338 height=31391 depth=917\n" ++
            "      (glyph scalar=U+1D6FC glyph-id=4015 advance=38338 italic=0 skew=2490)\n" ++
            "    )\n" ++
            "  )\n" ++
            ")",
        output,
    );
}

fn expectRootLayoutKerns(source: []const u8, expected: []const i32) !void {
    var parse_result = try parse(std.testing.allocator, source, .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const boundary = switch (tree.node(tree.root()).?.data) {
        .accessibility_boundary => |value| value,
        else => return error.ExpectedAccessibilityBoundary,
    };
    const row = switch (tree.node(boundary.body).?.data) {
        .horizontal_list => |value| value,
        else => return error.ExpectedHorizontalList,
    };
    var kern_index: usize = 0;
    for (tree.children(row).?) |child| {
        switch (tree.node(child).?.data) {
            .kern => |amount| {
                if (kern_index >= expected.len) return error.UnexpectedKern;
                try std.testing.expectEqual(expected[kern_index], amount.raw);
                kern_index += 1;
            },
            else => {},
        }
    }
    try std.testing.expectEqual(expected.len, kern_index);
}

test "public leaf layout classifies atoms and preserves explicit adjustments" {
    try expectRootLayoutKerns("-x", &.{});
    try expectRootLayoutKerns("x-y", &.{ 14_563, 14_563 });
    try expectRootLayoutKerns("x/y", &.{});
    try expectRootLayoutKerns("x=1", &.{ 18_204, 18_204 });
    try expectRootLayoutKerns("(x)", &.{});
    try expectRootLayoutKerns("x,y", &.{10_922});
    try expectRootLayoutKerns("x:y", &.{ 18_204, 18_204 });
    try expectRootLayoutKerns("x\\times y", &.{ 14_563, 14_563 });
    try expectRootLayoutKerns("x\\in X", &.{ 18_204, 18_204 });
    try expectRootLayoutKerns("\\sum x", &.{10_922});
    try expectRootLayoutKerns("x\\!=y", &.{ -10_922, 18_204, 18_204 });
    try expectRootLayoutKerns("x^2+y", &.{ 14_563, 14_563 });
    try expectRootLayoutKerns("\\sum\\nolimits_i^n+x", &.{10_922});
    try expectRootLayoutKerns("\\mathop{G}\\nolimits_k+x", &.{10_922});
    try expectRootLayoutKerns("\\frac{x}{2}+y", &.{ 14_563, 14_563 });
    try expectRootLayoutKerns("\\sqrt{x}=y", &.{ 18_204, 18_204 });
}

test "public layout positions combined side scripts" {
    var parse_result = try parse(std.testing.allocator, "x_2^3", .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expectEqualStrings(
        "(accessibility-boundary index=9 advance=62618 height=55041 depth=14470 span=0..5\n" ++
            "  (horizontal-list index=8 advance=62618 height=55041 depth=14470\n" ++
            "    (horizontal-list index=7 advance=62618 height=55041 depth=14470\n" ++
            "      (glyph-run index=0 advance=36634 height=31391 depth=655\n" ++
            "        (glyph scalar=U+1D465 glyph-id=3354 advance=36634 italic=655 skew=4325)\n" ++
            "      )\n" ++
            "      (vertical-list index=5 advance=23363 height=55041 depth=14470\n" ++
            "        (shifted index=3 advance=22708 height=15073 depth=14470 horizontal=0 vertical=-14470\n" ++
            "          (glyph-run index=1 advance=22708 height=29543 depth=0\n" ++
            "            (glyph scalar=U+0032 glyph-id=1139 advance=22708 italic=0 skew=-91)\n" ++
            "          )\n" ++
            "        )\n" ++
            "        (shifted index=4 advance=23363 height=55041 depth=0 horizontal=655 vertical=25498\n" ++
            "          (glyph-run index=2 advance=22708 height=29543 depth=595\n" ++
            "            (glyph scalar=U+0033 glyph-id=1140 advance=22708 italic=0 skew=-320)\n" ++
            "          )\n" ++
            "        )\n" ++
            "      )\n" ++
            "      (kern index=6 advance=2621 height=0 depth=0 amount=2621)\n" ++
            "    )\n" ++
            "  )\n" ++
            ")",
        output,
    );
}

test "public layout centers display operator limits" {
    var parse_result = try parse(std.testing.allocator, "\\sum_i^n", .{
        .display_mode = .display_math,
    });
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expectEqualStrings(
        "(accessibility-boundary index=8 advance=61341 height=82527 depth=56017 span=0..8\n" ++
            "  (horizontal-list index=7 advance=61341 height=82527 depth=56017\n" ++
            "    (vertical-list index=6 advance=61341 height=82527 depth=56017\n" ++
            "      (shifted index=3 advance=61341 height=51249 depth=16252 horizontal=0 vertical=0\n" ++
            "        (glyph-run index=0 advance=61341 height=51249 depth=16252\n" ++
            "          (glyph scalar=U+2211 glyph-id=1646 advance=61341 italic=0 skew=0)\n" ++
            "        )\n" ++
            "      )\n" ++
            "      (shifted index=4 advance=36955 height=0 depth=56017 horizontal=24386 vertical=-55605\n" ++
            "        (glyph-run index=1 advance=12569 height=30506 depth=412\n" ++
            "          (glyph scalar=U+1D456 glyph-id=3334 advance=12569 italic=917 skew=3807)\n" ++
            "        )\n" ++
            "      )\n" ++
            "      (shifted index=5 advance=43629 height=82527 depth=0 horizontal=17711 vertical=60554\n" ++
            "        (glyph-run index=2 advance=25918 height=21973 depth=458\n" ++
            "          (glyph scalar=U+1D45B glyph-id=3341 advance=25918 italic=0 skew=2660)\n" ++
            "        )\n" ++
            "      )\n" ++
            "    )\n" ++
            "  )\n" ++
            ")",
        output,
    );
}

test "public layout applies operator italic correction to scripts and limits" {
    const cases = [_]struct {
        source: []const u8,
        expected_fragments: []const []const u8,
    }{
        .{
            .source = "\\int_0^1",
            .expected_fragments = &.{
                "horizontal=0 vertical=-",
                "horizontal=15073 vertical=",
            },
        },
        .{
            .source = "\\int\\limits_0^1",
            .expected_fragments = &.{
                "horizontal=7536 vertical=0",
                "horizontal=11059 vertical=-",
                "horizontal=26131 vertical=",
            },
        },
    };
    for (cases) |case| {
        var parse_result = try parse(std.testing.allocator, case.source, .{});
        defer parse_result.deinit();
        const document = try expectDocument(parse_result);
        var layout_result = try layout.layoutAlloc(
            std.testing.allocator,
            &document,
            layout.metrics.stix_two_math,
            .{},
        );
        defer layout_result.deinit();
        const tree = switch (layout_result) {
            .tree => |*value| value,
            .failure => return error.UnexpectedLayoutFailure,
        };
        const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
        defer std.testing.allocator.free(output);
        for (case.expected_fragments) |fragment| {
            try std.testing.expect(std.mem.indexOf(u8, output, fragment) != null);
        }
    }
}

test "public layout positions a ruled fraction" {
    var parse_result = try parse(std.testing.allocator, "\\frac{x}{2}", .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expectEqualStrings(
        "(accessibility-boundary index=10 advance=25643 height=60311 depth=38338 span=0..11\n" ++
            "  (horizontal-list index=9 advance=25643 height=60311 depth=38338\n" ++
            "    (vertical-list index=8 advance=25643 height=60311 depth=38338\n" ++
            "      (shifted index=4 advance=25643 height=60311 depth=0 horizontal=0 vertical=38338\n" ++
            "        (horizontal-list index=1 advance=25643 height=21973 depth=458\n" ++
            "          (glyph-run index=0 advance=25643 height=21973 depth=458\n" ++
            "            (glyph scalar=U+1D465 glyph-id=3354 advance=25643 italic=458 skew=3027)\n" ++
            "          )\n" ++
            "        )\n" ++
            "      )\n" ++
            "      (shifted index=7 advance=25643 height=19136 depth=0 horizontal=0 vertical=14680\n" ++
            "        (rule index=6 advance=25643 height=4456 depth=0)\n" ++
            "      )\n" ++
            "      (shifted index=5 advance=24175 height=0 depth=38338 horizontal=1467 vertical=-38338\n" ++
            "        (horizontal-list index=3 advance=22708 height=29543 depth=0\n" ++
            "          (glyph-run index=2 advance=22708 height=29543 depth=0\n" ++
            "            (glyph scalar=U+0032 glyph-id=1139 advance=22708 italic=0 skew=-91)\n" ++
            "          )\n" ++
            "        )\n" ++
            "      )\n" ++
            "    )\n" ++
            "  )\n" ++
            ")",
        output,
    );
}

test "public layout positions an indexed root" {
    var parse_result = try parse(std.testing.allocator, "\\sqrt[3]{x}", .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expectEqualStrings(
        "(accessibility-boundary index=16 advance=88816 height=77136 depth=655 span=0..11\n" ++
            "  (horizontal-list index=15 advance=88816 height=77136 depth=655\n" ++
            "    (horizontal-list index=14 advance=88816 height=77136 depth=655\n" ++
            "      (kern index=12 advance=4259 height=0 depth=0 amount=4259)\n" ++
            "      (shifted index=11 advance=17842 height=66465 depth=0 horizontal=0 vertical=43253\n" ++
            "        (horizontal-list index=3 advance=17842 height=23212 depth=468\n" ++
            "          (glyph-run index=2 advance=17842 height=23212 depth=468\n" ++
            "            (glyph scalar=U+0033 glyph-id=1140 advance=17842 italic=0 skew=-251)\n" ++
            "          )\n" ++
            "        )\n" ++
            "      )\n" ++
            "      (kern index=13 advance=-21954 height=0 depth=0 amount=-21954)\n" ++
            "      (horizontal-list index=10 advance=88669 height=77136 depth=655\n" ++
            "        (shifted index=9 advance=52035 height=77136 depth=655 horizontal=0 vertical=16712\n" ++
            "          (delimiter index=5 advance=52035 height=60424 depth=17367 axis=vertical scalar=U+221A assembled=false\n" ++
            "            (glyph-run index=4 advance=52035 height=60424 depth=17367\n" ++
            "              (glyph scalar=U+221A glyph-id=1657 advance=52035 italic=0 skew=0)\n" ++
            "            )\n" ++
            "          )\n" ++
            "        )\n" ++
            "        (vertical-list index=8 advance=36634 height=46528 depth=655\n" ++
            "          (horizontal-list index=1 advance=36634 height=31391 depth=655\n" ++
            "            (glyph-run index=0 advance=36634 height=31391 depth=655\n" ++
            "              (glyph scalar=U+1D465 glyph-id=3354 advance=36634 italic=655 skew=4325)\n" ++
            "            )\n" ++
            "          )\n" ++
            "          (shifted index=7 advance=36634 height=41417 depth=0 horizontal=0 vertical=36961\n" ++
            "            (rule index=6 advance=36634 height=4456 depth=0)\n" ++
            "          )\n" ++
            "        )\n" ++
            "      )\n" ++
            "    )\n" ++
            "  )\n" ++
            ")",
        output,
    );
}

test "public layout distinguishes fraction styles and binomial stacks" {
    var display_parse = try parse(std.testing.allocator, "\\dfrac{x}{2}", .{});
    defer display_parse.deinit();
    const display_document = try expectDocument(display_parse);
    var display_result = try layout.layoutAlloc(
        std.testing.allocator,
        &display_document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer display_result.deinit();
    const display_tree = switch (display_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };

    var text_parse = try parse(std.testing.allocator, "\\tfrac{x}{2}", .{});
    defer text_parse.deinit();
    const text_document = try expectDocument(text_parse);
    var text_result = try layout.layoutAlloc(
        std.testing.allocator,
        &text_document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer text_result.deinit();
    const text_tree = switch (text_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    try std.testing.expect(
        display_tree.node(display_tree.root()).?.dimensions.height.raw >
            text_tree.node(text_tree.root()).?.dimensions.height.raw,
    );

    var binomial_parse = try parse(std.testing.allocator, "\\binom{n}{k}", .{});
    defer binomial_parse.deinit();
    const binomial_document = try expectDocument(binomial_parse);
    var binomial_result = try layout.layoutAlloc(
        std.testing.allocator,
        &binomial_document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer binomial_result.deinit();
    const binomial_tree = switch (binomial_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, binomial_tree);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "scalar=U+0028 assembled=false") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "scalar=U+0029 assembled=false") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "(rule ") == null);
}

test "public layout accepts empty fraction and root bodies" {
    var parse_result = try parse(
        std.testing.allocator,
        "\\frac{}{}+\\sqrt{}+\\sqrt[]{}",
        .{},
    );
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit();
    switch (result) {
        .tree => {},
        .failure => return error.UnexpectedLayoutFailure,
    }
}

test "public layout reports missing glyphs and limits" {
    var missing_parse = try parse(std.testing.allocator, "😀", .{});
    defer missing_parse.deinit();
    const missing_document = try expectDocument(missing_parse);
    var missing_result = try layout.layoutAlloc(
        std.testing.allocator,
        &missing_document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer missing_result.deinit();
    const missing = switch (missing_result) {
        .failure => |failure| failure,
        .tree => return error.ExpectedLayoutFailure,
    };
    try std.testing.expectEqual(layout.FailureCode.missing_glyph, missing.code);
    try std.testing.expectEqual(Span{ .start = 0, .end = 4 }, missing.span);
    try std.testing.expectEqual(@as(?u21, 0x1f600), missing.scalar);

    var limited_parse = try parse(std.testing.allocator, "x+1", .{});
    defer limited_parse.deinit();
    const limited_document = try expectDocument(limited_parse);
    try std.testing.expectError(error.BoxLimitExceeded, layout.layoutAlloc(
        std.testing.allocator,
        &limited_document,
        layout.metrics.stix_two_math,
        .{ .max_boxes = 1 },
    ));
}

test "public layout covers accents annotations bars braces and stretchy fences" {
    const source =
        "\\hat{x}+\\widehat{x+y}+\\overline{x}+\\underline{x}+" ++
        "\\overset{n}{x}+\\underset{k}{x}+" ++
        "\\overbrace{xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx}+\\underbrace{x+y}+" ++
        "\\left(\\frac{\\frac{\\frac{\\frac{x}{x}}{x}}{x}}{x}\\right)";
    var parse_result = try parse(std.testing.allocator, source, .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit();
    const tree = switch (result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "scalar=U+0302") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "scalar=U+23DE") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "scalar=U+0028") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "assembled=true") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "(rule ") != null);
}

test "public layout covers AMS tables arrays alignment split and multline" {
    const source =
        "\\begin{array}{l|cr}a&b&c\\\\xx&y&z\\end{array}+" ++
        "\\begin{pmatrix}a&b\\\\c&d\\end{pmatrix}+" ++
        "\\begin{bmatrix}a&b\\end{bmatrix}+" ++
        "\\begin{Bmatrix}a&b\\end{Bmatrix}+" ++
        "\\begin{vmatrix}a&b\\end{vmatrix}+" ++
        "\\begin{Vmatrix}a&b\\end{Vmatrix}+" ++
        "\\begin{cases}x&x>0\\\\-x&x\\le0\\end{cases}+" ++
        "\\begin{aligned}a&=b\\\\c&=d\\end{aligned}+" ++
        "\\begin{alignedat}{2}a&=b&c&=d\\end{alignedat}+" ++
        "\\begin{split}a&=b\\\\&=c\\end{split}+" ++
        "\\begin{gathered}a+b\\\\c+d\\end{gathered}+" ++
        "\\begin{multline}a+b\\\\c+d\\\\e+f\\end{multline}+" ++
        "\\begin{smallmatrix}a&b\\\\c&d\\end{smallmatrix}";
    var parse_result = try parse(std.testing.allocator, source, .{ .profile = .ams });
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit();
    const tree = switch (result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "(rule ") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "scalar=U+0028") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "scalar=U+007B") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "scalar=U+2016") != null);
    try std.testing.expect(tree.nodeCount() > 200);
}

test "public leaf layout covers numbers flat text and named operators" {
    var parse_result = try parse(
        std.testing.allocator,
        "12+\\text{hi there}+\\operatorname{rank}+\\sin",
        .{},
    );
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    try std.testing.expectEqual(@as(usize, 16), tree.nodeCount());
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "glyph scalar=U+0031") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "glyph scalar=U+0032") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "glyph scalar=U+0020") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "glyph scalar=U+006B") != null);
}

test "public leaf layout represents an empty row" {
    var parse_result = try parse(std.testing.allocator, "", .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var layout_result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer layout_result.deinit();
    const tree = switch (layout_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    try std.testing.expectEqual(@as(usize, 2), tree.nodeCount());
    try std.testing.expectEqual(layout.box.Dimensions.zero, tree.node(tree.root()).?.dimensions);
}

test "macro leaf layout uses expanded text and original source spans" {
    var success_parse = try parseWithMacros(std.testing.allocator, "\\expr", &.{.{
        .name = "expr",
        .replacement = "x+1",
    }}, .{});
    defer success_parse.deinit();
    const success_document = try expectDocument(success_parse);
    var success_result = try layout.layoutAlloc(
        std.testing.allocator,
        &success_document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer success_result.deinit();
    const tree = switch (success_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const boundary = switch (tree.node(tree.root()).?.data) {
        .accessibility_boundary => |value| value,
        else => return error.ExpectedAccessibilityBoundary,
    };
    try std.testing.expectEqual(Span{ .start = 0, .end = 5 }, boundary.span);

    var missing_parse = try parseWithMacros(std.testing.allocator, "\\face", &.{.{
        .name = "face",
        .replacement = "😀",
    }}, .{});
    defer missing_parse.deinit();
    const missing_document = try expectDocument(missing_parse);
    var missing_result = try layout.layoutAlloc(
        std.testing.allocator,
        &missing_document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer missing_result.deinit();
    const failure = switch (missing_result) {
        .failure => |value| value,
        .tree => return error.ExpectedLayoutFailure,
    };
    try std.testing.expectEqual(layout.FailureCode.missing_glyph, failure.code);
    try std.testing.expectEqual(Span{ .start = 0, .end = 5 }, failure.span);
    try std.testing.expectEqual(@as(?u21, 0x1f600), failure.scalar);
}

fn exerciseLayoutAllocationFailures(allocator: Allocator, document: *const Document) !void {
    var result = try layout.layoutAlloc(
        allocator,
        document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit();
    switch (result) {
        .tree => {},
        .failure => return error.UnexpectedLayoutFailure,
    }
}

test "public layout covers scoped alphabets styles sizes colors text and modulo" {
    const source =
        "\\mathrm{x}+\\mathbf{xA1}+\\mathbb{R}+\\mathfrak{g}+" ++
        "\\displaystyle{x}+\\scriptstyle{x}+\\tiny{x}+\\Huge{x}+" ++
        "\\color{red}{x}+\\text{plain text}+\\pmod{n}";
    var parse_result = try parse(std.testing.allocator, source, .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    var result = try layout.layoutAlloc(
        std.testing.allocator,
        &document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit();
    const tree = switch (result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    const output = try layout.debug.renderAlloc(std.testing.allocator, tree);
    defer std.testing.allocator.free(output);
    try std.testing.expect(std.mem.indexOf(u8, output, "alphabet=bold") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "glyph scalar=U+1D431") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "math-style=script") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "math-size=tiny") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "math-size=huge_2") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "color=red") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "text=true") != null);
}

test "explicit layout sizes scale geometry" {
    var tiny_parse = try parse(std.testing.allocator, "\\tiny{x}", .{});
    defer tiny_parse.deinit();
    const tiny_document = try expectDocument(tiny_parse);
    var tiny_result = try layout.layoutAlloc(
        std.testing.allocator,
        &tiny_document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer tiny_result.deinit();
    const tiny_tree = switch (tiny_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };

    var huge_parse = try parse(std.testing.allocator, "\\Huge{x}", .{});
    defer huge_parse.deinit();
    const huge_document = try expectDocument(huge_parse);
    var huge_result = try layout.layoutAlloc(
        std.testing.allocator,
        &huge_document,
        layout.metrics.stix_two_math,
        .{},
    );
    defer huge_result.deinit();
    const huge_tree = switch (huge_result) {
        .tree => |*value| value,
        .failure => return error.UnexpectedLayoutFailure,
    };
    try std.testing.expect(
        huge_tree.node(huge_tree.root()).?.dimensions.advance.raw >
            tiny_tree.node(tiny_tree.root()).?.dimensions.advance.raw,
    );
}

test "public row layout cleans up every allocation failure" {
    var parse_result = try parse(std.testing.allocator, "x+1", .{});
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseLayoutAllocationFailures,
        .{&document},
    );
}

test "public script layout cleans up every allocation failure" {
    var parse_result = try parse(
        std.testing.allocator,
        "x_2^3+\\int\\limits_0^1",
        .{},
    );
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseLayoutAllocationFailures,
        .{&document},
    );
}

test "public fraction and root layout cleans up every allocation failure" {
    var parse_result = try parse(
        std.testing.allocator,
        "\\frac{\\sqrt[3]{x}}{\\binom{n}{k}}^2",
        .{},
    );
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseLayoutAllocationFailures,
        .{&document},
    );
}

test "public stretchy layout cleans up every allocation failure" {
    var parse_result = try parse(
        std.testing.allocator,
        "\\widehat{x+y}+\\overbrace{xxxxxxxxxxxxxxxx}+" ++
            "\\left(\\frac{\\frac{x}{y}}{z}\\right)",
        .{},
    );
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseLayoutAllocationFailures,
        .{&document},
    );
}

test "public table layout cleans up every allocation failure" {
    var parse_result = try parse(
        std.testing.allocator,
        "\\begin{array}{l|cr}a&b&c\\\\xx&y&z\\end{array}+" ++
            "\\begin{multline}a+b\\\\c+d\\\\e+f\\end{multline}",
        .{ .profile = .ams },
    );
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseLayoutAllocationFailures,
        .{&document},
    );
}

test "public scoped presentation layout cleans up every allocation failure" {
    var parse_result = try parse(
        std.testing.allocator,
        "\\mathbf{xA1}",
        .{},
    );
    defer parse_result.deinit();
    const document = try expectDocument(parse_result);
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseLayoutAllocationFailures,
        .{&document},
    );
}

fn exercisePublicAllocationFailures(allocator: Allocator) !void {
    var result = try renderMathMlAlloc(
        allocator,
        "\\left(\\sum_i^n+\\frac{\\alpha}{\\sqrt{x}}\\right)",
        .{ .display_mode = .display_math },
    );
    defer result.deinit(allocator);
}

fn exerciseHtmlAllocationFailures(allocator: Allocator) !void {
    var result = try renderHtmlAlloc(
        allocator,
        "x",
        .{},
        layout.metrics.stix_two_math,
        .{},
    );
    defer result.deinit(allocator);
    switch (result) {
        .output => {},
        .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
    }
}

fn exerciseMacroAllocationFailures(allocator: Allocator) !void {
    var result = try renderMathMlWithMacrosAlloc(allocator, "\\f\\hat\\xi", &.{.{
        .name = "f",
        .replacement = "#1f(#2)",
        .argument_count = 2,
    }}, .{});
    defer result.deinit(allocator);
}

test "one-shot rendering cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exercisePublicAllocationFailures,
        .{},
    );
}

test "one-shot HTML rendering cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseHtmlAllocationFailures,
        .{},
    );
}

test "one-shot macro rendering cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exerciseMacroAllocationFailures,
        .{},
    );
}

test "public contract and internal pipeline load" {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(@import("internal.zig"));
    try std.testing.expectEqualStrings("0.4.0", version);
}

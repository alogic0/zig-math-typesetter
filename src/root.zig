//! Public parsing, normalization, and safe MathML rendering API.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const internal_macro_declarations = @import("macro_declarations.zig");
const internal_macros = @import("macro_expander.zig");
const internal_normalize = @import("normalize.zig");
const internal_parser = @import("parser.zig");
const mathml_renderer = @import("render/mathml.zig");

pub const version = "0.4.0";

pub const diagnostic = @import("diagnostic.zig");
pub const limits = @import("limits.zig");
pub const options = @import("options.zig");
pub const layout = @import("layout/root.zig");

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

    pub fn deinit(document: *Document) void {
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
        .output => |expanded| parsed_result: {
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
                    document.original_source = try allocator.dupe(u8, source);
                    document.original_allocator = allocator;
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

fn exercisePublicAllocationFailures(allocator: Allocator) !void {
    var result = try renderMathMlAlloc(
        allocator,
        "\\left(\\sum_i^n+\\frac{\\alpha}{\\sqrt{x}}\\right)",
        .{ .display_mode = .display_math },
    );
    defer result.deinit(allocator);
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

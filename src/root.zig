//! Public parsing, normalization, and safe MathML rendering API.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const internal_normalize = @import("normalize.zig");
const internal_parser = @import("parser.zig");
const mathml_renderer = @import("render/mathml.zig");

pub const version = "0.1.0";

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

    pub fn deinit(document: *Document) void {
        document.normalized.deinit();
        document.parsed.deinit();
        document.* = undefined;
    }

    pub fn source(document: Document) []const u8 {
        return document.parsed.source();
    }

    pub fn optionsValue(document: Document) Options {
        return document.render_options;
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

/// Copies, parses, and normalizes one delimiter-free expression.
pub fn parse(
    allocator: Allocator,
    source: []const u8,
    parse_options: Options,
) Allocator.Error!ParseResult {
    const parsed_result = try internal_parser.parseAlloc(
        allocator,
        source,
        parse_options.limits,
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
    return switch (parse_result) {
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

test "one-shot rendering cleans up every allocation failure" {
    try std.testing.checkAllAllocationFailures(
        std.testing.allocator,
        exercisePublicAllocationFailures,
        .{},
    );
}

test "public contract and internal pipeline load" {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(@import("internal.zig"));
    try std.testing.expectEqualStrings("0.1.0", version);
}

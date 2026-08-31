const std = @import("std");
const math = @import("math_typesetter");
const support_docs = @import("conformance_options").supported_commands;

const registry = math.test_support.command_registry;

test "every registered command renders and appears in the support contract" {
    for (registry.entries) |entry| {
        const source = try sourceForEntry(std.testing.allocator, entry);
        defer std.testing.allocator.free(source);

        var result = try math.renderMathMlAlloc(std.testing.allocator, source, .{
            .profile = entry.required_profile,
        });
        defer result.deinit(std.testing.allocator);
        const output = switch (result) {
            .output => |value| value,
            .diagnostic => |failure| {
                std.debug.print("command \\{s} returned {s}\n", .{ entry.name, @tagName(failure.code) });
                return error.UnexpectedDiagnostic;
            },
        };
        try expectSafeMathMl(output, .inline_math);

        const marker = try std.fmt.allocPrint(std.testing.allocator, "`\\{s}", .{entry.name});
        defer std.testing.allocator.free(marker);
        if (std.mem.indexOf(u8, support_docs, marker) == null) {
            std.debug.print("support table is missing {s}\n", .{marker});
            return error.UndocumentedCommand;
        }
    }
}

test "reviewed core corpus has stable structures in both styles" {
    const cases = [_]struct {
        source: []const u8,
        fragment: []const u8,
    }{
        .{ .source = "x_1^2 + \\alpha", .fragment = "<msubsup>" },
        .{ .source = "\\frac{x+1}{\\sqrt[3]{y}}", .fragment = "<mroot>" },
        .{ .source = "\\left(\\frac{a}{b}\\right]", .fragment = "<mfrac>" },
        .{ .source = "\\overline{x}+\\underline{y}", .fragment = "<mover>" },
        .{ .source = "\\hat{\\xi}+\\vec{x}+\\ddot{y}", .fragment = "<mi>ξ</mi>" },
        .{ .source = "\\acute a+\\mathring b+\\overleftrightarrow{xy}", .fragment = "stretchy=\"true\">↔" },
        .{ .source = "\\dddot a+\\ddddot b+\\overleftharpoon{xy}+\\overrightharpoon{xy}", .fragment = "stretchy=\"true\">⇀" },
        .{ .source = "\\sin^2 x+\\lim_{x\\to0}", .fragment = "<mi>lim</mi>" },
        .{ .source = "\\operatorname*{argmax}_{x}+\\mathop{F}_n", .fragment = "mathvariant=\"normal\">argmax" },
        .{ .source = "\\overset{n}{x}+\\underset{i}{y}", .fragment = "<munder>" },
        .{ .source = "\\text{speed & distance [m/s]}", .fragment = "speed &amp; distance" },
        .{ .source = "\\mathbf{x}+\\mathbb{R}+\\mathrm{d}", .fragment = "<mi>𝐱</mi>" },
        .{ .source = "\\tiny{x}+\\Huge{y}", .fragment = "mathsize=\"2.49em\"" },
        .{ .source = "\\textcolor{red}{x}+\\color{blue}{y}", .fragment = "mathcolor=\"blue\"" },
        .{ .source = "\\mathfrak{AbRz7}", .fragment = "<mi>𝔄</mi>" },
        .{ .source = "a\\!b\\,c\\:d\\;e\\ f\\quad g\\qquad h", .fragment = "<mspace" },
    };

    for (cases) |case| {
        for ([_]math.DisplayMode{ .inline_math, .display_math }) |display_mode| {
            var result = try math.renderMathMlAlloc(std.testing.allocator, case.source, .{
                .display_mode = display_mode,
            });
            defer result.deinit(std.testing.allocator);
            const output = switch (result) {
                .output => |value| value,
                .diagnostic => return error.UnexpectedDiagnostic,
            };
            try expectSafeMathMl(output, display_mode);
            try std.testing.expect(std.mem.indexOf(u8, output, case.fragment) != null);
        }
    }
}

test "accessible HTML corpus keeps a fixed visual vocabulary and safe MathML" {
    const cases = [_][]const u8{
        "x_1^2+\\frac{a}{b}+\\sqrt{x}",
        "\\widehat{x+y}+\\left(\\frac{a}{b}\\right)",
        "\\mathbf{x}+\\Huge{y}+\\color{purple}{z}",
        "\\text{<script>&}",
    };
    for (cases) |source| {
        var result = try math.renderHtmlAlloc(
            std.testing.allocator,
            source,
            .{},
            math.layout.metrics.stix_two_math,
            .{},
        );
        defer result.deinit(std.testing.allocator);
        const output = switch (result) {
            .output => |value| value,
            .diagnostic, .layout_failure => return error.UnexpectedHtmlFailure,
        };
        try std.testing.expect(std.mem.startsWith(
            u8,
            output,
            "<span class=\"zig-math-composite\"><span class=\"zig-math-html ",
        ));
        try std.testing.expect(std.mem.endsWith(u8, output, "</math></span>"));
        try std.testing.expect(std.mem.indexOf(u8, output, " aria-hidden=\"true\"") != null);
        try std.testing.expect(std.mem.indexOf(u8, output, "<script>") == null);
        try std.testing.expect(std.mem.indexOf(u8, output, "url(") == null);
        try std.testing.expect(std.mem.indexOf(u8, output, "data-") == null);
        try std.testing.expect(std.mem.indexOf(u8, output, "id=\"") == null);

        const math_start = std.mem.indexOf(u8, output, "<math ") orelse
            return error.MissingAccessibleMathMl;
        const math_end_start = std.mem.indexOfPos(u8, output, math_start, "</math>") orelse
            return error.MissingAccessibleMathMl;
        const math_end = math_end_start + "</math>".len;
        try expectSafeMathMl(output[math_start..math_end], .inline_math);
    }
}

test "reviewed AMS table corpus is profile gated and structurally safe" {
    const cases = [_]struct {
        source: []const u8,
        fragment: []const u8,
    }{
        .{ .source = "\\begin{matrix}a&b\\\\c&d\\end{matrix}", .fragment = "<mtable>" },
        .{ .source = "\\begin{pmatrix}a&b\\end{pmatrix}", .fragment = "<mo>(</mo>" },
        .{ .source = "\\begin{bmatrix}a&b\\end{bmatrix}", .fragment = "<mo>[</mo>" },
        .{ .source = "\\begin{Bmatrix}a&b\\end{Bmatrix}", .fragment = "<mo>{</mo>" },
        .{ .source = "\\begin{vmatrix}a&b\\end{vmatrix}", .fragment = "<mo>|</mo>" },
        .{ .source = "\\begin{Vmatrix}a&b\\end{Vmatrix}", .fragment = "<mo>‖</mo>" },
        .{ .source = "\\begin{cases}x&x>0\\\\-x&x\\le0\\end{cases}", .fragment = "</mtable></mrow>" },
        .{ .source = "\\begin{aligned}x&=1\\\\y&=2\\end{aligned}", .fragment = "columnalign=\"right\"" },
        .{ .source = "\\begin{alignedat}{2}x&=1&y&=2\\end{alignedat}", .fragment = "columnalign=\"left\"" },
        .{ .source = "\\begin{array}{lcr}a&b&c\\end{array}", .fragment = "columnalign=\"right\"" },
        .{ .source = "\\begin{array}{l|r}a&b\\end{array}", .fragment = "columnlines=\"solid\"" },
        .{ .source = "\\begin{gathered}x=1\\\\y=2\\end{gathered}", .fragment = "<mtable>" },
        .{ .source = "\\begin{multline}x=1\\\\y=2\\end{multline}", .fragment = "columnalign=\"left\"" },
        .{ .source = "\\begin{split}x&=1\\\\y&=2\\end{split}", .fragment = "columnalign=\"right\"" },
        .{ .source = "\\begin{smallmatrix}a&b\\\\c&d\\end{smallmatrix}", .fragment = "<mtable>" },
    };

    for (cases) |case| {
        var core = try math.renderMathMlAlloc(std.testing.allocator, case.source, .{});
        defer core.deinit(std.testing.allocator);
        try expectDiagnostic(core, .unknown_command);

        var ams = try math.renderMathMlAlloc(std.testing.allocator, case.source, .{
            .profile = .ams,
        });
        defer ams.deinit(std.testing.allocator);
        const output = switch (ams) {
            .output => |value| value,
            .diagnostic => return error.UnexpectedDiagnostic,
        };
        try expectSafeMathMl(output, .inline_math);
        try std.testing.expect(std.mem.indexOf(u8, output, case.fragment) != null);
    }
}

test "AMS environment diagnostics and limits remain bounded" {
    const invalid = [_]struct {
        source: []const u8,
        code: math.DiagnosticCode,
    }{
        .{ .source = "\\begin{unknown}x\\end{unknown}", .code = .unknown_environment },
        .{ .source = "\\begin{matrix}x", .code = .unclosed_environment },
        .{ .source = "\\begin{matrix}x\\end{cases}", .code = .mismatched_environment },
    };
    for (invalid) |case| {
        var result = try math.renderMathMlAlloc(std.testing.allocator, case.source, .{
            .profile = .ams,
        });
        defer result.deinit(std.testing.allocator);
        try expectDiagnostic(result, case.code);
    }

    var row_limit = try math.renderMathMlAlloc(
        std.testing.allocator,
        "\\begin{matrix}a\\\\b\\end{matrix}",
        .{ .profile = .ams, .limits = .{ .max_matrix_rows = 1 } },
    );
    defer row_limit.deinit(std.testing.allocator);
    try expectDiagnostic(row_limit, .too_many_matrix_rows);

    var column_limit = try math.renderMathMlAlloc(
        std.testing.allocator,
        "\\begin{matrix}a&b\\end{matrix}",
        .{ .profile = .ams, .limits = .{ .max_matrix_columns = 1 } },
    );
    defer column_limit.deinit(std.testing.allocator);
    try expectDiagnostic(column_limit, .too_many_matrix_columns);
}

test "hostile source remains escaped or returns a bounded diagnostic" {
    const cases = [_][]const u8{
        "\\text{<script>alert(&quot;owned&quot;)</script>}",
        "\\text{\"'&<>}",
        "\\unknown{<img src=x onerror=alert(1)>}",
        "{{{{{{{{{{{{{{{{x}}}}}}}}}}}}}}}}",
        "x^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^y",
        "\\left(\\left[\\left\\{x\\right\\}\\right]\\right)",
        "\\frac{\\frac{\\frac{x}{y}}{z}}{w}",
        "\\sqrt[\\sqrt[\\sqrt[2]{3}]{4}]{5}",
        "\\text{% _ ^ & [ ] \\}",
        "\\right)",
        "\\left(never closed",
    };

    for (cases) |source| try expectBoundedResult(source);

    const invalid_utf8 = [_]u8{ 0xf0, 0x28, 0x8c, 0x28 };
    var invalid_result = try math.renderMathMlAlloc(std.testing.allocator, &invalid_utf8, .{});
    defer invalid_result.deinit(std.testing.allocator);
    try expectDiagnostic(invalid_result, .invalid_utf8);

    var source_limit = try math.renderMathMlAlloc(std.testing.allocator, "abcd", .{
        .limits = .{ .max_source_bytes = 3 },
    });
    defer source_limit.deinit(std.testing.allocator);
    try expectDiagnostic(source_limit, .source_too_long);

    var token_limit = try math.renderMathMlAlloc(std.testing.allocator, "x+y", .{
        .limits = .{ .max_tokens = 3 },
    });
    defer token_limit.deinit(std.testing.allocator);
    try expectDiagnostic(token_limit, .too_many_tokens);

    var node_limit = try math.renderMathMlAlloc(std.testing.allocator, "x+y", .{
        .limits = .{ .max_nodes = 2 },
    });
    defer node_limit.deinit(std.testing.allocator);
    try expectDiagnostic(node_limit, .too_many_nodes);

    var nesting_limit = try math.renderMathMlAlloc(std.testing.allocator, "{{x}}", .{
        .limits = .{ .max_nesting_depth = 1 },
    });
    defer nesting_limit.deinit(std.testing.allocator);
    try expectDiagnostic(nesting_limit, .nesting_too_deep);
}

test "caller macros remain safe bounded and source mapped" {
    const definitions = [_]math.MacroDefinition{.{
        .name = "f",
        .replacement = "#1f(#2)",
        .argument_count = 2,
    }};
    var rendered = try math.renderMathMlWithMacrosAlloc(
        std.testing.allocator,
        "\\f\\hat\\xi",
        &definitions,
        .{},
    );
    defer rendered.deinit(std.testing.allocator);
    const output = switch (rendered) {
        .output => |value| value,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    try expectSafeMathMl(output, .inline_math);
    try std.testing.expect(std.mem.indexOf(u8, output, "<mover><mi>f</mi><mo>^</mo></mover>") != null);

    var escaped = try math.renderMathMlWithMacrosAlloc(
        std.testing.allocator,
        "\\safe{<script>&}",
        &.{.{ .name = "safe", .replacement = "\\text{#1}", .argument_count = 1 }},
        .{},
    );
    defer escaped.deinit(std.testing.allocator);
    const escaped_output = switch (escaped) {
        .output => |value| value,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    try expectSafeMathMl(escaped_output, .inline_math);
    try std.testing.expect(std.mem.indexOf(u8, escaped_output, "&lt;script&gt;&amp;") != null);

    var mapped = try math.parseWithMacros(std.testing.allocator, "a+\\bad", &.{.{
        .name = "bad",
        .replacement = "\\notRegistered",
    }}, .{});
    defer mapped.deinit();
    const failure = switch (mapped) {
        .diagnostic => |value| value,
        .document => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(math.DiagnosticCode.unknown_command, failure.code);
    try std.testing.expectEqual(math.Span{ .start = 2, .end = 6 }, failure.span);

    var recursive_session = try math.MacroSession.init(std.testing.allocator, &.{.{
        .name = "loop",
        .replacement = "\\loop",
    }}, .{});
    defer recursive_session.deinit();
    var recursive = try recursive_session.parse(std.testing.allocator, "\\loop", .{
        .limits = .{ .max_macro_depth = 4 },
    });
    defer recursive.deinit();
    try std.testing.expectEqual(
        math.DiagnosticCode.macro_recursion_too_deep,
        switch (recursive) {
            .diagnostic => |value| value.code,
            .document => return error.ExpectedDiagnostic,
        },
    );
}

test "declaration buffers create safe bounded macro sessions" {
    var declaration_result = try math.parseMacroDeclarationsAlloc(
        std.testing.allocator,
        \\% Portable declarations
        \\\newcommand{\safe}[1]{\text{#1}}
        \\\newcommand{\f}[2]{#1f(#2)}
    ,
        .{},
    );
    defer declaration_result.deinit();
    const definitions = switch (declaration_result) {
        .declarations => |declarations| declarations.definitions,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    var session = try math.MacroSession.init(std.testing.allocator, definitions, .{});
    defer session.deinit();
    var rendered = try session.renderMathMlAlloc(
        std.testing.allocator,
        "\\f{x}{y}+\\safe{<script>&}",
        .{},
    );
    defer rendered.deinit(std.testing.allocator);
    const output = switch (rendered) {
        .output => |value| value,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    try expectSafeMathMl(output, .inline_math);
    try std.testing.expect(std.mem.indexOf(u8, output, "&lt;script&gt;&amp;") != null);

    var malformed = try math.parseMacroDeclarationsAlloc(
        std.testing.allocator,
        "\\newcommand{x}{x}",
        .{},
    );
    defer malformed.deinit();
    const failure = switch (malformed) {
        .diagnostic => |value| value,
        .declarations => return error.ExpectedDiagnostic,
    };
    try std.testing.expectEqual(
        math.MacroDeclarationDiagnosticCode.expected_macro_name,
        failure.code,
    );
    try std.testing.expectEqual(math.Span{ .start = 11, .end = 12 }, failure.span);

    var collision_result = try math.parseMacroDeclarationsAlloc(
        std.testing.allocator,
        "\\newcommand{\\frac}[2]{#1/#2}",
        .{},
    );
    defer collision_result.deinit();
    const collision_definitions = switch (collision_result) {
        .declarations => |declarations| declarations.definitions,
        .diagnostic => return error.UnexpectedDiagnostic,
    };
    try std.testing.expectError(
        error.BuiltInRedefinition,
        math.MacroSession.init(std.testing.allocator, collision_definitions, .{}),
    );
}

test "deterministic arbitrary-input regression corpus terminates safely" {
    const alphabet = "abcXYZ019{}[]_^+-*/=<>|,.;!?% \\&\n";
    var state: u64 = 0x6a09e667f3bcc909;
    var source: [160]u8 = undefined;

    for (0..1024) |_| {
        state = nextState(state);
        const length: usize = @intCast(state % source.len);
        for (source[0..length]) |*byte| {
            state = nextState(state);
            byte.* = alphabet[@intCast(state % alphabet.len)];
        }
        try expectBoundedResult(source[0..length]);
    }
}

fn sourceForEntry(allocator: std.mem.Allocator, entry: registry.Entry) ![]u8 {
    return switch (entry.action) {
        .symbol, .named_operator, .spacing => std.fmt.allocPrint(allocator, "\\{s}", .{entry.name}),
        .accent => std.fmt.allocPrint(allocator, "\\{s}{{x}}", .{entry.name}),
        .math_alphabet => std.fmt.allocPrint(allocator, "\\{s}{{Ax1}}", .{entry.name}),
        .math_style => std.fmt.allocPrint(allocator, "\\{s}{{x}}", .{entry.name}),
        .math_size => std.fmt.allocPrint(allocator, "\\{s}{{x}}", .{entry.name}),
        .math_color => std.fmt.allocPrint(allocator, "\\{s}{{red}}{{x}}", .{entry.name}),
        .limit_modifier => std.fmt.allocPrint(allocator, "\\sum\\{s}_i", .{entry.name}),
        .fraction => std.fmt.allocPrint(allocator, "\\{s}{{x}}{{y}}", .{entry.name}),
        .square_root => allocator.dupe(u8, "\\sqrt[3]{x}"),
        .text => allocator.dupe(u8, "\\text{plain text}"),
        .operator_name => allocator.dupe(u8, "\\operatorname{rank}"),
        .math_operator => allocator.dupe(u8, "\\mathop{x}"),
        .parenthesized_modulo => allocator.dupe(u8, "\\pmod{n}"),
        .substack => allocator.dupe(u8, "\\substack{i=0\\\\j<n}"),
        .overline => allocator.dupe(u8, "\\overline{x}"),
        .underline => allocator.dupe(u8, "\\underline{x}"),
        .overbrace => allocator.dupe(u8, "\\overbrace{x}"),
        .underbrace => allocator.dupe(u8, "\\underbrace{x}"),
        .overset => allocator.dupe(u8, "\\overset{n}{x}"),
        .underset => allocator.dupe(u8, "\\underset{i}{x}"),
        .left_fence, .right_fence => allocator.dupe(u8, "\\left(x\\right)"),
        .begin_environment, .end_environment => allocator.dupe(
            u8,
            "\\begin{matrix}a&b\\\\c&d\\end{matrix}",
        ),
        .relax => allocator.dupe(u8, "\\relax"),
    };
}

fn expectBoundedResult(source: []const u8) !void {
    var result = try math.renderMathMlAlloc(std.testing.allocator, source, .{
        .limits = .{
            .max_source_bytes = 160,
            .max_tokens = 160,
            .max_nodes = 96,
            .max_nesting_depth = 16,
        },
    });
    defer result.deinit(std.testing.allocator);
    switch (result) {
        .output => |output| try expectSafeMathMl(output, .inline_math),
        .diagnostic => |failure| try std.testing.expect(failure.span.end <= source.len),
    }
}

fn expectDiagnostic(result: math.RenderResult, expected: math.DiagnosticCode) !void {
    switch (result) {
        .diagnostic => |failure| try std.testing.expectEqual(expected, failure.code),
        .output => return error.ExpectedDiagnostic,
    }
}

fn expectSafeMathMl(output: []const u8, display_mode: math.DisplayMode) !void {
    const root = switch (display_mode) {
        .inline_math => "<math class=\"zig-math\" display=\"inline\">",
        .display_math => "<math class=\"zig-math\" display=\"block\">",
    };
    try std.testing.expect(std.mem.startsWith(u8, output, root));
    try std.testing.expect(std.mem.endsWith(u8, output, "</math>"));

    var index: usize = 0;
    while (index < output.len) {
        if (output[index] == '<') {
            const end = std.mem.indexOfScalarPos(u8, output, index, '>') orelse
                return error.UnclosedOutputTag;
            try expectAllowedTag(output[index + 1 .. end]);
            index = end + 1;
            continue;
        }
        if (output[index] == '&') {
            const entity = allowedEntityAt(output[index..]) orelse return error.UnescapedOutputText;
            index += entity;
            continue;
        }
        index += 1;
    }
}

fn expectAllowedTag(tag: []const u8) !void {
    if (std.mem.eql(u8, tag, "math class=\"zig-math\" display=\"inline\"") or
        std.mem.eql(u8, tag, "math class=\"zig-math\" display=\"block\"") or
        std.mem.eql(u8, tag, "/math")) return;

    const plain_tags = [_][]const u8{
        "mrow", "mi",     "mn",      "mo",     "mtext", "mfrac",      "msqrt",  "mroot",
        "msub", "msup",   "msubsup", "munder", "mover", "munderover", "mtable", "mtr",
        "mtd",  "mstyle",
    };
    for (plain_tags) |name| {
        if (std.mem.eql(u8, tag, name)) return;
        if (tag.len == name.len + 1 and tag[0] == '/' and
            std.mem.eql(u8, tag[1..], name)) return;
    }

    if (std.mem.eql(u8, tag, "mtd columnalign=\"right\"") or
        std.mem.eql(u8, tag, "mtd columnalign=\"left\"")) return;
    const column_lines_prefix = "mtable columnlines=\"";
    if (std.mem.startsWith(u8, tag, column_lines_prefix) and std.mem.endsWith(u8, tag, "\"")) {
        const value = tag[column_lines_prefix.len .. tag.len - 1];
        var tokens = std.mem.splitScalar(u8, value, ' ');
        var count: usize = 0;
        while (tokens.next()) |token| {
            if (token.len == 0 or
                (!std.mem.eql(u8, token, "solid") and !std.mem.eql(u8, token, "none"))) break;
            count += 1;
        } else if (count > 0 and count < 64) return;
    }
    if (std.mem.eql(u8, tag, "mi mathvariant=\"normal\"")) return;
    if (std.mem.eql(u8, tag, "mfrac displaystyle=\"true\"") or
        std.mem.eql(u8, tag, "mfrac displaystyle=\"false\"") or
        std.mem.eql(u8, tag, "mfrac linethickness=\"0\"")) return;
    if (std.mem.eql(u8, tag, "mover accent=\"true\"") or
        std.mem.eql(u8, tag, "munder accentunder=\"true\"") or
        std.mem.eql(u8, tag, "mo stretchy=\"true\"")) return;
    if (std.mem.eql(u8, tag, "mstyle displaystyle=\"true\" scriptlevel=\"0\"") or
        std.mem.eql(u8, tag, "mstyle displaystyle=\"false\" scriptlevel=\"0\"") or
        std.mem.eql(u8, tag, "mstyle displaystyle=\"false\" scriptlevel=\"1\"") or
        std.mem.eql(u8, tag, "mstyle displaystyle=\"false\" scriptlevel=\"2\"")) return;
    const math_size_prefix = "mstyle mathsize=\"";
    if (std.mem.startsWith(u8, tag, math_size_prefix) and std.mem.endsWith(u8, tag, "\"")) {
        const value = tag[math_size_prefix.len .. tag.len - 1];
        for ([_][]const u8{
            "0.5em", "0.7em",  "0.8em",  "0.85em", "1em",
            "1.2em", "1.44em", "1.73em", "2.07em", "2.49em",
        }) |allowed| if (std.mem.eql(u8, value, allowed)) return;
    }
    const math_color_prefix = "mstyle mathcolor=\"";
    if (std.mem.startsWith(u8, tag, math_color_prefix) and std.mem.endsWith(u8, tag, "\"")) {
        const value = tag[math_color_prefix.len .. tag.len - 1];
        for ([_][]const u8{
            "black",   "white",  "red",  "green",  "blue",   "cyan",
            "magenta", "yellow", "gray", "orange", "purple", "brown",
        }) |allowed| if (std.mem.eql(u8, value, allowed)) return;
    }

    const prefix = "mspace width=\"";
    if (std.mem.startsWith(u8, tag, prefix) and std.mem.endsWith(u8, tag, "\"/")) {
        const width = tag[prefix.len .. tag.len - 2];
        for ([_][]const u8{
            "-0.1667em", "0.1667em", "0.2222em", "0.2778em", "0.3333em", "1em", "2em",
        }) |allowed| if (std.mem.eql(u8, width, allowed)) return;
    }
    return error.UnsafeOutputTag;
}

fn allowedEntityAt(value: []const u8) ?usize {
    for ([_][]const u8{ "&amp;", "&lt;", "&gt;", "&quot;", "&apos;" }) |entity| {
        if (std.mem.startsWith(u8, value, entity)) return entity.len;
    }
    return null;
}

fn nextState(state: u64) u64 {
    var value = state;
    value ^= value << 13;
    value ^= value >> 7;
    value ^= value << 17;
    return value;
}

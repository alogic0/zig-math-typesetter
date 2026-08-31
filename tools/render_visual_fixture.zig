//! Generates the browser regression document through the public HTML backend.

const std = @import("std");
const math = @import("math_typesetter");

const Fixture = struct {
    source: []const u8,
    profile: math.Profile = .core,
    display: math.DisplayMode = .display_math,
    inline_context: bool = false,
};

const fixtures = [_]Fixture{
    .{ .source = "x_2^3+\\int\\limits_0^1" },
    .{
        .source = "\\frac{\\sqrt[3]{x+y}}{\\binom{n}{k}}",
        .display = .inline_math,
        .inline_context = true,
    },
    .{ .source = "\\widehat{x+y}+\\overleftrightarrow{AB}+\\overbrace{a+b+c}" },
    .{ .source = "\\left(\\frac{\\frac{x}{y}}{z}\\right]" },
    .{ .source = "\\mathbf{x}+\\mathbb{R}+\\mathfrak{g}+\\Huge{Z}+\\color{purple}{q}" },
    .{ .source = "\\text{speed & distance [m/s]}" },
    .{ .source = "\\begin{array}{l|cr}a&b&c\\\\xx&y&z\\end{array}", .profile = .ams },
    .{ .source = "\\begin{pmatrix}a&b\\\\c&d\\end{pmatrix}", .profile = .ams },
    .{ .source = "\\begin{cases}x&x>0\\\\-x&x\\le0\\end{cases}", .profile = .ams },
    .{
        .source = "\\begin{aligned}a&=b+c\\\\\\operatorname*{argmax}_{x\\in X}\\\\\\mathop{F}_n\\\\\\mathop{G}\\nolimits_k\\end{aligned}",
        .profile = .ams,
    },
    .{ .source = "\\begin{multline}a+b+c+d\\\\e+f\\\\g+h+i\\end{multline}", .profile = .ams },
};

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len != 2) return error.InvalidArguments;

    var output: std.Io.Writer.Allocating = .init(allocator);
    defer output.deinit();
    const writer = &output.writer;
    try writer.writeAll(
        "<!doctype html><html><head><meta charset=\"utf-8\">" ++
            "<meta name=\"viewport\" content=\"width=device-width\">" ++
            "<style>",
    );
    try writer.writeAll(math.html.stylesheet);
    try writer.writeAll(
        "body{margin:24px;background:#fff;color:#111;font:16px system-ui}" ++
            "h1{font-size:20px}.grid{display:grid;grid-template-columns:1fr 1fr;gap:18px}" ++
            ".theme{border:1px solid #888;padding:14px;min-width:0}" ++
            ".dark{background:#171717;color:#f4f4f4}.contrast{background:#000;color:#ff0}" ++
            ".fixture{border-bottom:1px dotted currentColor;padding:10px 0;overflow:auto}" ++
            ".small{font-size:12px}.large{font-size:28px}" ++
            "</style></head><body><h1>Zig Math HTML visual corpus</h1><div class=\"grid\">",
    );
    for ([_][]const u8{ "theme", "theme dark", "theme contrast", "theme large" }) |theme| {
        try writer.print("<section class=\"{s}\">", .{theme});
        for (fixtures) |fixture| {
            var rendered = try math.renderHtmlAlloc(
                allocator,
                fixture.source,
                .{ .profile = fixture.profile, .display_mode = fixture.display },
                math.layout.metrics.stix_two_math,
                .{},
            );
            defer rendered.deinit(allocator);
            const html = switch (rendered) {
                .output => |value| value,
                .diagnostic, .layout_failure => return error.UnexpectedFixtureFailure,
            };
            try writer.writeAll("<div class=\"fixture\">");
            if (fixture.inline_context) try writer.writeAll("before ");
            try writer.writeAll(html);
            if (fixture.inline_context) try writer.writeAll(" after");
            try writer.writeAll("</div>");
        }
        try writer.writeAll("</section>");
    }
    try writer.writeAll("</div></body></html>");

    const file = try std.Io.Dir.cwd().createFile(init.io, args[1], .{ .truncate = true });
    defer file.close(init.io);
    var file_buffer: [4096]u8 = undefined;
    var file_writer = file.writer(init.io, &file_buffer);
    try file_writer.interface.writeAll(output.written());
    try file_writer.interface.flush();
}

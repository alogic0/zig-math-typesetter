const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 3) return fail(init, "usage: check-wasm-size PATH BASELINE\n       check-wasm-size --write PATH", .{});
    if (std.mem.eql(u8, args[1], "--write")) {
        var buffer: [64]u8 = undefined;
        var stdout = std.Io.File.stdout().writer(init.io, &buffer);
        try stdout.interface.print("{d}\n", .{fileSize(init, args[2]) catch return fail(init, "cannot inspect {s}", .{args[2]})});
        return stdout.interface.flush();
    }
    const actual = fileSize(init, args[1]) catch return fail(init, "cannot inspect {s}", .{args[1]});
    const text = std.Io.Dir.cwd().readFileAlloc(init.io, args[2], init.gpa, .limited(128)) catch
        return fail(init, "cannot read {s}", .{args[2]});
    defer init.gpa.free(text);
    const baseline = std.fmt.parseInt(u64, std.mem.trim(u8, text, " \t\r\n"), 10) catch
        return fail(init, "invalid baseline {s}", .{args[2]});
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    try writeReport(&stdout.interface, actual, baseline);
    try stdout.interface.flush();
    if (actual != baseline) return fail(
        init,
        "layout Wasm changed by {d} bytes; review and run ./build.sh -Doptimize=ReleaseSmall update-layout-wasm-size",
        .{@as(i128, actual) - baseline},
    );
}

fn fileSize(init: std.process.Init, path: []const u8) !u64 {
    const file = try std.Io.Dir.cwd().openFile(init.io, path, .{});
    defer file.close(init.io);
    return (try file.stat(init.io)).size;
}

fn writeReport(writer: *std.Io.Writer, actual: u64, baseline: u64) std.Io.Writer.Error!void {
    try writer.print("layout Wasm: {d} bytes (baseline {d}, change {d} bytes)\n", .{
        actual,
        baseline,
        @as(i128, actual) - baseline,
    });
}

fn fail(init: std.process.Init, comptime format: []const u8, args: anytype) noreturn {
    var buffer: [512]u8 = undefined;
    var stderr = std.Io.File.stderr().writer(init.io, &buffer);
    stderr.interface.print("check-wasm-size: " ++ format ++ "\n", args) catch {};
    stderr.interface.flush() catch {};
    std.process.exit(1);
}

test "size reports show signed deltas" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeReport(&output.writer, 120, 100);
    try std.testing.expectEqualStrings(
        "layout Wasm: 120 bytes (baseline 100, change 20 bytes)\n",
        output.written(),
    );
}

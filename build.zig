const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const math_typesetter = b.addModule("math_typesetter", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run math typesetter tests");
    test_step.dependOn(&run_tests.step);

    var support_file = b.root.openFile(
        b.graph.io,
        "docs/SUPPORTED_COMMANDS.md",
        .{ .mode = .read_only },
    ) catch @panic("unable to open docs/SUPPORTED_COMMANDS.md");
    defer support_file.close(b.graph.io);
    var support_reader = support_file.reader(b.graph.io, &.{});
    const support_markdown = support_reader.interface.allocRemaining(
        b.allocator,
        .limited(1024 * 1024),
    ) catch @panic("unable to read docs/SUPPORTED_COMMANDS.md");
    const conformance_options = b.addOptions();
    conformance_options.addOption([]const u8, "supported_commands", support_markdown);
    const generated_options = b.addWriteFiles().add(
        "conformance_options.zig",
        conformance_options.contents.items,
    );

    const conformance_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/conformance.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "math_typesetter", .module = math_typesetter },
                .{
                    .name = "conformance_options",
                    .module = b.createModule(.{ .root_source_file = generated_options }),
                },
            },
        }),
    });
    const run_conformance = b.addRunArtifact(conformance_tests);
    test_step.dependOn(&run_conformance.step);
    const conformance_step = b.step(
        "conformance",
        "Run the core compatibility, hostile-input, and output-contract corpus",
    );
    conformance_step.dependOn(&run_conformance.step);

    const wasm_target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
    });
    const wasm_math_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = wasm_target,
        .optimize = optimize,
    });
    const wasm_check = b.addExecutable(.{
        .name = "math-typesetter-wasm-check",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/wasm_check.zig"),
            .target = wasm_target,
            .optimize = optimize,
            .imports = &.{.{
                .name = "math_typesetter",
                .module = wasm_math_module,
            }},
        }),
    });
    wasm_check.entry = .disabled;
    const wasm_internal_check = b.addExecutable(.{
        .name = "math-typesetter-internal-wasm-check",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/wasm_internal_check.zig"),
            .target = wasm_target,
            .optimize = optimize,
            .imports = &.{.{
                .name = "math_typesetter_internal",
                .module = b.createModule(.{
                    .root_source_file = b.path("src/internal.zig"),
                    .target = wasm_target,
                    .optimize = optimize,
                }),
            }},
        }),
    });
    wasm_internal_check.entry = .disabled;
    const wasm_check_step = b.step(
        "check-wasm",
        "Compile public and internal package paths for wasm32-freestanding",
    );
    wasm_check_step.dependOn(&wasm_check.step);
    wasm_check_step.dependOn(&wasm_internal_check.step);
}

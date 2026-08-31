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

    const font_generator_test_module = b.createModule(.{
        .root_source_file = b.path("tools/generate_font_metrics.zig"),
        .target = target,
        .optimize = optimize,
    });
    font_generator_test_module.addImport("metric_types", b.createModule(.{
        .root_source_file = b.path("src/assets/metrics/types.zig"),
        .target = target,
        .optimize = optimize,
    }));
    font_generator_test_module.addImport("command_registry", b.createModule(.{
        .root_source_file = b.path("src/command_registry.zig"),
        .target = target,
        .optimize = optimize,
    }));
    const font_generator_tests = b.addTest(.{ .root_module = font_generator_test_module });
    const run_font_generator_tests = b.addRunArtifact(font_generator_tests);
    test_step.dependOn(&run_font_generator_tests.step);

    const metric_asset_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/assets/metrics/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_metric_asset_tests = b.addRunArtifact(metric_asset_tests);
    test_step.dependOn(&run_metric_asset_tests.step);

    const font_asset_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/assets/fonts/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_step.dependOn(&b.addRunArtifact(font_asset_tests).step);

    const size_checker_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/check_wasm_size.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    test_step.dependOn(&b.addRunArtifact(size_checker_tests).step);

    const font_generator_module = b.createModule(.{
        .root_source_file = b.path("tools/generate_font_metrics.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    });
    font_generator_module.addImport("metric_types", b.createModule(.{
        .root_source_file = b.path("src/assets/metrics/types.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }));
    font_generator_module.addImport("command_registry", b.createModule(.{
        .root_source_file = b.path("src/command_registry.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }));
    const font_generator = b.addExecutable(.{
        .name = "generate-font-metrics",
        .root_module = font_generator_module,
    });
    const run_font_generator = b.addRunArtifact(font_generator);
    const font_file = b.option(
        []const u8,
        "font-file",
        "Path to the pinned STIXTwoMath-Regular.ttf",
    );
    const font_output = b.option(
        []const u8,
        "font-output",
        "Generated Zig metric-table path",
    ) orelse "src/assets/metrics/stix_two_math.zig";
    if (font_file) |path| {
        run_font_generator.addArg(path);
        run_font_generator.addArg(font_output);
    }
    const generate_font_metrics = b.step(
        "generate-font-metrics",
        "Generate metrics (requires -Dfont-file=...)",
    );
    generate_font_metrics.dependOn(&run_font_generator.step);

    const visual_fixture = b.addExecutable(.{
        .name = "render-visual-fixture",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/render_visual_fixture.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
            .imports = &.{.{ .name = "math_typesetter", .module = math_typesetter }},
        }),
    });
    const run_visual_fixture = b.addRunArtifact(visual_fixture);
    run_visual_fixture.addArg(b.option(
        []const u8,
        "visual-output",
        "Browser visual fixture output path",
    ) orelse "/tmp/zig-math-typesetter-visual-fixture.html");
    const visual_fixture_step = b.step("visual-fixture", "Render the browser regression fixture");
    visual_fixture_step.dependOn(&run_visual_fixture.step);

    const conformance_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/conformance.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "math_typesetter", .module = math_typesetter },
                .{
                    .name = "conformance_options",
                    .module = b.createModule(.{
                        .root_source_file = b.path("conformance_options.zig"),
                    }),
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
    const wasm_layout_root = b.createModule(.{
        .root_source_file = b.path("tools/layout_wasm_check.zig"),
        .target = wasm_target,
        .optimize = optimize,
        .imports = &.{.{
            .name = "math_typesetter",
            .module = wasm_math_module,
        }},
    });
    wasm_layout_root.export_symbol_names = &.{
        "mathLayoutMetricProbe",
        "mathLayoutUnitProbe",
        "mathLayoutBoxProbe",
        "mathSemanticLayoutProbe",
        "mathTableLayoutProbe",
        "mathScopedLayoutProbe",
        "mathHtmlRenderProbe",
    };
    const wasm_layout_check = b.addExecutable(.{
        .name = "math-typesetter-layout-wasm-check",
        .root_module = wasm_layout_root,
    });
    wasm_layout_check.entry = .disabled;
    const wasm_check_step = b.step(
        "check-wasm",
        "Compile public and internal package paths for wasm32-freestanding",
    );
    wasm_check_step.dependOn(&wasm_check.step);
    wasm_check_step.dependOn(&wasm_internal_check.step);
    wasm_check_step.dependOn(&wasm_layout_check.step);

    const size_checker = b.addExecutable(.{
        .name = "check-wasm-size",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/check_wasm_size.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    const run_size_checker = b.addRunArtifact(size_checker);
    run_size_checker.addFileArg(wasm_layout_check.getEmittedBin());
    run_size_checker.addFileArg(b.path("tools/layout_wasm_size.txt"));
    const size_step = b.step(
        "check-layout-wasm-size",
        "Compare ReleaseSmall layout Wasm with its checked-in baseline",
    );
    size_step.dependOn(&run_size_checker.step);

    const write_size = b.addRunArtifact(size_checker);
    write_size.addArg("--write");
    write_size.addFileArg(wasm_layout_check.getEmittedBin());
    const generated_baseline = write_size.captureStdOut(.{});
    const update_baseline = b.addUpdateSourceFiles();
    update_baseline.addCopyFileToSource(generated_baseline, "tools/layout_wasm_size.txt");
    const update_size_step = b.step(
        "update-layout-wasm-size",
        "Update the reviewed ReleaseSmall layout Wasm baseline",
    );
    update_size_step.dependOn(&update_baseline.step);
}

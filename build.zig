const std = @import("std");

// fgo-next 后端构建脚本。
//
// 常用命令：
//   zig build                    # 构建 fgo-server
//   zig build run -- -addr 127.0.0.1:60715
//   zig build test               # 运行测试
//   zig build -Doptimize=ReleaseFast -Dort=true   # Phase 6 起链接 ONNX Runtime
//   zig build -Dopencv=true                        # 额外装入裁剪 OpenCV shim DLL 到 zig-out/bin
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // -Dort：Phase 6 前只是占位开关，打开后 ort.zig 仍为空实现，Phase 0 探针后填绑定。
    const enable_ort = b.option(bool, "ort", "LINK ONNX Runtime (Phase 6)") orelse false;
    // -Dopencv：裁剪静态 OpenCV shim（third_party/opencv-shim/prebuilt，约 5.4 MB）。
    // 运行时动态加载、缺失时自动回退纯 Zig 实现，故链接期不需要它；
    // 该开关只决定是否把 DLL 装进安装目录（见 src/opencv_shim.zig）。
    const enable_opencv = b.option(bool, "opencv", "Install trimmed OpenCV shim DLL next to fgo-server") orelse false;
    const build_options = b.addOptions();
    build_options.addOption(bool, "ort", enable_ort);
    build_options.addOption(bool, "opencv", enable_opencv);

    const mod = b.addModule("fgo_next", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    mod.addOptions("build_options", build_options);
    // vendored stb_image_write（预览帧 JPEG 编码，见 third_party/README.md）
    mod.addIncludePath(b.path("third_party"));
    mod.addCSourceFile(.{ .file = b.path("third_party/stb_image_write_impl.c"), .flags = &.{} });
    mod.link_libc = true;

    const exe = b.addExecutable(.{
        .name = "fgo-server",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "fgo_next", .module = mod },
            },
        }),
    });
    exe.root_module.addOptions("build_options", build_options);
    exe.root_module.addIncludePath(b.path("third_party"));
    exe.root_module.addCSourceFile(.{ .file = b.path("third_party/stb_image_write_impl.c"), .flags = &.{} });
    exe.root_module.link_libc = true;

    b.installArtifact(exe);

    if (enable_opencv) {
        const install_shim = b.addInstallFile(
            b.path("third_party/opencv-shim/prebuilt/fgo_opencv_shim.dll"),
            "bin/fgo_opencv_shim.dll",
        );
        b.getInstallStep().dependOn(&install_shim.step);
    }

    const run_step = b.step("run", "Run fgo-server");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const mod_tests = b.addTest(.{ .root_module = mod });
    const run_mod_tests = b.addRunArtifact(mod_tests);
    const exe_tests = b.addTest(.{ .root_module = exe.root_module });
    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);
}

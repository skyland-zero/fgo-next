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
    // 识别/缩放/裁剪运行时不回退纯 Zig，故默认安装（-Dopencv=false 仅用于无识别构建）。
    // 该开关只决定是否把 DLL 装进安装目录（见 src/opencv_shim.zig）。
    const enable_opencv = b.option(bool, "opencv", "Install trimmed OpenCV shim DLL next to fgo-server") orelse true;
    // -Dstrip：剥离调试符号（默认 false；Debug 模式保留错误信息与栈回溯）。
    const strip = b.option(bool, "strip", "Strip debug symbols") orelse false;
    // -Dno-llvm：Debug 模式改用 Zig 自研后端（~1.2s 极速编，但 Windows COFF 暂不生成 PDB 行号）。
    const no_llvm = b.option(bool, "no-llvm", "Use Zig self-hosted backend in Debug (~1.2s, no PDB line info)") orelse false;
    // dev-mcp / dev-server 默认用自研后端换编译速度；需要 PDB/行号排查崩溃时传 -Ddev_llvm=true。
    const dev_llvm = b.option(bool, "dev_llvm", "Dev steps: use LLVM backend (PDB + line numbers) instead of fast self-hosted") orelse false;
    const build_options = b.addOptions();
    build_options.addOption(bool, "ort", enable_ort);
    build_options.addOption(bool, "opencv", enable_opencv);

    // 把 stb_image / stb_image_write 编成独立缓存 DLL（fgo_stb.dll），主程序无需
    // 链接 libc 或编译 C 源码，供 Debug 需要时开启 -Dno-llvm=true 极速编译，也免去 translate-c。
    const stb_mod = b.createModule(.{
        .target = target,
        .optimize = .fast,
        .strip = true,
        .link_libc = true,
    });
    stb_mod.addIncludePath(b.path("third_party"));
    stb_mod.addCSourceFile(.{ .file = b.path("third_party/fgo_stb.c"), .flags = &.{} });
    const stb_dll = b.addLibrary(.{
        .name = "fgo_stb",
        .linkage = .dynamic,
        .root_module = stb_mod,
    });
    const install_stb = b.addInstallArtifact(stb_dll, .{});
    b.getInstallStep().dependOn(&install_stb.step);

    const mod = b.addModule("fgo_next", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
    });
    mod.addOptions("build_options", build_options);
    // vendored websocket.zig（MIT, Karl Seguin）：飞书长连接客户端，纯 Zig 零外部依赖。
    const ws_options = b.addOptions();
    ws_options.addOption(bool, "websocket_blocking", false);
    const ws_mod = b.addModule("websocket", .{
        .root_source_file = b.path("third_party/websocket/src/websocket.zig"),
        .target = target,
        .optimize = optimize,
    });
    ws_mod.addOptions("build", ws_options);
    mod.addImport("websocket", ws_mod);
    // 生成表 TSV（tables/ 在模块包外，经匿名导入内嵌，见 src/tables.zig）。
    mod.addAnonymousImport("servantdata_tsv", .{ .root_source_file = b.path("tables/servantdata.tsv") });
    mod.addAnonymousImport("skillmeta_tsv", .{ .root_source_file = b.path("tables/skillmeta.tsv") });
    mod.addAnonymousImport("servantlist_tsv", .{ .root_source_file = b.path("tables/servantlist.tsv") });
    mod.addAnonymousImport("servantstats_tsv", .{ .root_source_file = b.path("tables/servantstats.tsv") });
    mod.addAnonymousImport("equiplist_tsv", .{ .root_source_file = b.path("tables/equiplist.tsv") });
    mod.addAnonymousImport("places_tsv", .{ .root_source_file = b.path("tables/places.tsv") });
    mod.addAnonymousImport("builtin_presets", .{ .root_source_file = b.path("tables/presets.json") });
    mod.addAnonymousImport("builtin_daily", .{ .root_source_file = b.path("tables/daily.json") });
    mod.addAnonymousImport("builtin_quest_strategies", .{ .root_source_file = b.path("tables/quest_strategies.json") });
    mod.addAnonymousImport("battlemeta_tsv", .{ .root_source_file = b.path("tables/battlemeta.tsv") });
    mod.addAnonymousImport("mysticcode_tsv", .{ .root_source_file = b.path("tables/mysticcode.tsv") });

    const use_self_hosted = (optimize == .debug and no_llvm);
    const exe = b.addExecutable(.{
        .name = "fgo-server",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "fgo_next", .module = mod },
            },
        }),
    });

    b.installArtifact(exe);

    // fgo-mcp：stdio MCP 服务器（调试用工具面），复用 fgo_next 模块。
    const mcp_exe = b.addExecutable(.{
        .name = "fgo-mcp",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/mcp_main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "fgo_next", .module = mod },
            },
        }),
    });
    b.installArtifact(mcp_exe);

    // dev-assets：Atlas Academy CN 图资源抓取工具（dev/fgo_assets.zig）。
    // 独立 exe，不进默认 install step；只在显式请求 dev-assets 时构建。
    const assets_exe = b.addExecutable(.{
        .name = "fgo-assets",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("dev/fgo_assets.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .link_libc = true,
        }),
    });
    // 卡面转 JPEG 用 vendored stb，C 源直接编进本工具，不引入新依赖。
    assets_exe.root_module.addIncludePath(b.path("third_party"));
    assets_exe.root_module.addCSourceFile(.{ .file = b.path("third_party/stb_image_impl.c"), .flags = &.{} });
    assets_exe.root_module.addCSourceFile(.{ .file = b.path("third_party/stb_image_write_impl.c"), .flags = &.{} });
    const assets_install = b.addInstallArtifact(assets_exe, .{});
    const dev_assets_step = b.step("dev-assets", "Fast dev build: only fgo-assets (Atlas CN assets fetcher)");
    dev_assets_step.dependOn(&assets_install.step);

    // 离线性能基准工具（合成帧驱动真实管线，见 dev/bench_perf.zig 头注释）。
    const perf_bench_exe = b.addExecutable(.{
        .name = "fgo-perf-bench",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("dev/bench_perf.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "fgo_next", .module = mod },
            },
        }),
    });
    b.installArtifact(perf_bench_exe);

    const perf_bench_step = b.step("perf-bench", "Run offline perf bench (dev/bench_perf.zig)");
    const perf_bench_cmd = b.addRunArtifact(perf_bench_exe);
    perf_bench_step.dependOn(&perf_bench_cmd.step);
    perf_bench_cmd.step.dependOn(b.getInstallStep());
    perf_bench_cmd.addPassthruArgs();

    var install_shim_step: ?*std.Build.Step = null;
    if (enable_opencv) {
        const install_shim = b.addInstallFile(
            b.path("third_party/opencv-shim/prebuilt/fgo_opencv_shim.dll"),
            "bin/fgo_opencv_shim.dll",
        );
        b.getInstallStep().dependOn(&install_shim.step);
        install_shim_step = &install_shim.step;
    }

    // 开发期快速增量构建：每个 step 只编一个 exe，默认走自研后端（Win 上比 LLVM/LLD 快很多）。
    // 输出与正式 exe 同名，但只有 dev step 被显式请求时才安装，不进默认 install step。
    const dev_use_llvm: ?bool = if (dev_llvm) null else false;
    const dev_use_lld: ?bool = if (dev_llvm) null else false;
    const server_dev_exe = b.addExecutable(.{
        .name = "fgo-server",
        .use_llvm = dev_use_llvm,
        .use_lld = dev_use_lld,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "fgo_next", .module = mod },
            },
        }),
    });
    const mcp_dev_exe = b.addExecutable(.{
        .name = "fgo-mcp",
        .use_llvm = dev_use_llvm,
        .use_lld = dev_use_lld,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/mcp_main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "fgo_next", .module = mod },
            },
        }),
    });
    const server_dev_install = b.addInstallArtifact(server_dev_exe, .{});
    const mcp_dev_install = b.addInstallArtifact(mcp_dev_exe, .{});
    const dev_server_step = b.step("dev-server", "Fast dev build: only fgo-server (self-hosted backend unless -Ddev_llvm=true)");
    const dev_mcp_step = b.step("dev-mcp", "Fast dev build: only fgo-mcp (self-hosted backend unless -Ddev_llvm=true)");
    dev_server_step.dependOn(&server_dev_install.step);
    dev_mcp_step.dependOn(&mcp_dev_install.step);
    dev_server_step.dependOn(&install_stb.step);
    dev_mcp_step.dependOn(&install_stb.step);
    if (install_shim_step) |s| {
        dev_server_step.dependOn(s);
        dev_mcp_step.dependOn(s);
    }

    const run_step = b.step("run", "Run fgo-server");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const mod_tests = b.addTest(.{
        .root_module = mod,
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);
    run_mod_tests.step.dependOn(&install_stb.step);
    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
    });
    const run_exe_tests = b.addRunArtifact(exe_tests);
    run_exe_tests.step.dependOn(&install_stb.step);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);

    // 只跑战斗策略相关模块的测试（不触发全量 zig build test）。
    const battle_test_mod = b.createModule(.{
        .root_source_file = b.path("src/battle_tests.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
    });
    battle_test_mod.addOptions("build_options", build_options);
    battle_test_mod.addImport("websocket", ws_mod);
    battle_test_mod.addAnonymousImport("servantdata_tsv", .{ .root_source_file = b.path("tables/servantdata.tsv") });
    battle_test_mod.addAnonymousImport("skillmeta_tsv", .{ .root_source_file = b.path("tables/skillmeta.tsv") });
    battle_test_mod.addAnonymousImport("servantlist_tsv", .{ .root_source_file = b.path("tables/servantlist.tsv") });
    battle_test_mod.addAnonymousImport("servantstats_tsv", .{ .root_source_file = b.path("tables/servantstats.tsv") });
    battle_test_mod.addAnonymousImport("equiplist_tsv", .{ .root_source_file = b.path("tables/equiplist.tsv") });
    battle_test_mod.addAnonymousImport("places_tsv", .{ .root_source_file = b.path("tables/places.tsv") });
    battle_test_mod.addAnonymousImport("builtin_presets", .{ .root_source_file = b.path("tables/presets.json") });
    battle_test_mod.addAnonymousImport("builtin_daily", .{ .root_source_file = b.path("tables/daily.json") });
    battle_test_mod.addAnonymousImport("builtin_quest_strategies", .{ .root_source_file = b.path("tables/quest_strategies.json") });
    battle_test_mod.addAnonymousImport("battlemeta_tsv", .{ .root_source_file = b.path("tables/battlemeta.tsv") });
    battle_test_mod.addAnonymousImport("mysticcode_tsv", .{ .root_source_file = b.path("tables/mysticcode.tsv") });
    const battle_tests = b.addTest(.{
        .root_module = battle_test_mod,
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
    });
    const run_battle_tests = b.addRunArtifact(battle_tests);
    run_battle_tests.step.dependOn(&install_stb.step);
    const battle_test_step = b.step("test-battle", "Run battle strategy related tests only");
    battle_test_step.dependOn(&run_battle_tests.step);
}

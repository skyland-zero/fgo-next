const std = @import("std");

// automation 后端构建脚本。
//
// 常用命令：
//   zig build                    # 构建 automation-server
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
    // 该开关只决定是否把 DLL 装进安装目录（见 framework/vision/opencv_shim.zig）。
    const enable_opencv = b.option(bool, "opencv", "Install trimmed OpenCV shim DLL next to automation-server") orelse true;
    // -Dstrip：剥离调试符号（默认 false；Debug 模式保留错误信息与栈回溯）。
    const strip = b.option(bool, "strip", "Strip debug symbols") orelse false;
    // -Dno-llvm：Debug 模式改用 Zig 自研后端（~1.2s 极速编，但 Windows COFF 暂不生成 PDB 行号）。
    const no_llvm = b.option(bool, "no-llvm", "Use Zig self-hosted backend in Debug (~1.2s, no PDB line info)") orelse false;
    // dev-mcp / dev-server 在 Debug 下默认用自研后端换编译速度；ReleaseFast 走默认 LLVM/LLD；
    // 需要 PDB/行号排查崩溃时传 -Ddev_llvm=true。
    const dev_llvm = b.option(bool, "dev_llvm", "Dev steps: use LLVM backend (PDB + line numbers) instead of fast self-hosted in Debug") orelse false;
    const build_options = b.addOptions();
    build_options.addOption(bool, "ort", enable_ort);
    build_options.addOption(bool, "opencv", enable_opencv);

    // 把 stb_image / stb_image_write 编成独立缓存 DLL（automation_stb.dll），主程序无需
    // 链接 libc 或编译 C 源码，供 Debug 需要时开启 -Dno-llvm=true 极速编译，也免去 translate-c。
    const stb_mod = b.createModule(.{
        .target = target,
        .optimize = .fast,
        .strip = true,
        .link_libc = true,
    });
    stb_mod.addIncludePath(b.path("third_party"));
    stb_mod.addCSourceFile(.{ .file = b.path("third_party/automation_stb.c"), .flags = &.{} });
    const stb_dll = b.addLibrary(.{
        .name = "automation_stb",
        .linkage = .dynamic,
        .root_module = stb_mod,
    });
    const install_stb = b.addInstallArtifact(stb_dll, .{});
    b.getInstallStep().dependOn(&install_stb.step);

    const mod = b.addModule("neo_fgo", .{
        .root_source_file = b.path("framework/root.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
    });
    mod.addOptions("build_options", build_options);
    // 游戏包模块（FGO）：逻辑核心 + native 注册 + HTTP/MCP 扩展；依赖 neo_fgo，Core 不反向依赖 games/。
    const neo_fgo_game_mod = b.addModule("neo_fgo_game", .{
        .root_source_file = b.path("games/fgo/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    neo_fgo_game_mod.addImport("neo_fgo", mod);
    // 生成表 TSV（games/fgo/tables/ 在游戏包模块外，经匿名导入内嵌，见 games/fgo/core/tables.zig）。
    neo_fgo_game_mod.addAnonymousImport("servantdata_tsv", .{ .root_source_file = b.path("games/fgo/tables/servantdata.tsv") });
    neo_fgo_game_mod.addAnonymousImport("skillmeta_tsv", .{ .root_source_file = b.path("games/fgo/tables/skillmeta.tsv") });
    neo_fgo_game_mod.addAnonymousImport("servantlist_tsv", .{ .root_source_file = b.path("games/fgo/tables/servantlist.tsv") });
    neo_fgo_game_mod.addAnonymousImport("costumes_tsv", .{ .root_source_file = b.path("games/fgo/tables/costumes.tsv") });
    neo_fgo_game_mod.addAnonymousImport("servantstats_tsv", .{ .root_source_file = b.path("games/fgo/tables/servantstats.tsv") });
    neo_fgo_game_mod.addAnonymousImport("equiplist_tsv", .{ .root_source_file = b.path("games/fgo/tables/equiplist.tsv") });
    neo_fgo_game_mod.addAnonymousImport("places_tsv", .{ .root_source_file = b.path("games/fgo/tables/places.tsv") });
    neo_fgo_game_mod.addAnonymousImport("builtin_presets", .{ .root_source_file = b.path("games/fgo/tables/presets.json") });
    neo_fgo_game_mod.addAnonymousImport("builtin_daily", .{ .root_source_file = b.path("games/fgo/tables/daily.json") });
    neo_fgo_game_mod.addAnonymousImport("battlemeta_tsv", .{ .root_source_file = b.path("games/fgo/tables/battlemeta.tsv") });
    neo_fgo_game_mod.addAnonymousImport("mysticcode_tsv", .{ .root_source_file = b.path("games/fgo/tables/mysticcode.tsv") });
    neo_fgo_game_mod.addAnonymousImport("preset_formations_json", .{ .root_source_file = b.path("games/fgo/tables/preset_formations.json") });
    // vendored quickjs-ng 0.18.0（MIT，见 third_party/quickjs/SOURCE.txt）：
    // 进程内 TS/JS 任务运行时。C 库 + bridge 编成独立 DLL（与 automation_stb / OpenCV shim
    // 同模式：主 exe 不引 libc，Debug 自研后端仍可 ~4s 增量编译）；运行时按需
    // LoadLibraryExW 加载，缺失时 flow 任务 fail-closed，原生任务不受影响。
    const quickjs_mod = b.createModule(.{
        .target = target,
        .optimize = .fast,
        .strip = true,
        .link_libc = true,
    });
    quickjs_mod.addIncludePath(b.path("third_party/quickjs"));
    quickjs_mod.addCSourceFiles(.{
        .files = &.{
            "third_party/quickjs/dtoa.c",
            "third_party/quickjs/libregexp.c",
            "third_party/quickjs/libunicode.c",
            "third_party/quickjs/quickjs.c",
            "framework/flow/quickjs_bridge.c",
        },
        .flags = &.{
            "-D_GNU_SOURCE",
        },
    });
    const quickjs_dll = b.addLibrary(.{
        .name = "flow_quickjs",
        .linkage = .dynamic,
        .root_module = quickjs_mod,
    });
    const install_quickjs = b.addInstallArtifact(quickjs_dll, .{});
    b.getInstallStep().dependOn(&install_quickjs.step);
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

    const use_self_hosted = (optimize == .debug and no_llvm);
    const exe = b.addExecutable(.{
        .name = "automation-server",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("games/fgo/host/server_main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "neo_fgo", .module = mod },
                .{ .name = "neo_fgo_game", .module = neo_fgo_game_mod },
            },
        }),
    });

    b.installArtifact(exe);

    // automation-mcp：stdio MCP 服务器（调试用工具面），复用 neo_fgo 模块。
    const mcp_exe = b.addExecutable(.{
        .name = "automation-mcp",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("games/fgo/host/mcp_main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "neo_fgo", .module = mod },
                .{ .name = "neo_fgo_game", .module = neo_fgo_game_mod },
            },
        }),
    });
    b.installArtifact(mcp_exe);

    // dev-assets：Atlas Academy CN 图资源抓取工具（games/fgo/tools/game_assets.zig）。
    // 独立 exe，不进默认 install step；只在显式请求 dev-assets 时构建。
    const assets_exe = b.addExecutable(.{
        .name = "automation-assets",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("games/fgo/tools/game_assets.zig"),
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
    const dev_assets_step = b.step("dev-assets", "Fast dev build: only automation-assets (Atlas CN assets fetcher)");
    dev_assets_step.dependOn(&assets_install.step);

    // build-features：离线特征库打包工具（games/fgo/tools/build_features.zig -> .bin + manifest.json）。
    // 独立 exe，不进默认 install step；复用 neo_fgo_game 的特征提取与区域常量确保位级一致。
    const build_features_exe = b.addExecutable(.{
        .name = "automation-build-features",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("games/fgo/tools/build_features.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .link_libc = true,
            .imports = &.{
                .{ .name = "neo_fgo", .module = mod },
                .{ .name = "neo_fgo_game", .module = neo_fgo_game_mod },
            },
        }),
    });
    build_features_exe.root_module.addIncludePath(b.path("third_party"));
    build_features_exe.root_module.addCSourceFile(.{ .file = b.path("third_party/stb_image_impl.c"), .flags = &.{} });
    build_features_exe.root_module.addCSourceFile(.{ .file = b.path("third_party/stb_image_write_impl.c"), .flags = &.{} });
    const build_features_install = b.addInstallArtifact(build_features_exe, .{});
    const build_features_step = b.step("build-features", "Build offline feature-pack tool (automation-build-features)");
    build_features_step.dependOn(&build_features_install.step);

    // build-asset-packs：纯展示图离线二进制打包工具（AGPAK01 v2 -> WebP/PNG 索引包）。
    const build_asset_packs_exe = b.addExecutable(.{
        .name = "automation-build-asset-packs",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("games/fgo/tools/build_asset_packs.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .link_libc = true,
            .imports = &.{
                .{ .name = "neo_fgo", .module = mod },
                .{ .name = "neo_fgo_game", .module = neo_fgo_game_mod },
            },
        }),
    });
    // 运行期模板（face/equip）存 JPEG，打包工具直接内嵌 stb 编解码（无 ffmpeg 依赖）。
    build_asset_packs_exe.root_module.addIncludePath(b.path("third_party"));
    build_asset_packs_exe.root_module.addCSourceFile(.{ .file = b.path("third_party/stb_image_impl.c"), .flags = &.{} });
    build_asset_packs_exe.root_module.addCSourceFile(.{ .file = b.path("third_party/stb_image_write_impl.c"), .flags = &.{} });
    const build_asset_packs_install = b.addInstallArtifact(build_asset_packs_exe, .{});
    const build_asset_packs_step = b.step("build-asset-packs", "Build offline display-asset packer (automation-build-asset-packs)");
    build_asset_packs_step.dependOn(&build_asset_packs_install.step);

    // 离线性能基准工具（合成帧驱动真实管线，见 dev/bench_perf.zig 头注释）。
    const perf_bench_exe = b.addExecutable(.{
        .name = "automation-perf-bench",
        .use_llvm = if (use_self_hosted) false else null,
        .use_lld = if (use_self_hosted) false else null,
        .root_module = b.createModule(.{
            .root_source_file = b.path("dev/bench_perf.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "neo_fgo", .module = mod },
                .{ .name = "neo_fgo_game", .module = neo_fgo_game_mod },
            },
        }),
    });
    const install_perf_bench = b.addInstallArtifact(perf_bench_exe, .{});
    b.getInstallStep().dependOn(&install_perf_bench.step);

    const perf_bench_step = b.step("perf-bench", "Run offline perf bench (dev/bench_perf.zig)");
    const perf_bench_cmd = b.addRunArtifact(perf_bench_exe);
    perf_bench_step.dependOn(&perf_bench_cmd.step);
    perf_bench_cmd.step.dependOn(b.getInstallStep());
    perf_bench_cmd.addPassthruArgs();

    var install_shim_step: ?*std.Build.Step = null;
    if (enable_opencv) {
        const install_shim = b.addInstallFile(
            b.path("third_party/opencv-shim/prebuilt/automation_opencv_shim.dll"),
            "bin/automation_opencv_shim.dll",
        );
        b.getInstallStep().dependOn(&install_shim.step);
        install_shim_step = &install_shim.step;
    }

    const dev_perf_step = b.step("dev-perf", "Single-target build: only automation-perf-bench");
    dev_perf_step.dependOn(&install_perf_bench.step);
    dev_perf_step.dependOn(&install_stb.step);
    dev_perf_step.dependOn(&install_quickjs.step);
    if (install_shim_step) |s| {
        dev_perf_step.dependOn(s);
    }

    // 开发期单目标构建：每个 step 只编一个 exe；Debug 默认走自研后端（Win 上比 LLVM/LLD 快很多），
    // ReleaseFast 走默认 LLVM/LLD。输出与正式 exe 同名，但只有 dev step 被显式请求时才安装。
    const dev_use_self_hosted = (optimize == .debug and !dev_llvm);
    const dev_use_llvm: ?bool = if (dev_use_self_hosted) false else null;
    const dev_use_lld: ?bool = if (dev_use_self_hosted) false else null;
    const server_dev_exe = b.addExecutable(.{
        .name = "automation-server",
        .use_llvm = dev_use_llvm,
        .use_lld = dev_use_lld,
        .root_module = b.createModule(.{
            .root_source_file = b.path("games/fgo/host/server_main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "neo_fgo", .module = mod },
                .{ .name = "neo_fgo_game", .module = neo_fgo_game_mod },
            },
        }),
    });
    const mcp_dev_exe = b.addExecutable(.{
        .name = "automation-mcp",
        .use_llvm = dev_use_llvm,
        .use_lld = dev_use_lld,
        .root_module = b.createModule(.{
            .root_source_file = b.path("games/fgo/host/mcp_main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "neo_fgo", .module = mod },
                .{ .name = "neo_fgo_game", .module = neo_fgo_game_mod },
            },
        }),
    });
    const server_dev_install = b.addInstallArtifact(server_dev_exe, .{});
    const mcp_dev_install = b.addInstallArtifact(mcp_dev_exe, .{});
    const dev_server_step = b.step("dev-server", "Single-target build: only automation-server (devbuild uses ReleaseFast; Debug uses self-hosted backend unless -Ddev_llvm=true)");
    const dev_mcp_step = b.step("dev-mcp", "Single-target build: only automation-mcp (devbuild uses ReleaseFast; Debug uses self-hosted backend unless -Ddev_llvm=true)");
    dev_server_step.dependOn(&server_dev_install.step);
    dev_mcp_step.dependOn(&mcp_dev_install.step);
    dev_server_step.dependOn(&install_stb.step);
    dev_mcp_step.dependOn(&install_stb.step);
    dev_server_step.dependOn(&install_quickjs.step);
    dev_mcp_step.dependOn(&install_quickjs.step);
    if (install_shim_step) |s| {
        dev_server_step.dependOn(s);
        dev_mcp_step.dependOn(s);
    }

    // updater 核心模块（std-only，供后端更新服务与 Zig 安装/更新工具共享）。
    const updater_core_mod = b.addModule("updater_core", .{
        .root_source_file = b.path("framework/updater/core.zig"),
        .target = target,
        .optimize = optimize,
    });

    // release-tool：Ed25519 密钥/签名、NFPKG 打包、安装包载荷拼接、版本文件生成。
    const release_tool_mod = b.createModule(.{
        .root_source_file = b.path("tools/release_tool.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .imports = &.{.{ .name = "updater_core", .module = updater_core_mod }},
    });
    const release_tool_exe = b.addExecutable(.{
        .name = "automation-release-tool",
        .root_module = release_tool_mod,
    });
    const install_release_tool = b.addInstallArtifact(release_tool_exe, .{});
    const release_tool_step = b.step("release-tool", "Build automation-release-tool (installer/release helper)");
    release_tool_step.dependOn(&install_release_tool.step);

    // 安装器 / 更新助手共用 Win32 小工具模块（用户态 GUI，不依赖 libc）。
    const tool_common_mod = b.addModule("tool_common", .{
        .root_source_file = b.path("tools/common/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const updater_tool_mod = b.createModule(.{
        .root_source_file = b.path("tools/updater/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .imports = &.{.{ .name = "tool_common", .module = tool_common_mod }},
    });
    inline for (.{ "user32", "gdi32", "comctl32", "shell32", "ole32", "advapi32", "dwmapi", "gdiplus" }) |lib| {
        updater_tool_mod.linkSystemLibrary(lib, .{});
    }
    updater_tool_mod.addWin32ResourceFile(.{ .file = b.path("tools/common/app.rc") });
    const updater_tool_exe = b.addExecutable(.{
        .name = "automation-updater",
        .root_module = updater_tool_mod,
    });
    updater_tool_exe.subsystem = .windows;
    const install_updater_tool = b.addInstallArtifact(updater_tool_exe, .{});
    const updater_tool_step = b.step("updater-tool", "Build automation-updater.exe (Win32 updater/uninstaller helper)");
    updater_tool_step.dependOn(&install_updater_tool.step);

    const installer_tool_mod = b.createModule(.{
        .root_source_file = b.path("tools/installer/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .imports = &.{
            .{ .name = "tool_common", .module = tool_common_mod },
            .{ .name = "updater_core", .module = updater_core_mod },
        },
    });
    inline for (.{ "user32", "gdi32", "comctl32", "shell32", "ole32", "advapi32", "dwmapi", "gdiplus" }) |lib| {
        installer_tool_mod.linkSystemLibrary(lib, .{});
    }
    installer_tool_mod.addWin32ResourceFile(.{ .file = b.path("tools/common/app.rc") });
    const installer_tool_exe = b.addExecutable(.{
        .name = "automation-installer",
        .root_module = installer_tool_mod,
    });
    installer_tool_exe.subsystem = .windows;
    const install_installer_tool = b.addInstallArtifact(installer_tool_exe, .{});
    const installer_tool_step = b.step("installer-tool", "Build automation-installer.exe (Win32 self-extracting installer stub)");
    installer_tool_step.dependOn(&install_installer_tool.step);

    const launcher_mod = b.createModule(.{
        .root_source_file = b.path("tools/launcher/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .imports = &.{.{ .name = "tool_common", .module = tool_common_mod }},
    });
    inline for (.{ "user32", "gdi32", "comctl32", "shell32", "ole32", "advapi32", "ws2_32" }) |lib| {
        launcher_mod.linkSystemLibrary(lib, .{});
    }
    launcher_mod.addWin32ResourceFile(.{ .file = b.path("tools/common/app.rc") });
    const launcher_exe = b.addExecutable(.{
        .name = "automation-launcher",
        .root_module = launcher_mod,
    });
    launcher_exe.subsystem = .windows;
    const install_launcher = b.addInstallArtifact(launcher_exe, .{});
    const launcher_tool_step = b.step("launcher-tool", "Build automation-launcher.exe (starts backend + NSH UI)");
    launcher_tool_step.dependOn(&install_launcher.step);

    // flow-types：从 Zig FlowContext 契约 + NativeRegistry 元数据生成 d.ts（自研后端工具，~4s）。
    const flow_types_exe = b.addExecutable(.{
        .name = "automation-flow-types",
        .use_llvm = false,
        .use_lld = false,
        .root_module = b.createModule(.{
            .root_source_file = b.path("dev/gen_flow_types.zig"),
            .target = target,
            .optimize = .debug,
            .imports = &.{
                .{ .name = "neo_fgo", .module = mod },
                .{ .name = "neo_fgo_game", .module = neo_fgo_game_mod },
            },
        }),
    });
    const flow_types_cmd = b.addRunArtifact(flow_types_exe);
    const flow_types_step = b.step("flow-types", "Generate games/fgo/types/fgo.d.ts from Zig contract + game fragment");
    flow_types_step.dependOn(&flow_types_cmd.step);
    flow_types_cmd.addPassthruArgs();

    const run_step = b.step("run", "Run automation-server");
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
        .root_source_file = b.path("games/fgo/core/battle_tests.zig"),
        .target = target,
        .optimize = optimize,
        .strip = strip,
    });
    battle_test_mod.addImport("neo_fgo", mod);
    battle_test_mod.addOptions("build_options", build_options);
    battle_test_mod.addImport("websocket", ws_mod);
    battle_test_mod.addAnonymousImport("servantdata_tsv", .{ .root_source_file = b.path("games/fgo/tables/servantdata.tsv") });
    battle_test_mod.addAnonymousImport("skillmeta_tsv", .{ .root_source_file = b.path("games/fgo/tables/skillmeta.tsv") });
    battle_test_mod.addAnonymousImport("servantlist_tsv", .{ .root_source_file = b.path("games/fgo/tables/servantlist.tsv") });
    battle_test_mod.addAnonymousImport("costumes_tsv", .{ .root_source_file = b.path("games/fgo/tables/costumes.tsv") });
    battle_test_mod.addAnonymousImport("servantstats_tsv", .{ .root_source_file = b.path("games/fgo/tables/servantstats.tsv") });
    battle_test_mod.addAnonymousImport("equiplist_tsv", .{ .root_source_file = b.path("games/fgo/tables/equiplist.tsv") });
    battle_test_mod.addAnonymousImport("places_tsv", .{ .root_source_file = b.path("games/fgo/tables/places.tsv") });
    battle_test_mod.addAnonymousImport("builtin_presets", .{ .root_source_file = b.path("games/fgo/tables/presets.json") });
    battle_test_mod.addAnonymousImport("builtin_daily", .{ .root_source_file = b.path("games/fgo/tables/daily.json") });
    battle_test_mod.addAnonymousImport("battlemeta_tsv", .{ .root_source_file = b.path("games/fgo/tables/battlemeta.tsv") });
    battle_test_mod.addAnonymousImport("mysticcode_tsv", .{ .root_source_file = b.path("games/fgo/tables/mysticcode.tsv") });
    battle_test_mod.addAnonymousImport("preset_formations_json", .{ .root_source_file = b.path("games/fgo/tables/preset_formations.json") });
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

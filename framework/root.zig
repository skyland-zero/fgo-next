//! automation 通用后端模块索引。
//!
//! 这里只聚合游戏无关的基础设施；具体游戏逻辑与资源位于 games/<game>/ 下，
//! 由各游戏的 host 在启动时通过 GameHost 注册接入。
//! 具体游戏 host 入口位于 games/<game>/host/。

pub const api = @import("protocol/api.zig");
pub const engine = @import("engine/engine.zig");
pub const http_server = @import("protocol/http_server.zig");
pub const mcp = @import("protocol/mcp.zig");
pub const http_extension = @import("protocol/http_extension.zig");
pub const mcp_extension = @import("protocol/mcp_extension.zig");
pub const sse = @import("protocol/sse.zig");
pub const ui_ws = @import("protocol/ui_ws.zig");
pub const vision = @import("vision/vision.zig");
pub const templates = @import("vision/templates.zig");
pub const device = @import("device/device.zig");
pub const device_adb = @import("device/device_adb.zig");
pub const device_mumu = @import("device/device_mumu.zig");
pub const device_mumu_win = @import("device/device_mumu_win.zig");
pub const device_replay = @import("device/device_replay.zig");
pub const jpeg = @import("vision/jpeg.zig");
pub const png = @import("vision/png.zig");
pub const stb = @import("vision/stb.zig");
pub const env = @import("env.zig");
pub const game_pack = @import("engine/game_pack.zig");
pub const task_registry = @import("engine/task_registry.zig");
pub const extension_registry = @import("extension/registry.zig");
pub const game_host = @import("extension/host.zig");
pub const GameHost = game_host.GameHost;
pub const app_paths = @import("app_paths.zig");
pub const host = @import("host.zig");
pub const ocr = @import("vision/ocr.zig");
pub const ort = @import("vision/ort.zig");
pub const opencv_shim = @import("vision/opencv_shim.zig");
pub const notify = @import("notify/notify.zig");
pub const notify_feishu = @import("notify/notify_feishu.zig");
pub const feishu_ws = @import("notify/feishu_ws.zig");
pub const flow_vm = @import("flow/vm.zig");
pub const flow_manifest = @import("flow/manifest.zig");
pub const strategy_vm = @import("flow/strategy_vm.zig");
pub const flow_runner = @import("flow/runner.zig");
pub const flow_native_registry = @import("flow/native_registry.zig");
pub const flow_types_gen = @import("flow/types_gen.zig");
pub const context = @import("engine/context.zig");
pub const perf_monitor = @import("engine/perf_monitor.zig");
pub const perf_store = @import("engine/perf_store.zig");
pub const updater = @import("updater/core.zig");
pub const updater_service = @import("updater/service.zig");
pub const updater_http_routes = @import("updater/http_routes.zig");

test {
    _ = api;
    _ = engine;
    _ = http_server;
    _ = mcp;
    _ = vision;
    _ = templates;
    _ = device;
    _ = device_adb;
    _ = device_mumu_win;
    _ = ocr;
    _ = ort;
    _ = opencv_shim;
    _ = jpeg;
    _ = png;
    _ = context;
    _ = perf_monitor;
    _ = perf_store;
    _ = notify;
    _ = notify_feishu;
    _ = feishu_ws;
    _ = ui_ws;
    _ = flow_manifest;
    _ = http_extension;
    _ = mcp_extension;
    _ = extension_registry;
    _ = game_host;
    _ = app_paths;
    _ = host;
    _ = updater;
    _ = updater_service;
    _ = updater_http_routes;
}

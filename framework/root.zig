//! fgo-next 通用后端模块索引。
//!
//! 按功能模块组织。游戏专属逻辑/资源在 games/<game>/ 下，经游戏包模块接入。
//! 业务入口是 main.zig（fgo-server 可执行文件）与 mcp_main.zig（fgo-mcp）。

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
pub const ocr = @import("vision/ocr.zig");
pub const ort = @import("vision/ort.zig");
pub const opencv_shim = @import("vision/opencv_shim.zig");
pub const notify = @import("notify/notify.zig");
pub const notify_feishu = @import("notify/notify_feishu.zig");
pub const feishu_ws = @import("notify/feishu_ws.zig");
pub const flow_vm = @import("flow/vm.zig");
pub const flow_runner = @import("flow/runner.zig");
pub const flow_native_registry = @import("flow/native_registry.zig");
pub const flow_types_gen = @import("flow/types_gen.zig");
pub const context = @import("engine/context.zig");

test {
    _ = api;
    _ = engine;
    _ = vision;
    _ = device;
    _ = ocr;
    _ = ort;
    _ = opencv_shim;
    _ = png;
    _ = context;
    _ = notify;
    _ = notify_feishu;
    _ = feishu_ws;
    _ = ui_ws;
    _ = http_extension;
    _ = mcp_extension;
}

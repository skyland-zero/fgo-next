//! fgo-next 后端模块索引。
//!
//! 文件命名与旧 Go 工程（fgo-go）一一对应，移植时逐文件对照。
//! 业务入口是 main.zig（fgo-server 可执行文件）。

pub const api = @import("api.zig");
pub const engine = @import("engine.zig");
pub const http_server = @import("http_server.zig");
pub const sse = @import("sse.zig");
pub const vision = @import("vision.zig");
pub const templates = @import("templates.zig");
pub const device = @import("device.zig");
pub const device_adb = @import("device_adb.zig");
pub const device_mumu = @import("device_mumu.zig");
pub const device_mumu_win = @import("device_mumu_win.zig");
pub const device_replay = @import("device_replay.zig");
pub const jpeg = @import("jpeg.zig");
pub const ocr = @import("ocr.zig");
pub const ort = @import("ort.zig");
pub const opencv_shim = @import("opencv_shim.zig");

pub const core_context = @import("core/context.zig");
pub const core_card = @import("core/card.zig");
pub const core_detect = @import("core/detect.zig");
pub const core_tasks = @import("core/tasks.zig");
pub const core_task_farm = @import("core/task_farm.zig");
pub const core_task_mail = @import("core/task_mail.zig");
pub const core_task_login = @import("core/task_login.zig");
pub const core_task_daily = @import("core/task_daily.zig");
pub const core_task_lottery = @import("core/task_lottery.zig");
pub const core_task_scan = @import("core/task_scan.zig");
pub const core_task_enhance = @import("core/task_enhance.zig");
pub const core_task_story = @import("core/task_story.zig");
pub const core_task_misc = @import("core/task_misc.zig");
pub const core_navigate = @import("core/navigate.zig");
pub const core_support = @import("core/support.zig");
pub const core_plan = @import("core/plan.zig");

test {
    _ = api;
    _ = engine;
    _ = vision;
    _ = device;
    _ = ocr;
    _ = ort;
    _ = opencv_shim;
    _ = core_context;
    _ = core_card;
    _ = core_detect;
    _ = core_tasks;
    _ = core_task_farm;
    _ = core_task_mail;
    _ = core_task_login;
    _ = core_task_daily;
    _ = core_task_lottery;
    _ = core_task_scan;
    _ = core_task_enhance;
    _ = core_task_story;
    _ = core_task_misc;
    _ = core_navigate;
    _ = core_support;
    _ = core_plan;
}

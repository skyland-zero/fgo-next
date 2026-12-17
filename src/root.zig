//! fgo-next 后端模块索引。
//!
//! 按功能模块组织。
//! 业务入口是 main.zig（fgo-server 可执行文件）。

pub const api = @import("api.zig");
pub const engine = @import("engine.zig");
pub const http_server = @import("http_server.zig");
pub const sse = @import("sse.zig");
pub const ui_ws = @import("ui_ws.zig");
pub const vision = @import("vision.zig");
pub const templates = @import("templates.zig");
pub const device = @import("device.zig");
pub const device_adb = @import("device_adb.zig");
pub const device_mumu = @import("device_mumu.zig");
pub const device_mumu_win = @import("device_mumu_win.zig");
pub const device_replay = @import("device_replay.zig");
pub const jpeg = @import("jpeg.zig");
pub const png = @import("png.zig");
pub const stb = @import("stb.zig");
pub const env = @import("env.zig");
pub const ocr = @import("ocr.zig");
pub const ort = @import("ort.zig");
pub const opencv_shim = @import("opencv_shim.zig");
pub const tables = @import("tables.zig");
pub const notify = @import("notify.zig");
pub const notify_feishu = @import("notify_feishu.zig");
pub const feishu_ws = @import("feishu_ws.zig");

pub const core_context = @import("core/context.zig");
pub const core_keys = @import("core/keys.zig");
pub const core_card = @import("core/card.zig");
pub const core_turn = @import("core/turn.zig");
pub const core_battle = @import("core/battle.zig");
pub const core_presets = @import("core/presets.zig");
pub const core_plan = @import("core/plan.zig");
pub const core_task_farm = @import("core/task_farm.zig");
pub const core_detect = @import("core/detect.zig");
pub const core_tasks = @import("core/tasks.zig");
pub const core_task_mail = @import("core/task_mail.zig");
pub const core_task_login = @import("core/task_login.zig");
pub const core_task_daily = @import("core/task_daily.zig");
pub const core_daily = @import("core/daily.zig");
pub const core_task_lottery = @import("core/task_lottery.zig");
pub const core_task_scan = @import("core/task_scan.zig");
pub const core_task_enhance = @import("core/task_enhance.zig");
pub const core_task_story = @import("core/task_story.zig");
pub const core_task_misc = @import("core/task_misc.zig");
pub const core_navigate = @import("core/navigate.zig");
pub const core_support = @import("core/support.zig");
pub const core_servant_face = @import("core/servant_face.zig");
pub const core_interlude_strategy = @import("core/interlude_strategy.zig");
pub const core_battle_planner = @import("core/battle_planner.zig");
pub const core_battlemeta = @import("core/battlemeta.zig");
pub const core_mystic_code = @import("core/mystic_code.zig");

test {
    _ = api;
    _ = engine;
    _ = vision;
    _ = device;
    _ = ocr;
    _ = ort;
    _ = opencv_shim;
    _ = png;
    _ = tables;
    _ = core_context;
    _ = core_keys;
    _ = core_card;
    _ = core_turn;
    _ = core_battle;
    _ = core_presets;
    _ = core_plan;
    _ = core_task_farm;
    _ = core_detect;
    _ = core_tasks;
    _ = core_task_farm;
    _ = core_task_mail;
    _ = core_task_login;
    _ = core_task_daily;
    _ = core_daily;
    _ = core_task_lottery;
    _ = core_task_scan;
    _ = core_task_enhance;
    _ = core_task_story;
    _ = core_task_misc;
    _ = core_navigate;
    _ = core_support;
    _ = core_servant_face;
    _ = core_interlude_strategy;
    _ = core_battle_planner;
    _ = core_battlemeta;
    _ = core_mystic_code;
    _ = notify;
    _ = notify_feishu;
    _ = feishu_ws;
    _ = ui_ws;
}

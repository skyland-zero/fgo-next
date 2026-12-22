//! 前后端契约（DTO + 路由常量）。
//!
//! 字段名统一采用 snake_case：
//! 前端 ui/src/types.ts 与本文件一一镜像；改一处必须改两处。
//! 本文件只放纯数据，不依赖任何实现。

pub const protocol_version: u32 = 3;
pub const server_version: []const u8 = "0.0.0-dev";

// 默认端口 60715：含生日 0715（6|0715）。该号落在 IANA Dynamic 段
// (49152-65535)，Windows 临时端口池也在这个范围，启动绑定有小概率
// 撞上临时分配——所以 main.zig 的监听做了 60715→60724 顺序顺延兜底。
// 开发/回放实例用 60716。
pub const default_addr: []const u8 = "127.0.0.1:60715";
pub const dev_addr: []const u8 = "127.0.0.1:60716";

pub const status_route = "/api/status";
pub const version_route = "/api/version";
pub const game_route = "/api/game";
pub const devices_route = "/api/devices";
pub const connect_route = "/api/device/connect";
pub const tasks_route = "/api/tasks";
pub const task_start_route = "/api/tasks/start";
pub const task_stop_route = "/api/tasks/stop";
pub const screenshot_route = "/api/screenshot";
pub const events_route = "/api/events";
pub const reload_route = "/api/admin/reload";
/// 性能监控快照（GET ?since=N&run_id=R&limit=L，与 WS `perf` 命令响应一致）。
pub const perf_route = "/api/perf";
/// 性能监控历史：列出已落盘的任务运行 / 读取某次运行的样本（REST fallback + MCP）。
pub const perf_runs_route = "/api/perf/runs";
pub const perf_history_route = "/api/perf/history";
/// UI WebSocket 主通道（复用 60715 HTTP Upgrade）。
pub const ui_ws_route = "/ws/ui";

// 通知面（可插拔渠道：飞书为第一个实现，后续可加钉钉/Telegram 等）。
pub const notify_config_route = "/api/notify/config";
pub const notify_status_route = "/api/notify/status";
pub const notify_test_route = "/api/notify/test";
pub const notify_register_begin_route = "/api/notify/register/begin";
pub const notify_register_poll_route = "/api/notify/register/poll";
pub const notify_register_cancel_route = "/api/notify/register/cancel";

/// 便携式 UI 设置（GET/PUT，落盘 <安装目录>\ui_settings.json；后端按 JSON 对象透传）。
pub const ui_settings_route = "/api/ui-settings";

// 引擎级定时排程（automation-server 内工作线程按到期时间启动任务）。
pub const scheduler_route = "/api/scheduler";
pub const scheduler_job_route = "/api/scheduler/job";
pub const scheduler_delete_route = "/api/scheduler/delete";
pub const scheduler_enable_route = "/api/scheduler/enable";
pub const scheduler_run_route = "/api/scheduler/run";

/// In-app self update (framework-owned): status/check/download/cancel/apply.
pub const update_status_route = "/api/update/status";
pub const update_check_route = "/api/update/check";
pub const update_download_route = "/api/update/download";
pub const update_cancel_route = "/api/update/cancel";
pub const update_apply_route = "/api/update/apply";

pub const Status = struct {
    connected: bool = false,
    device: []const u8 = "",
    task_id: []const u8 = "",
    task_name: []const u8 = "",
    stage: []const u8 = "",
    turn: i64 = 0,
    progress: []const u8 = "",
    updated_at: []const u8 = "",
};

pub const VersionInfo = struct {
    impl: []const u8 = "zig",
    protocol: u32 = protocol_version,
    version: []const u8 = server_version,
    /// Installed build number from version.json (0 when unknown/dev).
    build: u64 = 0,
};

pub const DeviceInfo = struct {
    serial: []const u8,
    name: []const u8 = "",
    state: []const u8 = "",
    kind: []const u8 = "",
    is_emulator: bool = false,
    current: bool = false,
};

pub const OptionDef = struct {
    key: []const u8,
    label: []const u8,
    /// "text" | "number" | "bool" | "select" | "textarea"
    type: []const u8,
    default: []const u8 = "",
    choices: []const []const u8 = &.{},
    help: []const u8 = "",
    /// 可选 UI 元数据（追加字段，空/false 表示未提供）。
    section: []const u8 = "",
    advanced: bool = false,
    /// 与 choices 一一对应的中文标题；缺省时由前端回退原值。
    choice_titles: []const []const u8 = &.{},
};

pub const TaskDef = struct {
    id: []const u8,
    name: []const u8,
    description: []const u8 = "",
    options: []const OptionDef = &.{},
    /// 分组（基础流程/战斗相关/日常行为/其他），附加字段，空=未分组。
    group: []const u8 = "",
    /// 可选任务成熟度/阶段（如 骨架/待校准/已实机），追加字段。
    phase: []const u8 = "",
    hint: []const u8 = "",
    confirm_text: []const u8 = "",
};

/// 通知渠道配置（kind 决定渠道实现，扩展字段由具体渠道解析）。
/// 只增字段不改语义；Secret 在 GET 响应里置空并用 has_* 标记"已保存，留空不修改"。
pub const NotifyChannelConfig = struct {
    id: []const u8 = "",
    kind: []const u8 = "",
    enabled: bool = true,
    mode: []const u8 = "",
    app_id: []const u8 = "",
    app_secret: []const u8 = "",
    domain: []const u8 = "",
    receive_id_type: []const u8 = "open_id",
    receive_id: []const u8 = "",
    webhook_url: []const u8 = "",
    webhook_secret: []const u8 = "",
    allowed_users: []const []const u8 = &.{},
    realtime: bool = true,
    notify_events: []const []const u8 = &.{ "start", "stop", "error", "progress" },
    progress_cooldown_s: i64 = 60,
    /// 自动日志推送间隔（秒，0=关闭；仅在有新日志时推送消息卡片，默认 60）。
    log_push_interval_s: i64 = 60,
    /// 每次最多推送最新多少条日志（1..50，默认 30）。
    log_push_max: i64 = 30,
    /// 响应附带（保存时忽略）。
    has_app_secret: bool = false,
    has_webhook_secret: bool = false,
    status: []const u8 = "idle",
    last_error: []const u8 = "",
};

pub const NotifyConfig = struct {
    version: u32 = 1,
    channels: []const NotifyChannelConfig = &.{},
};

/// 便携式 UI 设置（GET/PUT /api/ui-settings，落盘 <安装目录>\ui_settings.json）。
/// 后端按 opaque JSON 对象透传，具体载荷字段由前端持久化层定义并向后兼容扩展：
/// { version, prefs, task_opts, profile, notify_draft, recent_quests }。
pub const UiSettings = struct {
    version: u32 = 1,
};

pub const NotifyStatus = struct {
    configured: bool = false,
    channels: []const NotifyChannelConfig = &.{},
    last_error: []const u8 = "",
};

pub const NotifyRegisterBegin = struct {
    session: []const u8 = "",
    url: []const u8 = "",
    user_code: []const u8 = "",
    expires_in: i64 = 600,
    interval_s: i64 = 5,
};

pub const NotifyRegisterPoll = struct {
    state: []const u8 = "pending", // pending | success | denied | expired | error
    app_id: []const u8 = "",
    app_secret: []const u8 = "",
    open_id: []const u8 = "",
    message: []const u8 = "",
};

/// 定时排程任务（GET /api/scheduler 与 MCP scheduler_list 返回）。
/// kind: "interval"（每 every_minutes 分钟）| "daily"（本地时间 times="HH:MM,HH:MM"）。
pub const SchedulerJob = struct {
    id: []const u8 = "",
    name: []const u8 = "",
    task_id: []const u8 = "",
    /// 传给任务的原始选项 JSON 字符串（对象），例如 {"times":1}。
    opts_json: []const u8 = "{}",
    enabled: bool = true,
    kind: []const u8 = "interval",
    every_minutes: i64 = 60,
    times: []const u8 = "",
    /// daily 时区的 UTC 偏移（分钟，默认 480 = UTC+8）。
    utc_offset_minutes: i32 = 480,
    next_due_ms: i64 = 0,
    last_run_ms: i64 = 0,
    last_run_id: u64 = 0,
    last_error: []const u8 = "",
};

pub const SchedulerState = struct {
    version: u32 = 1,
    running: bool = false,
    jobs: []const SchedulerJob = &.{},
};

pub const UpdateProgress = struct {
    received: u64 = 0,
    total: u64 = 0,
};

/// Self-update status: GET /api/update/status (and replies of check/download/cancel/apply).
/// state: idle | checking | up_to_date | available | downloading | ready | applying | error
pub const UpdateStatus = struct {
    installed: bool = false,
    can_update: bool = false,
    current_version: []const u8 = server_version,
    current_build: u64 = 0,
    state: []const u8 = "idle",
    version: []const u8 = "",
    notes: []const u8 = "",
    is_delta: bool = false,
    progress: UpdateProgress = .{},
    @"error": []const u8 = "",
    last_update_ok: bool = true,
    last_update_version: []const u8 = "",
    last_update_error: []const u8 = "",
};

pub const Event = struct {
    /// "log" | "status" | "frame" | "error"
    kind: []const u8,
    time: []const u8 = "",
    level: []const u8 = "",
    message: []const u8 = "",
    /// frame 事件附带：帧序号，UI 据此去重拉截图。
    seq: ?u64 = null,
    status: ?Status = null,
};

const std = @import("std");

/// 把字符串按 JSON 规则转义后写入 writer（不含外层引号）。
pub fn writeJsonStringContent(writer: *std.Io.Writer, s: []const u8) !void {
    for (s) |ch| {
        switch (ch) {
            '"' => try writer.writeAll("\\\""),
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => if (ch < 0x20) {
                try writer.print("\\u{x:0>4}", .{ch});
            } else {
                try writer.writeByte(ch);
            },
        }
    }
}

// ---------------------------------------------------------------- 性能监控

/// 单秒采样。`null` = 本秒无对应调用（折线断开）。耗时单位 ms，CPU 为全核心百分比。
pub const max_perf_phases: usize = 8;
pub const max_perf_counters: usize = 4;

/// 单秒通用周期/阶段平均耗时（ms）。各槽位语义由游戏包约定，框架不解释业务含义。
pub const PhaseSample = struct {
    total_avg: f64 = 0,
    phase_avg: [max_perf_phases]f64 = @splat(0),
};

/// 全程通用周期/阶段统计（avg/peak 覆盖整次任务运行）。
pub const CyclePerf = struct {
    total_avg: f64 = 0,
    total_peak: f64 = 0,
    phase_avg: [max_perf_phases]f64 = @splat(0),
    phase_peak: [max_perf_phases]f64 = @splat(0),
    cycles: u64 = 0,
    counters: [max_perf_counters]u64 = @splat(0),
};

pub const PerfSample = struct {
    t_ms: i64 = 0,
    elapsed_ms: u64 = 0,
    cpu_pct: f64 = 0,
    /// 等效核数 = cpu_pct * cores / 100。
    cpu_cores: f64 = 0,
    mem_mb: f64 = 0,
    /// 进程级峰值工作集 / 提交大小（MB，单调，非任务窗口值；API 缺失时为 0）。
    proc_peak_ws_mb: f64 = 0,
    commit_mb: f64 = 0,
    capture_ms: ?f64 = null,
    post_ms: ?f64 = null,
    match_ms: ?f64 = null,
    ocr_ms: ?f64 = null,
    fps: f64 = 0,
    skip_rate: f64 = 0,
    /// 批量匹配中真正并发派发的比例（0..1，无批量调用时为 0）。
    batch_parallel_rate: f64 = 0,
    /// 本秒 OCR 批 ROI 总数 / 批调用数（无 OCR 时为 null）。
    ocr_batch_rois: ?u64 = null,
    ocr_batch_calls: ?u64 = null,
    /// 本秒通用周期各阶段平均耗时（无周期完成时为 null）。
    cycle: ?PhaseSample = null,
};

/// 全程统计；avg/peak 覆盖整次任务运行，不受环形缓冲长度影响。
pub const PerfStats = struct {
    cores: u32 = 1,
    cpu_avg: f64 = 0,
    cpu_peak: f64 = 0,
    mem_avg: f64 = 0,
    mem_peak: f64 = 0,
    capture_avg: f64 = 0,
    capture_peak: f64 = 0,
    post_avg: f64 = 0,
    post_peak: f64 = 0,
    frame_avg: f64 = 0,
    frame_peak: f64 = 0,
    match_avg: f64 = 0,
    match_peak: f64 = 0,
    ocr_avg: f64 = 0,
    ocr_peak: f64 = 0,
    fps_avg: f64 = 0,
    fps_peak: f64 = 0,
    skip_rate: f64 = 0,
    match_hit_rate: f64 = 0,
    ocr_hit_rate: f64 = 0,
    ocr_batch_ratio: f64 = 0,
    prefilter_skip: u64 = 0,
    taps: u64 = 0,
    /// 批量匹配中真正并发派发的比例（0..1）。
    batch_parallel_rate: f64 = 0,
    ocr_batch_calls: u64 = 0,
    ocr_batch_rois: u64 = 0,
    /// 进程级峰值工作集 / 提交大小（字节换算 MB，单调，非任务窗口值）。
    proc_peak_ws_mb: f64 = 0,
    commit_mb: f64 = 0,
    /// 通用周期各阶段统计（仅记录了周期的游戏任务有值）。
    cycle: CyclePerf = .{},
};

pub const PerfSnapshot = struct {
    running: bool = false,
    sampling: bool = false,
    interval_ms: u32 = 1000,
    run_id: u64 = 0,
    /// 本次运行已产生的样本总数（增量游标）。
    sample_count: u64 = 0,
    /// true = samples 为当前缓冲内容（客户端应整体替换）；false = 仅 since 之后的增量。
    resync: bool = true,
    samples: []const PerfSample = &.{},
    stats: PerfStats = .{},
};

/// 历史列表中的一次任务运行摘要（来自落盘的 meta.json）。
pub const PerfRunSummary = struct {
    run_id: u64 = 0,
    task_name: []const u8 = "",
    started_ms: i64 = 0,
    ended_ms: i64 = 0,
    sample_count: u64 = 0,
    cpu_avg: f64 = 0,
    cpu_peak: f64 = 0,
    mem_peak: f64 = 0,
    frame_avg: f64 = 0,
    match_avg: f64 = 0,
    ocr_avg: f64 = 0,
};

pub const PerfRunList = struct {
    runs: []const PerfRunSummary = &.{},
    /// 历史目录路径（调试展示用）。
    dir: []const u8 = "",
};

/// 单次历史运行的样本（与实时 PerfSnapshot 同语义，增量游标）。
pub const PerfHistory = struct {
    run_id: u64 = 0,
    task_name: []const u8 = "",
    sample_count: u64 = 0,
    resync: bool = true,
    samples: []const PerfSample = &.{},
    stats: PerfStats = .{},
};

test "JSON 字符串转义" {
    const testing = std.testing;
    var aw = std.Io.Writer.Allocating.init(testing.allocator);
    defer aw.deinit();
    try writeJsonStringContent(&aw.writer, "a\"b\\c\nd\te\x01f");
    try testing.expectEqualStrings("a\\\"b\\\\c\\nd\\te\\u0001f", aw.writer.buffered());
}

test "默认端口包含生日并落在顺延区间内" {
    const testing = @import("std").testing;
    try testing.expectEqualStrings("127.0.0.1:60715", default_addr);
    try testing.expectEqualStrings("127.0.0.1:60716", dev_addr);
    try testing.expectEqual(@as(u32, 3), protocol_version);
}

//! 导航弹窗全序仲裁（2026-12-13）：移植达芬奇工房（MIT，只读参考）
//! `cn_nav.rs::arbitrate_cn_modal` + `runner/results/defeat_guard.rs` 的判决树。
//!
//! 核心纪律：**危险弹窗（AP 恢复 / 续关 / 消耗圣晶石令咒）永不因同时出现
//! 「关闭/取消」而降级**；安全提示才可点关闭，且点击点取已识别区域中心。
//! automation 的 OCR 只返回文本（无 fragment 置信度/位置），故用多个小 ROI
//! 分别 OCR 后按词表判决；归一化 ROI 可直接照搬（同为 16:9）。

const std = @import("std");
const context = @import("fgo_next").context;
const vision = @import("fgo_next").vision;

const Allocator = std.mem.Allocator;

pub const DangerKind = enum { ap_recovery, defeat_or_revive };

pub const GuardDecision = union(enum) {
    pause_danger: struct { kind: DangerKind, reason: []const u8 },
    dismiss: struct { point: Point, message: []const u8 },
    none,
};

pub const Point = struct { x: f64, y: f64 };

const NormRect = struct { x: f64, y: f64, w: f64, h: f64 };

// 参考 `cn_nav.rs:43-66` / `modals.rs:3-14`：归一化，可直接用（16:9）。
const body_area = NormRect{ .x = 0.16, .y = 0.12, .w = 0.68, .h = 0.76 };
const title_area = NormRect{ .x = 0.22, .y = 0.08, .w = 0.56, .h = 0.58 };
const button_area = NormRect{ .x = 0.35, .y = 0.72, .w = 0.30, .h = 0.19 };
const left_button_area = NormRect{ .x = 0.20, .y = 0.70, .w = 0.30, .h = 0.16 };

fn px(r: NormRect) vision.Rect {
    return .{
        .x = @intFromFloat(r.x * 1280.0),
        .y = @intFromFloat(r.y * 720.0),
        .w = @intFromFloat(r.w * 1280.0),
        .h = @intFromFloat(r.h * 720.0),
    };
}

fn center(r: NormRect) Point {
    return .{ .x = r.x + r.w / 2.0, .y = r.y + r.h / 2.0 };
}

fn compact(alloc: Allocator, text: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    for (text) |c| {
        if (c == ' ' or c == '\t' or c == '\r' or c == '\n') continue;
        try out.append(alloc, c);
    }
    return out.toOwnedSlice(alloc);
}

fn anyContains(text: []const u8, needles: []const []const u8) bool {
    for (needles) |n| {
        if (std.mem.indexOf(u8, text, n) != null) return true;
    }
    return false;
}

fn both(text: []const u8, a: []const []const u8, b: []const []const u8) bool {
    return anyContains(text, a) and anyContains(text, b);
}

/// `defeat_guard.rs:161-185`：AP 恢复词表。
pub fn containsApRecoveryPrompt(text: []const u8) bool {
    const words = [_][]const u8{
        "行动力回复",
        "回复行动力",
        "恢复行动力",
        "行动力恢复",
        "AP恢复",
        "恢复AP",
        "黄金果实",
        "白银果实",
        "赤铜果实",
        "青铜果实",
        "青铜树苗",
        "使用果实",
    };
    if (anyContains(text, &words)) return true;
    return both(text, &.{ "果实", "圣晶石", "行动力" }, &.{ "回复", "恢复" });
}

/// `defeat_guard.rs:187-210`：明确消耗/续关词表（危险核心）。
pub fn containsExplicitRevivePrompt(text: []const u8) bool {
    const cost = [_][]const u8{
        "使用圣晶石",
        "消耗1个圣晶石",
        "使用1个圣晶石",
        "消耗3划令咒",
        "消耗三划令咒",
        "使用令咒",
        "消耗圣晶石",
        "消耗令咒",
    };
    if (anyContains(text, &cost)) return true;
    if (both(text, &.{ "圣晶石", "令咒" }, &.{ "继续", "复活", "撤退" })) return true;
    if (std.mem.indexOf(u8, text, "是否续关") != null or
        std.mem.indexOf(u8, text, "是否继续战斗") != null) return true;
    if (both(text, &.{ "继续战斗", "续关" }, &.{"撤退"})) return true;
    return false;
}

/// `defeat_guard.rs:212-226`：败北词表。
pub fn containsDefeatRevivePrompt(text: []const u8) bool {
    const defeat = [_][]const u8{ "败北", "战斗失败", "全灭", "战败" };
    return anyContains(text, &defeat) or containsExplicitRevivePrompt(text);
}

const strategy_headers = [_][]const u8{ "攻略提示", "战斗提示", "关卡提示", "关卡情报", "特攻情报", "活动加成" };
const safe_info_headers = [_][]const u8{ "编成限制", "编成条件", "新地点开放", "领取结果", "关卡通关" };
const forbidden_headers = [_][]const u8{
    "圣晶石",
    "令咒",
    "果实",
    "败北",
    "战斗失败",
    "全灭",
    "战败",
    "续关",
    "消耗",
    "错误",
};

/// 纯全序判决：`cn_nav.rs:410-465`。**危险判定先于任何关闭按钮**。
pub fn arbitrate(
    screen_is_ap_recovery: bool,
    body: []const u8,
    title: []const u8,
    button: []const u8,
) GuardDecision {
    if (screen_is_ap_recovery or containsApRecoveryPrompt(body) or containsApRecoveryPrompt(title)) {
        return .{ .pause_danger = .{
            .kind = .ap_recovery,
            .reason = "出现 AP 恢复弹窗，已安全暂停，绝不消耗苹果或圣晶石",
        } };
    }
    if (containsExplicitRevivePrompt(body) or containsExplicitRevivePrompt(title)) {
        return .{ .pause_danger = .{
            .kind = .defeat_or_revive,
            .reason = "检测到续关/资源消耗提示，已安全暂停，绝不消耗圣晶石或令咒",
        } };
    }

    // 安全攻略提示：header + 单个「关闭」（即使正文提到「视为败北」也允许）。
    if (anyContains(title, &strategy_headers) and anyContains(button, &.{"关闭"})) {
        return .{ .dismiss = .{ .point = center(button_area), .message = "关闭攻略提示" } };
    }

    // 其它败北措辞（无已确认安全 header）→ 危险。
    if (containsDefeatRevivePrompt(body) or containsDefeatRevivePrompt(title)) {
        return .{ .pause_danger = .{
            .kind = .defeat_or_revive,
            .reason = "检测到败北/续关提示，已安全暂停，绝不消耗圣晶石或令咒",
        } };
    }

    // 安全只读信息弹窗（编成限制等）：header 且不含危险词，且有「关闭」。
    if (anyContains(title, &safe_info_headers) and
        !anyContains(title, &forbidden_headers) and
        anyContains(button, &.{"关闭"}))
    {
        return .{ .dismiss = .{ .point = center(button_area), .message = "关闭信息提示" } };
    }

    // 可选功能提示（如日历提醒）：左侧「取消」，非消耗。
    return .none;
}

/// 从当前帧探测弹窗。危险 → 停机；安全 → 返回取识别区域中心的 dismiss 点。
pub fn probe(ctx: *const context.Context, alloc: Allocator, screen_is_ap_recovery: bool) !GuardDecision {
    // 三区一次批 OCR（缓存命中/批推理由 Context 处理）；批失败退回逐区，行为不变。
    const probe_rois = [_]vision.Rect{ px(body_area), px(title_area), px(button_area) };
    var body_raw: []const u8 = "";
    var title_raw: []const u8 = "";
    var button_raw: []const u8 = "";
    const ocr_alloc = ctx.deps.allocator;
    if (ctx.ocrTextBatch(&probe_rois)) |batch| {
        body_raw = batch[0];
        title_raw = batch[1];
        button_raw = batch[2];
        ocr_alloc.free(batch);
    } else |_| {
        body_raw = ctx.ocrText(probe_rois[0]) catch "";
        title_raw = ctx.ocrText(probe_rois[1]) catch "";
        button_raw = ctx.ocrText(probe_rois[2]) catch "";
    }
    defer if (body_raw.len > 0) ocr_alloc.free(body_raw);
    defer if (title_raw.len > 0) ocr_alloc.free(title_raw);
    defer if (button_raw.len > 0) ocr_alloc.free(button_raw);

    const body = try compact(alloc, body_raw);
    defer alloc.free(body);
    const title = try compact(alloc, title_raw);
    defer alloc.free(title);
    const button = try compact(alloc, button_raw);
    defer alloc.free(button);

    return arbitrate(screen_is_ap_recovery, body, title, button);
}

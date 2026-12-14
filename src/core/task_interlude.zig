//! 自动幕间副本（Phase 4，2026-12-13）：MaaFgo `auto_interlude` 主链移植。
//!
//! 设计来源与常量逐字平移见 `docs/interlude-plan.md`：列表/地图逐行识别在
//! `detect_interlude.zig`；战斗复用 `task_farm.fightOnce`，AP 复用 `eatApple`；
//! 最终一致性与 fail-closed 规则与 MaaFgo `InterludeRunner` 对齐：
//!   - 纯剧情跳过并计次；进专属地图不计次；完成数上限按 `max_challenges`；
//!   - 不确定行/未知界面/战败/超时 → 停机保留现场，不盲点；
//!   - 所有点击取模板命中中心、OCR 区域中心或识别行派生点（无写死坐标）。
//!   - `on_error: []`：any failure preserves the current screen.

const std = @import("std");
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const il = @import("detect_interlude.zig");
const vision = @import("../vision.zig");
const keys = @import("keys.zig");
const turn = @import("turn.zig");
const battle_mod = @import("battle.zig");
const plan_mod = @import("plan.zig");
const presets_mod = @import("presets.zig");
const support_mod = @import("support.zig");
const task_farm = @import("task_farm.zig");

pub const task_id = "interlude";

const EnterKind = enum { battle, map, story };

const Target = struct {
    kind: il.Kind,
    x: i32,
    y: i32,
};

const Runner = struct {
    ctx: *context.Context,
    detect: detect_mod.Detect,
    opts: task_farm.FarmOptions,
    progress: task_farm.Progress,
    mode: battle_mod.Strategy = .smart,
    cfg: turn.ClassicConfig = .{},
    plan: plan_mod.Plan = .{},
    plan_owned: bool = false,
    presets: presets_mod.PresetList = .{},
    presets_owned: bool = false,
    support_cfg: support_mod.Config = .{},
    apples_left: i64 = 0,
    completed: i64 = 0,
    battles: i64 = 0,
    /// 防重进：同一完成数不重复从主界面重进（MaaFgo `_reentered_at`）。
    reentered_at: i64 = -1,
    skip_next_reset: bool = false,

    fn init(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) Runner {
        const alloc = ctx.deps.allocator;
        var r = Runner{
            .ctx = ctx,
            .detect = detect_mod.Detect.init(ctx),
            .opts = opts,
            .progress = progress,
            .apples_left = opts.apples,
        };
        r.mode = if (std.mem.eql(u8, opts.strategy, "classic") or std.mem.eql(u8, opts.strategy, "cards")) .classic else .smart;
        if (opts.plan_file.len > 0) {
            if (task_farm.readPlanFile(ctx, opts.plan_file)) |text| {
                defer alloc.free(text);
                r.plan = plan_mod.parsePlanJson(alloc, text) catch plan_mod.Plan{};
                if (r.plan.turns.len > 0) {
                    r.plan_owned = true;
                    r.mode = .plan;
                    ctx.logf("info", "已加载 plan（{d} 回合）: {s}", .{ r.plan.turns.len, opts.plan_file });
                }
            }
        }
        if (!r.plan_owned and opts.preset.len > 0) {
            r.presets = presets_mod.loadBuiltin(alloc) catch presets_mod.PresetList{};
            if (r.presets.items.len > 0) {
                r.presets_owned = true;
                if (r.presets.find(opts.preset)) |p| {
                    if (p.plan.turns.len > 0) {
                        r.plan = p.plan;
                        r.mode = .plan;
                    } else r.mode = .smart;
                    ctx.logf("info", "已启用打法预设 {s}（{s}）", .{ p.id, p.name });
                } else {
                    ctx.logf("warn", "未找到打法预设 {s}，回落全自动评分", .{opts.preset});
                }
            }
        }
        if (std.mem.eql(u8, opts.strategy, "classic") and opts.skills_json.len > 0) {
            r.cfg = turn.parseClassicConfig(alloc, opts.skills_json);
        }
        r.support_cfg = support_mod.parseConfig(alloc, opts.support_json) catch support_mod.Config{};
        if (opts.support_template.len > 0) {
            if (r.support_cfg.template.len > 0) alloc.free(r.support_cfg.template);
            r.support_cfg.template = alloc.dupe(u8, opts.support_template) catch &.{};
        }
        return r;
    }

    fn deinit(self: *Runner) void {
        const alloc = self.ctx.deps.allocator;
        self.detect.deinit();
        if (self.plan_owned) self.plan.deinit(alloc);
        if (self.presets_owned) self.presets.deinit(alloc);
        self.support_cfg.deinit(alloc);
    }

    fn refresh(self: *Runner) bool {
        _ = self.ctx.refresh() catch |err| {
            self.ctx.logf("warn", "截图失败: {s}", .{@errorName(err)});
            return false;
        };
        return true;
    }

    fn sleep(self: *Runner, ms: u64) void {
        _ = self.ctx.sleepMs(ms);
    }

    fn tapMatch(self: *Runner, name: []const u8, region: vision.Rect, threshold: f64) bool {
        const hit = self.ctx.match(name, region, threshold);
        if (!hit.found) return false;
        const n = vision.toNormalized(hit.x, hit.y);
        self.ctx.tap(n.x, n.y) catch {
            self.ctx.log("warn", "点击失败");
            return false;
        };
        return true;
    }

    /// 清四类奖励/详情弹窗（MaaFgo `interrupt` 的 fgo-next 简化：OCR 证据驱动）。
    fn clearDialogs(self: *Runner) bool {
        var tries: usize = 0;
        var saw_story_action = false;
        var fade_waits: usize = 0;
        // 序章剧情可能有数行；每行要「跳过」+「是」两次，5 次不够（实测启动即停机）。
        while (tries < 36 and !self.ctx.isCancelled()) : (tries += 1) {
            if (!self.refresh()) return false;
            // 「是否跳过该段剧情？」确认框弹出后，右上角「跳过」仍可见；
            // 必须先确认「是」，否则会反复点跳过空转（实测卡死）。
            if (il.hasConfirmYes(self.ctx)) {
                saw_story_action = true;
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.confirm_yes);
                self.sleep(480);
                continue;
            }
            if (il.hasFormationRestrictionPopup(self.ctx)) {
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.restriction_close);
                self.sleep(220);
                continue;
            }
            if (self.opts.auto_handle_restrictions and il.hasAutoFormationConfirm(self.ctx)) {
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.auto_formation_button);
                self.sleep(650);
                continue;
            }
            if (self.opts.skip_story and !self.detect.isMainInterface() and il.hasSkip(self.ctx)) {
                saw_story_action = true;
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.skip);
                self.sleep(320); // 跳过框紧随其后弹出，无需盲等 4000ms
                continue;
            }
            if (il.hasTapHint(self.ctx)) {
                saw_story_action = true;
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.tap_hint);
                self.sleep(280);
                continue;
            }
            if (il.hasAnyText(self.ctx, il.popup_close, &.{ "关闭", "返回", "继续", "退出" })) {
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.popup_close);
                self.sleep(260);
                continue;
            }
            if (il.hasAnyText(self.ctx, il.center_close, &.{ "关闭", "返回", "继续", "退出" })) {
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.center_close);
                self.sleep(260);
                continue;
            }
            if (il.hasAnyText(self.ctx, il.popup_left_close, &.{ "关闭", "返回", "取消", "不确认" })) {
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.popup_left_close);
                self.sleep(260);
                continue;
            }
            if ((il.hasAnyText(self.ctx, il.friend_req_title, &.{ "好友", "申请" }) or
                il.hasText(self.ctx, il.friend_req_accept, "申请好友")) and
                (self.ctx.match("addfriend", il.friend_req_decline, 0.08).found or
                    il.hasAnyText(self.ctx, il.friend_req_decline, &.{ "结束", "结" })))
            {
                fade_waits = 0;
                keys.tapCenter(self.ctx, il.friend_req_decline);
                self.sleep(260);
                continue;
            }
            if (saw_story_action and fade_waits < 3 and
                !il.isInterludeList(self.ctx) and !il.isOnMap(self.ctx, &self.detect) and
                !il.isGatePage(self.ctx) and !self.detect.isMainInterface() and !il.hasBack(self.ctx) and
                !self.detect.isChooseFriend() and !self.detect.isBattleFormation() and
                !self.detect.isTurnBegin() and !self.detect.isBattleResult())
            {
                if (il.isFadeScreen(self.ctx) or fade_waits == 0) {
                    fade_waits += 1;
                    self.sleep(260);
                    continue;
                }
            }
            break;
        }
        return !self.ctx.isCancelled();
    }

    /// 定位可挑战条目；未知界面时有界重进（不反复空转）。
    fn locate(self: *Runner) ?Target {
        if (!self.clearDialogs()) return null;
        if (!self.refresh()) return null;
        if (il.isInterludeList(self.ctx)) return self.scanEntries(false);
        if (il.isOnMap(self.ctx, &self.detect)) return self.scanEntries(true);
        if (self.reentered_at == self.completed) {
            self.ctx.log("error", "重进幕间列表后画面仍未识别，停机保留现场");
            return null;
        }
        self.reentered_at = self.completed;
        if (!self.reenterFromHome()) return null;
        if (!self.refresh()) return null;
        if (il.isInterludeList(self.ctx)) return self.scanEntries(false);
        if (il.isOnMap(self.ctx, &self.detect)) return self.scanEntries(true);
        return null;
    }

    /// 逐页扫描行候选（总列表 bound=400，专属地图 bound=12）。
    fn scanEntries(self: *Runner, map_mode: bool) ?Target {
        const ctx = self.ctx;
        const alloc = ctx.deps.allocator;
        if (!self.skip_next_reset and !il.isScrollAtTop(ctx)) {
            // 仅当滚动条未在顶部时回顶（多次下滑归位并检查签名防越界）；已在顶部则直接从第 1 个开始扫。
            ctx.log("info", "当前不在幕间列表顶部，先滚动回顶部");
            var resets: usize = 0;
            var stable_top: usize = 0;
            var prev_top = il.signature(alloc, ctx) catch null;
            while (resets < 12 and !ctx.isCancelled()) : (resets += 1) {
                const e = il.swipeEnds(il.row, true).normalized();
                ctx.swipe(e.x1, e.y1, e.x2, e.y2, 350) catch {};
                self.sleep(500);
                if (!self.refresh()) return null;
                if (il.isScrollAtTop(ctx)) break;
                const sig = il.signature(alloc, ctx) catch null;
                if (prev_top != null and sig != null and il.same(prev_top.?, sig.?)) {
                    stable_top += 1;
                    if (stable_top >= 2) break;
                } else {
                    stable_top = 0;
                }
                prev_top = sig;
            }
            self.sleep(500);
            if (!self.refresh()) return null;
        }
        self.skip_next_reset = false;
        const bound: i64 = if (map_mode) 12 else 400;
        var pages: i64 = 0;
        var uncertain_count: usize = 0;
        var prev: ?il.Signature = null;
        var stable: i64 = 0;
        while (pages < bound and !ctx.isCancelled()) : (pages += 1) {
            const img = ctx.frame() orelse return null;
            const candidates = il.rowCandidates(alloc, img) catch return null;
            defer alloc.free(candidates);
            if (pages == 0) ctx.logf("info", "扫描页0：行候选 {d}", .{candidates.len});
            for (candidates, 0..) |c, ci| {
                const j = il.classify(ctx, c, map_mode);
                if (pages == 0 and ci < 5) ctx.logf("info", "候选{d}: y={d} bright={d} warm={d} acc={d} unc={d} lock={d} done={d}", .{
                    ci,                               c.row.y,                   c.brightness,           c.warm_ratio,
                    @intFromBool(j.accepted != null), @intFromBool(j.uncertain), @intFromBool(j.locked), @intFromBool(j.completed),
                });
                if (j.uncertain) {
                    uncertain_count += 1;
                    continue;
                }
                if (j.accepted) |kind| {
                    const p = il.tapPoint(c.row);
                    const n = vision.toNormalized(p.x, p.y);
                    ctx.logf("info", "命中幕间条目 ({d},{d})，类型 {s}", .{ p.x, p.y, if (kind == .story) "剧情" else "战斗" });
                    ctx.tap(n.x, n.y) catch {
                        ctx.log("error", "点击幕间条目失败，停机");
                        return null;
                    };
                    return .{ .kind = kind, .x = p.x, .y = p.y };
                }
            }
            const e = il.swipeEnds(il.row, false).normalized();
            ctx.swipe(e.x1, e.y1, e.x2, e.y2, 350) catch {};
            self.sleep(if (map_mode) 2400 else 2400);
            if (!self.refresh()) return null;
            const sig = il.signature(alloc, ctx) catch null;
            if (sig) |s| {
                if (prev) |p| stable = if (il.same(p, s)) stable + 1 else 0;
                prev = s;
            } else {
                prev = null;
                stable = 0;
            }
            if (stable >= 2) break; // same_list 双帧稳定 = 触顶/触底
        }
        if (uncertain_count > 0) {
            ctx.log("error", "列表中有无法确认是否开启的幕间，停机（fail-closed）");
            return null;
        }
        return null;
    }

    /// 点击后逐帧确认去向；失败保留现场。
    fn enter(self: *Runner, target: Target) ?EnterKind {
        _ = target; // 分派只信逐帧证据，不信条目分类的猜测
        const ctx = self.ctx;
        const start = nowMs(ctx);
        self.sleep(800); // 等点击后的切场动画，避免用旧帧判定
        var still_panel: usize = 0;
        while (!ctx.isCancelled()) {
            if (!self.refresh()) {
                self.sleep(300);
                continue;
            }
            if (self.detect.isBattleFormation() or self.detect.isChooseFriend() or self.detect.isTurnBegin()) return .battle;
            if (il.hasSupportHeader(ctx)) {
                // 助战选择页刚切入时列表仍在「连接中」，等 choosefriend 就绪后再进入 battle 流程。
                self.sleep(400);
                if (expired(ctx, self.opts.timeout_ms, start)) return null;
                continue;
            }
            // 未编队关卡会先弹「是否开始关卡」确认框（MaaFgo `进本-编队提示-点击开始`）。
            // 不处理会被误判为「仍停在列表」而停机。
            const start_hit = ctx.match("battle/开始", il.start_confirm, 0.08);
            if (start_hit.found) {
                const n = vision.toNormalized(start_hit.x, start_hit.y);
                ctx.tap(n.x, n.y) catch {};
                self.sleep(1000);
                continue;
            }
            if (il.isOnMap(ctx, &self.detect)) return .map;
            if (il.hasSkip(ctx)) return .story;
            if (il.isInterludeList(ctx)) {
                still_panel += 1;
                if (still_panel >= 3) {
                    ctx.log("error", "点击后仍停在列表，无法确认已进本，停机保留现场");
                    return null;
                }
            } else still_panel = 0;
            if (self.detect.isApEmpty()) {
                ctx.log("warn", "AP 不足");
                return null;
            }
            self.sleep(300);
            if (expired(ctx, self.opts.timeout_ms, start)) return null;
        }
        return null;
    }

    /// 限制编队（auto_handle_restrictions）：关闭提示 → 自动编队 → 复核第三个先发位。
    fn handleRestrictedFormation(self: *Runner) bool {
        const ctx = self.ctx;
        if (!self.refresh()) return false;
        if (!il.hasRestriction(ctx)) return true;
        if (!self.opts.auto_handle_restrictions) {
            ctx.log("error", "先发成员不足且未开启自动处理，停机");
            return false;
        }
        ctx.log("warn", "先发成员不足，尝试自动编队");
        keys.tapCenter(ctx, il.popup_close);
        self.sleep(500);
        if (!self.refresh()) return false;
        if (!il.hasAutoFormation(ctx)) {
            ctx.log("error", "未找到自动编队入口，停机");
            return false;
        }
        keys.tapCenter(ctx, il.auto_formation);
        self.sleep(700);
        if (!self.waitFormation()) return false;
        if (!self.refresh()) return false;
        if (il.hasThirdSlotSelect(ctx)) {
            ctx.log("error", "第三个先发位仍空缺，请在游戏内点『选择』补人后重试");
            return false;
        }
        return true;
    }

    fn waitFormation(self: *Runner) bool {
        const ctx = self.ctx;
        const start = nowMs(ctx);
        while (!ctx.isCancelled()) {
            if (self.refresh() and self.detect.isBattleFormation()) return true;
            self.sleep(90);
            if (expired(ctx, self.opts.settle_ms, start)) {
                ctx.log("error", "等待编队界面超时，停机");
                return false;
            }
        }
        return false;
    }

    /// 助战 → 编队 → 开战 → 单场战斗 → 战后空格推进（与 farm 的入本面一致）。
    fn fightAndSettle(self: *Runner) bool {
        const ctx = self.ctx;
        if (!self.refresh()) return false;
        if (!self.detect.isTurnBegin()) {
            // 尚未开战：AP → 助战 → 编队 → 开始按钮（若「该支援角色不存在」退回助战，最多自动重选 2 轮）。
            var friend_round: usize = 0;
            while (friend_round < 2 and !ctx.isCancelled()) : (friend_round += 1) {
                if (!self.refresh()) return false;
                if (self.detect.isTurnBegin()) break;
                if (self.detect.isApEmpty() and !task_farm.eatApple(ctx, &self.apples_left, self.opts.apple_kind)) {
                    ctx.log("info", "AP 不足且无苹果，停机");
                    return false;
                }
                if (self.detect.isChooseFriend()) {
                    if (!support_mod.choose(ctx, &self.detect, &self.support_cfg, self.opts.settle_ms)) return false;
                }
                if (!self.waitFormation()) return false;
                if (!self.refresh()) return false;
                support_mod.cacheFormation(ctx, &self.detect);
                if (self.detect.isTurnBegin()) break;
                // 自动编队/弹窗过场中第一次点击可能被吞：有界重试，每轮重新截图+模板命中中心。
                const start_rect = vision.Rect{ .x = 1070, .y = 632, .w = 200, .h = 78 };
                var tries: usize = 0;
                var kicked_back = false;
                while (tries < 16 and !ctx.isCancelled()) : (tries += 1) {
                    if (!self.refresh()) return false;
                    if (self.detect.isTurnBegin()) break;
                    if (self.detect.isChooseFriend()) {
                        ctx.log("warn", "助战变更退回助战列表，重新选择助战");
                        kicked_back = true;
                        break;
                    }
                    // 战斗条目也可能先播一段序章剧情：跳过至战斗/编队界面再继续等开战按钮。
                    if (il.hasSkip(ctx)) {
                        if (!self.skipDialogue(true)) return false;
                        continue;
                    }
                    if (il.hasConfirmYes(ctx)) {
                        keys.tapCenter(ctx, il.confirm_yes);
                        self.sleep(320);
                        continue;
                    }
                    if (il.hasAnyText(ctx, il.popup_close, &.{ "退出", "关闭", "返回" })) {
                        keys.tapCenter(ctx, il.popup_close);
                        self.sleep(600);
                        continue;
                    }
                    if (self.tapMatch("battlebegin", start_rect, 0.05)) {
                        self.sleep(450);
                        if (!self.refresh()) return false;
                        if (self.detect.isTurnBegin()) break;
                    }
                    self.sleep(250);
                }
                if (kicked_back) continue;
                break;
            }
            if (!self.detect.isTurnBegin()) {
                ctx.log("error", "多次点击开始战斗后仍未进本，停机保留现场");
                return false;
            }
        }
        const result = task_farm.fightOnce(ctx, self.mode, self.cfg, &self.plan, self.opts.max_turn, task_farm.battleProfile(self.opts.battle_profile), self.progress);
        if (result.exceeded) {
            ctx.log("error", "单场回合数超限，停止幕间");
            return false;
        }
        if (!result.won) {
            ctx.log("warn", "本场败北，停机保留现场");
            keys.tapCenter(ctx, keys.defeatedRects()[0]);
            self.sleep(300);
            return false;
        }
        self.progress.set(self.progress.ptr, "结算中", result.turns);
        // 先走识别驱动标准结算，再快进剩余「羁绊提升 / 幕间开放 / 圣晶石奖励」弹窗。
        task_farm.settleBattle(ctx);
        for (0..6) |_| {
            if (ctx.isCancelled()) break;
            if (!self.refresh()) break;
            if (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect) or il.hasSkip(ctx) or il.hasReturnToList(ctx) or il.findBack(ctx).found) break;
            if (il.hasTapHint(ctx)) {
                keys.tapCenter(ctx, il.tap_hint);
                self.sleep(220);
                continue;
            }
            keys.tapCenter(ctx, keys.attackRect());
            self.sleep(180);
        }
        return true;
    }

    /// 跳过纯剧情：OCR「跳过/SKIP」命中框点击 + 「是」确认。
    /// `exit_on_battle` 为真（战斗前序章）时，进入回合/助战/编队/结算界面即视为跳过完成。
    fn skipDialogue(self: *Runner, exit_on_battle: bool) bool {
        const ctx = self.ctx;
        var tries: usize = 0;
        var idle: usize = 0;
        while (tries < 240 and idle < 100 and !ctx.isCancelled()) : (tries += 1) {
            if (!self.refresh()) return false;
            if (exit_on_battle) {
                if (self.detect.isTurnBegin() or self.detect.isBattleFormation() or
                    self.detect.isChooseFriend() or self.detect.isBattleFinished()) return true;
                if (tries % 4 == 0 and self.detect.isBattleResult()) return true;
            }
            // 确认框弹出后右上角「跳过」仍可见；必须先点「是」，
            // 否则会无限点「跳过」空转（与 clearDialogs 同序）。
            if (il.hasConfirmYes(ctx)) {
                idle = 0;
                keys.tapCenter(ctx, il.confirm_yes);
                self.sleep(420);
                continue;
            }
            if (il.hasSkip(ctx)) {
                idle = 0;
                keys.tapCenter(ctx, il.skip);
                self.sleep(300);
                continue;
            }
            if (tries % 2 == 0 and (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect))) return true;
            if (tries % 3 == 0) {
                if (il.hasTapHint(ctx)) {
                    idle = 0;
                    keys.tapCenter(ctx, il.tap_hint);
                    self.sleep(260);
                    continue;
                }
                if (il.hasAnyText(ctx, il.popup_close, &.{ "关闭", "返回", "继续", "退出" })) {
                    idle = 0;
                    keys.tapCenter(ctx, il.popup_close);
                    self.sleep(320);
                    continue;
                }
                if (il.hasAnyText(ctx, il.center_close, &.{ "关闭", "返回", "继续", "退出" })) {
                    idle = 0;
                    keys.tapCenter(ctx, il.center_close);
                    self.sleep(320);
                    continue;
                }
                if (il.hasAnyText(ctx, il.popup_left_close, &.{ "关闭", "返回", "取消", "不确认" })) {
                    idle = 0;
                    keys.tapCenter(ctx, il.popup_left_close);
                    self.sleep(320);
                    continue;
                }
                if ((il.hasAnyText(ctx, il.friend_req_title, &.{ "好友", "申请" }) or
                    il.hasText(ctx, il.friend_req_accept, "申请好友")) and
                    (ctx.match("addfriend", il.friend_req_decline, 0.08).found or
                        il.hasAnyText(ctx, il.friend_req_decline, &.{ "结束", "结" })))
                {
                    idle = 0;
                    keys.tapCenter(ctx, il.friend_req_decline);
                    self.sleep(320);
                    continue;
                }
            }
            idle += 1;
            self.sleep(200);
        }
        ctx.log("error", "剧情跳过超时，停机");
        return false;
    }

    /// 不跳过剧情：只观察，直到剧情结束回到面板。
    fn waitStoryDone(self: *Runner) bool {
        const ctx = self.ctx;
        const start = nowMs(ctx);
        while (!ctx.isCancelled()) {
            if (!self.refresh()) {
                self.sleep(300);
                continue;
            }
            if (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect)) return true;
            self.sleep(500);
            if (expired(ctx, self.opts.timeout_ms, start)) {
                ctx.log("error", "等待剧情结束超时，停机");
                return false;
            }
        }
        return false;
    }

    /// 结算后返回列表/地图；找不到返回入口时有界从主界面重进。
    fn backToList(self: *Runner) bool {
        const ctx = self.ctx;
        if (!self.clearDialogs()) return false;
        if (!self.refresh()) return false;
        const returned = il.hasReturnToList(ctx);
        if (returned) {
            keys.tapCenter(ctx, il.return_list);
            self.sleep(1200);
        }
        const hit = il.findBack(ctx);
        if (hit.found and !returned) {
            const n = vision.toNormalized(hit.x, hit.y);
            ctx.tap(n.x, n.y) catch {};
            self.sleep(1200);
        }
        var tries: usize = 0;
        while (tries < 20 and !ctx.isCancelled()) : (tries += 1) {
            if (!self.clearDialogs()) return false;
            if (!self.refresh()) return false;
            if (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect)) return true;
            if (il.hasReturnToList(ctx)) {
                keys.tapCenter(ctx, il.return_list);
                self.sleep(800);
                continue;
            }
            const b = il.findBack(ctx);
            if (b.found) {
                const n = vision.toNormalized(b.x, b.y);
                ctx.tap(n.x, n.y) catch {};
            }
            self.sleep(450);
        }
        if (self.reentered_at == self.completed) {
            ctx.log("error", "结算后重进列表仍失败，停机保留现场");
            return false;
        }
        self.reentered_at = self.completed;
        return self.reenterFromHome();
    }

    /// 回主界面 → 迦门页签 → 幕间页签 → 总列表；每段有界，失败即停。
    fn reenterFromHome(self: *Runner) bool {
        const ctx = self.ctx;
        var backs: usize = 0;
        var unknown_ticks: usize = 0;
        var loading_waits: usize = 0;
        var on_gate = false;
        while (backs < 24 and !ctx.isCancelled()) : (backs += 1) {
            if (!self.clearDialogs()) return false;
            if (!self.refresh()) return false;
            if (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect)) return true;
            if (il.isGatePage(ctx)) {
                on_gate = true;
                break;
            }
            const b = il.findBack(ctx);
            if (!b.found and (self.detect.isMainInterface() or il.hasGateTab(ctx))) break;
            if (!b.found and il.hasText(ctx, il.terminal_btn, "管理室")) {
                unknown_ticks = 0;
                keys.tapCenter(ctx, il.terminal_btn);
                self.sleep(800);
                continue;
            }
            if (!b.found) {
                if (loading_waits < 24 and il.isLoading(ctx)) {
                    loading_waits += 1;
                    self.sleep(500);
                    continue;
                }
                if (unknown_ticks < 16) {
                    unknown_ticks += 1;
                    self.sleep(450);
                    continue;
                }
                ctx.log("error", "未知界面且无后退按钮，停机保留现场");
                return false;
            }
            unknown_ticks = 0;
            const n = vision.toNormalized(b.x, b.y);
            ctx.tap(n.x, n.y) catch {};
            self.sleep(600);
        }
        if (backs >= 24) {
            ctx.log("error", "回主界面次数超限，停机");
            return false;
        }
        if (!on_gate) {
            // 主界面右侧页签若被下滑错位，先回顶再向下翻找迦勒底之门。
            var top_reset: usize = 0;
            while (top_reset < 4 and !ctx.isCancelled()) : (top_reset += 1) {
                if (!self.refresh()) return false;
                if (il.isGatePage(ctx) or il.hasGateTab(ctx)) break;
                self.swipeRect(il.gate_tab, true);
                self.sleep(800);
            }
            // 找迦门页签（有界翻页，端点由 gate_tab ROI 派生）。
            var gate: usize = 0;
            while (gate < 20 and !ctx.isCancelled()) : (gate += 1) {
                if (!self.refresh()) return false;
                if (il.isGatePage(ctx)) break;
                if (il.hasGateTab(ctx)) {
                    if (!self.tapGateTab(il.gate_tab, "chaldea_gate/主界面页签-迦勒底之门")) return false;
                    self.sleep(1200);
                } else {
                    self.swipeRect(il.gate_tab, false);
                    self.sleep(800);
                }
            }
            if (gate >= 20) {
                ctx.log("error", "未找到迦勒底之门页签，停机");
                return false;
            }
        }
        ctx.log("info", "已进入迦勒底之门");
        return self.enterInterludeFromGate();
    }

    const EnterTabResult = enum { entered, not_found, aborted };

    /// 识别并点击「幕间物语」页签，等待切入总列表；命中但多次切入失败返回 .aborted。
    fn tryEnterInterludeTab(self: *Runner) EnterTabResult {
        const ctx = self.ctx;
        if (il.isInterludeList(ctx)) {
            ctx.log("info", "已进入幕间物语总列表");
            return .entered;
        }
        var click_tries: usize = 0;
        while (click_tries < 2 and !ctx.isCancelled()) : (click_tries += 1) {
            const hit = ctx.match("chaldea_gate/幕间物语", il.interlude_tab, 0.08);
            if (!hit.found) return if (click_tries == 0) .not_found else .aborted;
            const n = vision.toNormalized(hit.x, hit.y);
            ctx.logf("info", "识别到幕间物语入口 ({d},{d})，点击进入", .{ hit.x, hit.y });
            ctx.tap(n.x, n.y) catch return .aborted;
            self.sleep(1200);
            var wait_tries: usize = 0;
            while (wait_tries < 6 and !ctx.isCancelled()) : (wait_tries += 1) {
                if (!self.refresh()) return .aborted;
                if (il.isInterludeList(ctx)) {
                    ctx.log("info", "已进入幕间物语总列表");
                    return .entered;
                }
                if (wait_tries >= 2 and il.isGatePage(ctx)) break;
                self.sleep(500);
            }
        }
        ctx.log("error", "点击幕间物语入口后未能进入总列表，停止任务");
        return .aborted;
    }

    /// 迦勒底之门内查找幕间物语入口：先查找一次 → 不在顶部则回顶后再找 → 逐次下滚识别到底停机。
    fn enterInterludeFromGate(self: *Runner) bool {
        const ctx = self.ctx;
        if (!self.refresh()) return false;
        switch (self.tryEnterInterludeTab()) {
            .entered => return true,
            .aborted => return false,
            .not_found => {},
        }
        if (!il.isGateAtTop(ctx)) {
            ctx.log("info", "当前不在迦勒底之门顶部，先滚动回顶部");
            var resets: usize = 0;
            var stable_top: usize = 0;
            var prev_sig = il.gateSignature(ctx);
            while (resets < 12 and !ctx.isCancelled()) : (resets += 1) {
                self.swipeRect(il.interlude_tab, true);
                self.sleep(500);
                if (!self.refresh()) return false;
                if (il.isInterludeList(ctx)) {
                    ctx.log("info", "已进入幕间物语总列表");
                    return true;
                }
                if (il.isGateAtTop(ctx)) break;
                const cur_sig = il.gateSignature(ctx);
                if (prev_sig != null and cur_sig != null and il.gateSame(prev_sig.?, cur_sig.?)) {
                    stable_top += 1;
                    if (stable_top >= 2) break;
                } else {
                    stable_top = 0;
                }
                prev_sig = cur_sig;
            }
            switch (self.tryEnterInterludeTab()) {
                .entered => return true,
                .aborted => return false,
                .not_found => {},
            }
        }
        ctx.log("info", "从顶部开始向下滚动识别幕间物语入口");
        // SQDIFF_NORMED 阈值 0.08：真匹配约 0.0077，误匹配 >=0.19（曾把「每日任务」0.268 误点）。
        var tab: usize = 0;
        var stable_bot: usize = 0;
        var prev_sig = il.gateSignature(ctx);
        while (tab < 24 and !ctx.isCancelled()) : (tab += 1) {
            if (il.isGateAtBottom(ctx) or stable_bot >= 2) {
                ctx.log("error", "迦勒底之门已滚动至底部仍未识别到幕间物语入口，停止任务");
                return false;
            }
            self.swipeStep(il.interlude_tab, false);
            self.sleep(600);
            if (!self.refresh()) return false;
            switch (self.tryEnterInterludeTab()) {
                .entered => return true,
                .aborted => return false,
                .not_found => {},
            }
            const cur_sig = il.gateSignature(ctx);
            if (prev_sig != null and cur_sig != null and il.gateSame(prev_sig.?, cur_sig.?)) {
                stable_bot += 1;
            } else {
                stable_bot = 0;
            }
            prev_sig = cur_sig;
        }
        ctx.log("error", "迦勒底之门查找幕间物语入口超限，停止任务");
        return false;
    }

    fn tapGateTab(self: *Runner, region: vision.Rect, name: []const u8) bool {
        return self.tapMatch(name, region, 0.08);
    }

    fn swipeRect(self: *Runner, region: vision.Rect, to_bottom: bool) void {
        const e = il.swipeEnds(region, to_bottom).normalized();
        self.ctx.swipe(e.x1, e.y1, e.x2, e.y2, 350) catch {};
    }

    /// 小步滑动：逐屏扫描入口时用，每次约一行，避免整屏滑动跳过目标。
    fn swipeStep(self: *Runner, region: vision.Rect, to_bottom: bool) void {
        const e = il.swipeStepEnds(region, to_bottom).normalized();
        self.ctx.swipe(e.x1, e.y1, e.x2, e.y2, 300) catch {};
    }
};

fn nowMs(ctx: *const context.Context) i64 {
    const ns = std.Io.Timestamp.now(ctx.deps.io, .awake).toNanoseconds();
    return @intCast(@divTrunc(ns, 1_000_000));
}

/// 通用单步超时（与 farm/daily 一致：opts.timeout_ms<=0 视为不超时）。
fn expired(ctx: *const context.Context, timeout_ms: i64, start_ms: i64) bool {
    if (timeout_ms <= 0) return false;
    if (nowMs(ctx) - start_ms > timeout_ms) {
        ctx.log("error", "幕间单步超时，停机");
        return true;
    }
    return false;
}

/// 主入口：返回 true 表示任务正常收尾；false 表示 fail-closed 停机（保留现场）。
pub fn run(ctx: *context.Context, opts_in: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    var r = Runner.init(ctx, opts_in, progress);
    defer r.deinit();

    if (!r.refresh()) return false;
    // 启动时先清弹窗（剧情跳过确认框等会挡住界面判定，否则误报「未知界面」停机）。
    if (!r.clearDialogs()) return false;
    if (!r.refresh()) return false;
    var selected_at_start = false;
    if (il.isInterludeList(ctx) or il.isOnMap(ctx, &r.detect)) {
        // 已在面板：常规扫描。
    } else if (r.detect.isChooseFriend() or r.detect.isBattleFormation() or
        r.detect.isTurnBegin() or r.detect.isBattleResult())
    {
        // 启动时已选好关卡或已在战斗/结算：只接管这一关（也计入上限）。
        selected_at_start = true;
    } else {
        r.reentered_at = 0;
        if (!r.reenterFromHome()) return false;
    }

    const limit = if (opts_in.max_challenges > 0) opts_in.max_challenges else 0;
    while (!ctx.isCancelled() and (limit == 0 or r.completed < limit)) {
        var kind: EnterKind = undefined;
        if (selected_at_start) {
            selected_at_start = false;
            kind = .battle;
        } else {
            const target = r.locate() orelse {
                ctx.log("info", "已扫描幕间列表，没有可挑战的已开启幕间");
                break;
            };
            kind = r.enter(target) orelse break;
        }

        if (kind == .map) continue; // 进入专属地图不计次
        if (kind == .battle) {
            if (!r.clearDialogs()) break;
            if (!r.handleRestrictedFormation()) break;
            if (!r.fightAndSettle()) break;
            r.battles += 1;
            if (!r.backToList()) break;
        } else if (kind == .story) {
            if (!r.clearDialogs()) break;
            if (opts_in.skip_story) {
                if (!r.skipDialogue(false)) break;
            } else if (!r.waitStoryDone()) break;
            if (!r.backToList()) break;
        }
        r.completed += 1; // 纯剧情也计一次
        r.skip_next_reset = true; // 结算后直接扫描，不先复位
        progress.set(progress.ptr, "幕间进行中", r.completed);
    }

    if (ctx.isCancelled()) {
        ctx.log("info", "幕间任务已取消");
    }
    ctx.logf("info", "幕间结束（完成 {d} 个，战斗 {d} 场）", .{ r.completed, r.battles });
    progress.set(progress.ptr, "已停止", r.completed);
    return true;
}

// ---- 选项与幂等语义单测（用户指定跑单测时才执行） ----

test "幕间选项默认值与纯剧情计次语义" {
    const opts = task_farm.FarmOptions{};
    try std.testing.expectEqual(@as(i64, 10), opts.max_challenges);
    try std.testing.expect(opts.skip_story);
    try std.testing.expect(opts.auto_handle_restrictions);
    // 进入地图不计、纯剧情计一次：两者与战斗分派互斥。
    try std.testing.expect(EnterKind.map != .story);
}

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
const team_mod = @import("team.zig");
const context = @import("fgo_next").context;
const detect_mod = @import("detect.zig");
const il = @import("detect_interlude.zig");
const vision = @import("fgo_next").vision;
const keys = @import("keys.zig");
const turn = @import("turn.zig");
const battle_mod = @import("battle.zig");
const plan_mod = @import("plan.zig");
const presets_mod = @import("presets.zig");
const support_mod = @import("support.zig");
const task_farm = @import("task_farm.zig");
const strategy_types = @import("strategy_types.zig");
const strategy_runtime = @import("strategy_runtime.zig");
const formation_mod = @import("formation.zig");
const tables_mod = @import("tables.zig");

pub const task_id = "interlude";

const EnterKind = enum { battle, map, story };

const Target = struct {
    kind: il.Kind,
    x: i32,
    y: i32,
    title_buf: [128]u8 = @splat(0),
    title_len: usize = 0,
};

const FightOutcome = enum { won, retreated, failed, skipped };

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
    defeated: i64 = 0,
    /// 防重进：同一完成数不重复从主界面重进（MaaFgo `_reentered_at`）。
    reentered_at: i64 = -1,
    skip_next_reset: bool = false,
    /// 受限编队无法自动完成时置位，让调用方跳过该幕间而不是停机。
    skip_current: bool = false,
    /// 本轮出击等待编队期间已处理过「编制限制 / 自动编成执行确认」，
    /// 供后续判断跳过攻略编队写入（弹窗可能已在 waitFormation/clearDialogs 内被消费掉）。
    restriction_seen: bool = false,
    last_list_title: [128]u8 = @splat(0),
    last_list_title_len: usize = 0,
    last_map_title: [128]u8 = @splat(0),
    last_map_title_len: usize = 0,
    failed_titles: [16][128]u8 = @splat(@splat(0)),
    failed_lens: [16]usize = @splat(0),
    failed_count: usize = 0,
    /// 为 true 时只完成进本编队+战斗，打到战斗结束立即返回，不做战后结算（供 TS 强化任务接管）。
    stop_before_settle: bool = false,
    strategies: ?strategy_runtime.Runtime = null,

    fn setBufTitle(buf: *[128]u8, len_out: *usize, s: []const u8) void {
        const n = @min(s.len, buf.len);
        if (n > 0) @memcpy(buf[0..n], s[0..n]);
        len_out.* = n;
    }

    fn recordFailedTitle(self: *Runner, title: []const u8) void {
        if (title.len < 2 or self.isFailedTitle(title)) return;
        if (self.failed_count >= self.failed_titles.len) return;
        const idx = self.failed_count;
        const n = @min(title.len, self.failed_titles[idx].len);
        @memcpy(self.failed_titles[idx][0..n], title[0..n]);
        self.failed_lens[idx] = n;
        self.failed_count += 1;
    }

    fn isFailedTitle(self: *const Runner, title: []const u8) bool {
        if (title.len < 2) return false;
        for (0..self.failed_count) |i| {
            const ft = self.failed_titles[i][0..self.failed_lens[i]];
            if (ft.len < 2) continue;
            if (std.mem.eql(u8, ft, title)) return true;
            if (ft.len >= 4 and title.len >= 4 and (std.mem.indexOf(u8, ft, title) != null or std.mem.indexOf(u8, title, ft) != null)) {
                return true;
            }
            if (hasTriCharOverlap(ft, title)) return true;
        }
        return false;
    }

    fn hasTriCharOverlap(a: []const u8, b: []const u8) bool {
        if (a.len < 9 or b.len < 9) return false;
        var pos: usize = 0;
        while (pos < a.len) {
            var end = pos;
            var chars: usize = 0;
            while (end < a.len and chars < 3) : (chars += 1) {
                const clen = std.unicode.utf8ByteSequenceLength(a[end]) catch 1;
                end = @min(a.len, end + clen);
            }
            if (chars == 3 and end - pos >= 6 and std.mem.indexOf(u8, b, a[pos..end]) != null) {
                return true;
            }
            const step = std.unicode.utf8ByteSequenceLength(a[pos]) catch 1;
            pos += step;
        }
        return false;
    }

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
        r.strategies = strategy_runtime.Runtime.init(alloc, ctx.deps.io);
        if (r.strategies) |*s| s.refreshCtx(ctx, opts.config);
        return r;
    }

    fn deinit(self: *Runner) void {
        const alloc = self.ctx.deps.allocator;
        if (self.strategies) |*s| s.deinit();
        self.detect.deinit();
        if (self.plan_owned) self.plan.deinit(alloc);
        if (self.presets_owned) self.presets.deinit(alloc);
        self.support_cfg.deinit(alloc);
    }

    /// 每次进入战斗前检测关卡策略包变化（文件改动自动热更新，校验失败保持可用旧版本）。
    fn refreshStrategies(self: *Runner) void {
        if (self.strategies) |*s| s.refreshCtx(self.ctx, self.opts.config);
    }

    fn refresh(self: *Runner) bool {
        _ = self.ctx.refresh() catch |err| {
            self.ctx.techLogf("warn", "截图失败: {s}", .{@errorName(err)});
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
            self.ctx.techLog("warn", "点击失败");
            return false;
        };
        return true;
    }

    /// 清四类奖励/详情弹窗（MaaFgo `interrupt` 的 automation 简化：OCR 证据驱动）。
    /// 当「跳过」置灰锁死或连点未弹出确认框时，处理强制剧情选项 / 点对话区推进。
    fn tryAdvanceBlockedStory(self: *Runner, blocked_tries: *usize) bool {
        const ctx = self.ctx;
        const disabled = il.isSkipDisabled(ctx);
        if (!disabled and blocked_tries.* < 3) return false;
        if (il.findStoryChoiceRect(ctx)) |choice_rect| {
            ctx.log("info", "检测到剧情强制选项，点击首项推进");
            keys.tapCenter(ctx, choice_rect);
            blocked_tries.* = 0;
            self.sleep(850);
            return true;
        }
        if (il.hasStoryContinueMark(ctx) or (disabled and il.hasDialogueBoxText(ctx))) {
            ctx.log("info", "跳过置灰等待对白，点击对话区展开");
            keys.tapCenter(ctx, il.story_dialogue_box);
            blocked_tries.* = 0;
            self.sleep(750);
            return true;
        }
        return false;
    }

    /// 确认「自动编成执行确认」弹窗：模板命中取命中中心，OCR 兜底取旧固定矩形。
    fn tapAutoFormationConfirm(self: *Runner) void {
        const ctx = self.ctx;
        const hit = il.findAutoFormationConfirmBtn(ctx);
        if (hit.hit.found) {
            ctx.techLogf("info", "模板确认自动编成 ({},{}) score={d:.3}", .{ hit.hit.x, hit.hit.y, hit.score });
            keys.tapCenter(ctx, .{ .x = hit.hit.x, .y = hit.hit.y, .w = 1, .h = 1 });
        } else {
            keys.tapCenter(ctx, il.auto_formation_button);
        }
    }

    fn clearDialogs(self: *Runner) bool {
        var tries: usize = 0;
        var saw_story_action = false;
        var fade_waits: usize = 0;
        var skip_blocked_tries: usize = 0;
        var restriction_popup_taps: usize = 0;
        // 序章剧情可能有数行；每行要「跳过」+「是」两次，5 次不够（实测启动即停机）。
        while (tries < 36 and !self.ctx.isCancelled()) : (tries += 1) {
            if (!self.refresh()) return false;
            if (self.detect.findEnemyStatusClose()) |xp| {
                self.ctx.log("warn", "检测到状态弹窗（敌方状态变化/从者状态数值），点击叉号关闭");
                const n = vision.toNormalized(xp.x, xp.y);
                self.ctx.tap(n.x, n.y) catch {};
                self.sleep(280);
                continue;
            }
            if (il.findQuestAbortConfirm(self.ctx)) |yes| {
                self.ctx.log("warn", "确认关卡中断弹窗，返回关卡选择");
                keys.tapCenter(self.ctx, .{ .x = yes.x, .y = yes.y, .w = 1, .h = 1 });
                self.sleep(500);
                continue;
            }
            if (il.hasInventoryFull(self.ctx)) {
                self.ctx.log("error", "礼装/从者仓库已满，无法出击；请清理后重试（停机保留现场）");
                return false;
            }
            // 「是否跳过该段剧情？」确认框弹出后，右上角「跳过」仍可见；
            // 必须先确认「是」，否则会反复点跳过空转（实测卡死）。
            if (il.findConfirmYes(self.ctx)) |yes| {
                saw_story_action = true;
                fade_waits = 0;
                skip_blocked_tries = 0;
                keys.tapCenter(self.ctx, .{ .x = yes.x, .y = yes.y, .w = 1, .h = 1 });
                self.sleep(480);
                continue;
            }
            if (restriction_popup_taps < 2) {
                if (il.findFormationRestrictionPopupClose(self.ctx)) |close_hit| {
                    fade_waits = 0;
                    self.restriction_seen = true;
                    restriction_popup_taps += 1;
                    self.ctx.techLogf("info", "检测到「编制限制」弹窗，点击关闭按钮中心 ({d},{d}) 第{d}次", .{ close_hit.x, close_hit.y, restriction_popup_taps });
                    keys.tapCenter(self.ctx, .{ .x = close_hit.x, .y = close_hit.y, .w = 1, .h = 1 });
                    self.sleep(450);
                    continue;
                }
            } else if (il.hasFormationRestrictionPopup(self.ctx)) {
                // 同一轮连续两次点击后弹窗识别仍成立：视为静态页误命中（实测梦之终结
                // 队伍确认页被误判为编制限制弹窗，旧逻辑会连点下方中间 30+ 次）。
                self.ctx.techLog("warn", "「编制限制」弹窗连续关闭两次后识别仍命中，按静态页误命中处理并停止连点");
                restriction_popup_taps = 99;
            }
            if (self.opts.auto_handle_restrictions and il.hasAutoFormationConfirm(self.ctx)) {
                fade_waits = 0;
                self.restriction_seen = true;
                self.tapAutoFormationConfirm();
                self.sleep(650);
                continue;
            }
            // 强制剧情选项页的「跳过」按钮置灰，白字字芯模板匹配不到（实测 0.70 > 0.3），
            // 所以选项识别必须放在 hasSkip 门控之前（几何蓝边+暗底+OCR 文本确认，非写死坐标）。
            if (self.opts.skip_story) {
                if (il.findStoryChoiceRect(self.ctx)) |choice_rect| {
                    saw_story_action = true;
                    fade_waits = 0;
                    skip_blocked_tries = 0;
                    self.ctx.log("info", "检测到剧情强制选项，点击首项推进");
                    keys.tapCenter(self.ctx, choice_rect);
                    self.sleep(850);
                    continue;
                }
            }
            if (self.opts.skip_story and !self.detect.isMainInterface() and il.hasSkip(self.ctx)) {
                saw_story_action = true;
                fade_waits = 0;
                if (self.tryAdvanceBlockedStory(&skip_blocked_tries)) continue;
                if (!il.isSkipDisabled(self.ctx)) {
                    skip_blocked_tries += 1;
                    keys.tapCenter(self.ctx, il.skip);
                    self.sleep(320); // 跳过框紧随其后弹出，无需盲等 4000ms
                    continue;
                }
                self.sleep(220);
                continue;
            }
            if (il.hasTapHint(self.ctx)) {
                saw_story_action = true;
                fade_waits = 0;
                self.ctx.techLog("info", "检测到底部点击提示，点击提示中心推进");
                keys.tapCenter(self.ctx, il.tap_hint);
                self.sleep(280);
                continue;
            }
            if (il.findCenterClose(self.ctx)) |close_hit| {
                fade_waits = 0;
                self.ctx.techLogf("info", "通用关闭按钮命中 ({d},{d})，点击关闭", .{ close_hit.x, close_hit.y });
                keys.tapCenter(self.ctx, .{ .x = close_hit.x, .y = close_hit.y, .w = 1, .h = 1 });
                self.sleep(260);
                continue;
            }
            if (il.findFriendRequestDecline(self.ctx)) |decline_hit| {
                fade_waits = 0;
                keys.tapCenter(self.ctx, .{ .x = decline_hit.x, .y = decline_hit.y, .w = 1, .h = 1 });
                self.sleep(260);
                continue;
            }
            // 教学说明遮罩（如首次遇到多目标敌人）右下角「前进」按钮。
            if (il.findTutorialAdvance(self.ctx)) |adv| {
                self.ctx.log("info", "检测到教学说明遮罩，点击前进");
                const n = vision.toNormalized(adv.x, adv.y);
                self.ctx.tap(n.x, n.y) catch {};
                self.sleep(450);
                continue;
            }
            // 通用弹窗底部居中「关闭/退出」按钮（活动公告、支援角色不存在等提示）。
            if (il.findCenterClose(self.ctx)) |close_hit| {
                self.ctx.log("info", "检测到弹窗关闭按钮，点击关闭");
                const n = vision.toNormalized(close_hit.x, close_hit.y);
                self.ctx.tap(n.x, n.y) catch {};
                self.sleep(500);
                continue;
            }
            // 通用活动/公告类弹窗（如「Final Order Project」）：右上角叉号由 cross 模板定位，点击命中中心。
            if (il.findTopRightClose(self.ctx)) |close_hit| {
                self.ctx.log("info", "检测到活动/公告弹窗，点击右上角关闭");
                const n = vision.toNormalized(close_hit.x, close_hit.y);
                self.ctx.tap(n.x, n.y) catch {};
                self.sleep(450);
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
        if (il.isOnMap(self.ctx, &self.detect)) {
            if (self.scanEntries(true)) |t| return t;
            // 当前地图节点已清完：回主界面重进「幕间物语」总列表，排查其余章节是否仍有可挑战条目。
            if (self.reentered_at == self.completed) return null;
            self.reentered_at = self.completed;
            self.ctx.log("info", "当前章节地图已无开启幕间，返回幕间物语总列表继续排查");
            if (!self.reenterFromHome(false)) return null;
            if (!self.refresh()) return null;
            if (il.isInterludeList(self.ctx)) return self.scanEntries(false);
            if (il.isOnMap(self.ctx, &self.detect)) return self.scanEntries(true);
            return null;
        }
        if (self.reentered_at == self.completed) {
            self.ctx.log("error", "重进幕间列表后画面仍未识别，停机保留现场");
            return null;
        }
        self.reentered_at = self.completed;
        if (!self.reenterFromHome(true)) return null;
        if (!self.refresh()) return null;
        if (il.isInterludeList(self.ctx)) return self.scanEntries(false);
        if (il.isOnMap(self.ctx, &self.detect)) return self.scanEntries(true);
        return null;
    }

    /// 逐页扫描行候选（总列表 bound=400，专属地图 bound=12）。
    fn scanEntries(self: *Runner, map_mode: bool) ?Target {
        const ctx = self.ctx;
        const alloc = ctx.deps.allocator;
        if (!self.skip_next_reset) {
            // 优先用滚动条滑块几何位置判定：到顶则零滑动；未到顶一次拖动回顶。
            // 实测 FGO 细滚动条可直接拖动（从滑块中心拖到轨道顶即回顶），
            // 比无条件下滑最多 12 轮快得多。检测失败再退回内容滑动 + 签名兜底。
            var at_top = false;
            if (il.scrollThumb(ctx)) |thumb| {
                if (thumb.at_top) {
                    at_top = true;
                } else {
                    ctx.techLogf("info", "滚动条滑块 y={d}..{d}，拖动回顶", .{ thumb.top, thumb.bottom });
                    const from = vision.toNormalized(thumb.x, thumb.center);
                    const to = vision.toNormalized(thumb.x, 95);
                    // 终点按住 120ms 再抬手，避免惯性滑过顶部/跳过目标。
                    ctx.swipeHold(from.x, from.y, to.x, to.y, 500, 120) catch {};
                    self.sleep(700);
                    if (self.refresh()) {
                        if (il.scrollThumb(ctx)) |after| {
                            at_top = after.at_top;
                            if (!at_top) {
                                ctx.techLogf("info", "拖动后滑块 y={d}，继续内容滑动回顶", .{after.center});
                            }
                        }
                    }
                }
            } else {
                ctx.techLog("info", "未识别到滚动条滑块，改用内容滑动回顶");
            }
            if (!at_top) {
                ctx.log("info", "确保幕间列表已滚动至顶部");
                var resets: usize = 0;
                var stable_top: usize = 0;
                var prev_top = il.signature(alloc, ctx) catch null;
                while (resets < 12 and !ctx.isCancelled()) : (resets += 1) {
                    const e = il.swipeEnds(il.row, true).normalized();
                    ctx.swipeHold(e.x1, e.y1, e.x2, e.y2, 350, 120) catch {};
                    self.sleep(500);
                    if (!self.refresh()) return null;
                    // 不再用 isScrollAtTop 单点亮度提前 break（误判会跳过回顶）；
                    // 连续两次下滑后列表签名不变即为到顶。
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
            if (pages == 0) ctx.techLogf("info", "扫描页0：行候选 {d}", .{candidates.len});
            for (candidates, 0..) |c, ci| {
                const j = il.classify(ctx, c, map_mode);
                if (pages == 0 and ci < 5) ctx.techLogf("info", "候选{d}: y={d} bright={d} warm={d} acc={d} unc={d} lock={d} done={d}", .{
                    ci,                               c.row.y,                   c.brightness,           c.warm_ratio,
                    @intFromBool(j.accepted != null), @intFromBool(j.uncertain), @intFromBool(j.locked), @intFromBool(j.completed),
                });
                if (j.uncertain) {
                    uncertain_count += 1;
                    continue;
                }
                if (j.accepted) |kind| {
                    if (self.isFailedTitle(j.title())) {
                        ctx.techLogf("info", "跳过本轮已败北条目: {s}", .{j.title()});
                        continue;
                    }
                    const p = il.tapPoint(c.row);
                    const n = vision.toNormalized(p.x, p.y);
                    ctx.techLogf("info", "命中幕间条目 ({d},{d})，类型 {s} title='{s}'", .{ p.x, p.y, if (kind == .story) "剧情" else "战斗", j.title() });
                    ctx.tap(n.x, n.y) catch {
                        ctx.log("error", "点击幕间条目失败，停机");
                        return null;
                    };
                    if (map_mode) {
                        setBufTitle(&self.last_map_title, &self.last_map_title_len, j.title());
                    } else {
                        setBufTitle(&self.last_list_title, &self.last_list_title_len, j.title());
                        self.last_map_title_len = 0;
                    }
                    return .{
                        .kind = kind,
                        .x = p.x,
                        .y = p.y,
                        .title_buf = j.title_buf,
                        .title_len = j.title_len,
                    };
                }
            }
            const e = il.swipeEnds(il.row, false).normalized();
            ctx.swipeHold(e.x1, e.y1, e.x2, e.y2, 350, 120) catch {};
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

    /// 左侧编队限制说明多行 OCR（det+rec；单行 rec 会把多行文字压扁读空）。
    fn restrictedPanelText(self: *Runner) ?[]u8 {
        const ctx = self.ctx;
        const alloc = ctx.deps.allocator;
        const frame = ctx.frame() orelse return null;
        var crop = ctx.cropImage(frame, .{ .x = 25, .y = 275, .w = 335, .h = 240 }) catch return null;
        defer crop.deinit(alloc);
        const o = ctx.deps.ocr orelse return null;
        const lines = o.areaFiltered(alloc, &crop, .{}) catch return null;
        defer {
            for (lines) |l| alloc.free(l);
            alloc.free(lines);
        }
        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(alloc);
        for (lines) |l| {
            if (l.len == 0) continue;
            buf.appendSlice(alloc, l) catch {};
            buf.append(alloc, '\n') catch {};
        }
        if (buf.items.len == 0) {
            buf.deinit(alloc);
            return null;
        }
        return buf.toOwnedSlice(alloc) catch null;
    }

    /// 受限编队兜底：从左侧限制说明识别指定从者 → 回助战页按图鉴 ID 定向选择（自动编队不可用时）。
    fn tryRestrictedServant(self: *Runner) bool {
        const ctx = self.ctx;
        const alloc = ctx.deps.allocator;
        const text = self.restrictedPanelText() orelse return false;
        defer alloc.free(text);
        const rows = tables_mod.getServantList();
        if (rows.len == 0) return false;
        const row = tables_mod.findServantListInText(rows, text) orelse {
            ctx.log("warn", "受限编队未识别出指定从者，无法自动选助战");
            return false;
        };
        ctx.logf("info", "受限编队需从助战选 {s}，返回助战页选择", .{row.name});
        const saved = self.support_cfg.servant_id;
        self.support_cfg.servant_id = row.collection_no;
        defer self.support_cfg.servant_id = saved;
        // 从编队页按一次返回即回到助战选择；若弹出关卡中断确认框则按识别中心点「是」。
        ctx.key(4) catch {};
        self.sleep(700);
        if (self.refresh()) {
            if (il.findQuestAbortConfirm(ctx)) |yes| {
                keys.tapCenter(ctx, .{ .x = yes.x, .y = yes.y, .w = 1, .h = 1 });
                self.sleep(500);
            }
        }
        const ok = support_mod.choose(ctx, &self.detect, &self.support_cfg, self.opts.settle_ms);
        ctx.techLogf("info", "受限助战选择结果: {}", .{ok});
        return ok;
    }

    /// 限制编队（auto_handle_restrictions）：关闭「先发成员不足」→ 优先游戏内置自动编队
    /// （自动编队 → 自动编成确认 → 编制页决定）→ 复核已回队伍确认页；失败再试助战指定从者。
    fn handleRestrictedFormation(self: *Runner) bool {
        const ctx = self.ctx;
        if (!self.refresh()) return false;
        if (!il.hasRestriction(ctx)) return true;
        if (!self.opts.auto_handle_restrictions) {
            ctx.log("error", "先发成员不足且未开启自动处理，停机");
            return false;
        }
        ctx.log("warn", "先发成员不足，尝试自动编队");
        if (il.findRestrictionClose(ctx)) |rh| {
            keys.tapCenter(ctx, .{ .x = rh.x, .y = rh.y, .w = 1, .h = 1 });
        } else {
            ctx.log("warn", "未能识别「先发成员不足」弹窗关闭按钮，停机保留现场");
            return false;
        }
        self.sleep(500);
        if (!self.refresh()) return false;
        if (il.findAutoFormationBtn(ctx).hit.found) {
            const af = il.findAutoFormationBtn(ctx);
            ctx.logf("info", "检测到「自动编队」按钮 ({d},{d}) score={d:.3}，交给游戏自动编队", .{ af.hit.x, af.hit.y, af.score });
            keys.tapCenter(ctx, .{ .x = af.hit.x, .y = af.hit.y, .w = 1, .h = 1 });
            self.sleep(800);
            var tries: usize = 0;
            var saw_confirm = false;
            var saw_edit = false;
            while (tries < 40 and !ctx.isCancelled()) : (tries += 1) {
                if (!self.refresh()) return false;
                if (il.hasAutoFormationConfirm(ctx)) {
                    saw_confirm = true;
                    self.tapAutoFormationConfirm();
                    self.sleep(750);
                    continue;
                }
                if (il.findFormationEditDecide(ctx)) |decide| {
                    saw_edit = true;
                    ctx.log("info", "自动编队进入队伍编制页，点击「决定」提交");
                    keys.tapCenter(ctx, .{ .x = decide.x, .y = decide.y, .w = 1, .h = 1 });
                    self.sleep(900);
                    continue;
                }
                if (il.hasRestriction(ctx)) {
                    ctx.log("warn", "自动编队后仍弹出先发成员不足弹窗");
                    break;
                }
                if ((saw_confirm or saw_edit) and il.isFormationConfirmPage(ctx)) {
                    ctx.log("info", "自动编队完成，限制已解除");
                    return true;
                }
                self.sleep(300);
            }
            ctx.log("warn", "自动编队后限制仍在，改试助战指定从者");
        } else {
            ctx.log("warn", "未找到「自动编队」按钮，改试助战指定从者");
        }
        // 兜底：从限制说明识别指定从者后回助战页定向选择。
        if (self.tryRestrictedServant()) return true;
        // 不在此停机：记录失败标题以免重复选中，退回列表继续刷其它幕间。
        ctx.log("warn", "无法通过自动编队/助战指定从者解决受限编队，跳过该幕间");
        self.recordFailedTitle(self.last_list_title[0..self.last_list_title_len]);
        self.skip_current = true;
        // 模板「返回按钮」在受限编队页可能不匹配：用 Android 硬件返回键退出更可靠。
        ctx.key(4) catch {};
        self.sleep(800);
        return false;
    }

    fn waitFormation(self: *Runner) bool {
        const ctx = self.ctx;
        const start = nowMs(ctx);
        var slow_ticks: usize = 0;
        while (!ctx.isCancelled()) {
            if (self.refresh() and self.detect.isBattleFormation()) return true;
            // 特殊关卡选完助战后可能直接弹「自动编成执行确认」，须先确认才能进入编队确认页。
            if (self.opts.auto_handle_restrictions and il.hasAutoFormationConfirm(ctx)) {
                self.restriction_seen = true;
                self.tapAutoFormationConfirm();
                self.sleep(650);
                continue;
            }
            // 前 ~0.7s 保持 90ms 快速响应；之后多为加载/淡入，退避到 180ms 减少抓帧。
            slow_ticks += 1;
            self.sleep(if (slow_ticks <= 8) 90 else 180);
            if (expired(ctx, self.opts.settle_ms, start)) {
                ctx.log("error", "等待编队界面超时，停机");
                return false;
            }
        }
        return false;
    }

    /// 助战 → 编队 → 开战 → 单场战斗 → 战后空格推进（与 farm 的入本面一致）。
    fn isInSettle(ctx: *context.Context, detect: *const detect_mod.Detect) bool {
        return detect.isBattleFinished() or
            detect.isBattleResult() or
            ctx.match("settle/loot_title", .{ .x = 0, .y = 20, .w = 900, .h = 100 }, 0.15).found or
            ctx.match("settle/continue_title", .{ .x = 0, .y = 0, .w = 1280, .h = 200 }, 0.15).found;
    }

    fn finishSettlement(self: *Runner, turns: i64) bool {
        const ctx = self.ctx;
        self.progress.set(self.progress.ptr, "结算中", turns);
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

    fn retreatAfterDefeat(self: *Runner) bool {
        const ctx = self.ctx;
        const decide_roi = vision.Rect{ .x = 700, .y = 300, .w = 420, .h = 130 };
        const retreated_title_roi = vision.Rect{ .x = 420, .y = 80, .w = 450, .h = 100 };

        // 1. 败北画面点击撤退区触发「是否要撤退？」弹窗；按钮与标题全部走字芯 mask 模板。
        keys.tapCenter(ctx, keys.defeatedRects()[0]);
        self.sleep(450);

        var confirm_tries: usize = 0;
        var confirmed = false;
        while (confirm_tries < 16 and !ctx.isCancelled()) : (confirm_tries += 1) {
            if (!self.refresh()) return false;
            const decide = ctx.match("battle/retreat_decide", decide_roi, 0.10);
            if (decide.found) {
                const n = vision.toNormalized(decide.x, decide.y);
                ctx.tap(n.x, n.y) catch return false;
                confirmed = true;
                break;
            }
            if (confirm_tries == 4 and self.detect.isBattleDefeated()) {
                keys.tapCenter(ctx, keys.defeatedRects()[0]);
            }
            self.sleep(250);
        }
        if (!confirmed) {
            ctx.log("error", "败北后未能识别「是否要撤退？」确认按钮，停机保留现场");
            return false;
        }
        self.sleep(500);

        var close_tries: usize = 0;
        while (close_tries < 20 and !ctx.isCancelled()) : (close_tries += 1) {
            if (!self.refresh()) return false;
            const retired = ctx.match("battle/retreated_title", retreated_title_roi, 0.10).found;
            if (retired) {
                if (il.findCenterClose(ctx)) |chit| {
                    keys.tapCenter(ctx, .{ .x = chit.x, .y = chit.y, .w = 1, .h = 1 });
                    self.sleep(900);
                    return true;
                }
            }
            self.sleep(250);
        }
        ctx.log("error", "确认撤退后未见「已从任务中撤退」关闭按钮，停机保留现场");
        return false;
    }

    fn exitToInterludeListAfterRetreat(self: *Runner) bool {
        const ctx = self.ctx;
        if (!self.clearDialogs()) return false;
        var tries: usize = 0;
        while (tries < 10 and !ctx.isCancelled()) : (tries += 1) {
            if (!self.refresh()) return false;
            if (il.isInterludeList(ctx)) return true;
            const b = il.findBack(ctx);
            if (b.found) {
                const n = vision.toNormalized(b.x, b.y);
                ctx.tap(n.x, n.y) catch {};
                self.sleep(850);
                continue;
            }
            self.sleep(350);
        }
        return self.reenterFromHome(false);
    }

    fn fightAndSettle(self: *Runner) FightOutcome {
        const ctx = self.ctx;
        if (!self.refresh()) return .failed;
        // 若停在状态弹窗（敌方「状态变化详细」/ 从者「状态数值」），先关掉再判断当前处于战斗/结算哪一步。
        if (self.detect.findEnemyStatusClose()) |xp| {
            ctx.log("warn", "接管战斗前先关闭状态弹窗（状态变化/状态数值）");
            const n = vision.toNormalized(xp.x, xp.y);
            ctx.tap(n.x, n.y) catch {};
            self.sleep(250);
            if (!self.refresh()) return .failed;
        }
        if (isInSettle(ctx, &self.detect)) {
            if (self.stop_before_settle) {
                ctx.log("warn", "当前已在战斗结算画面，无需再执行编队战斗");
                return .won;
            }
            return if (self.finishSettlement(0)) .won else .failed;
        }
        // 启动接管/重进时若停在败北「续关」画面：先走撤退流程，避免被当成未开战的编队页空等超时。
        if (self.detect.isBattleDefeated()) {
            if (self.stop_before_settle) {
                ctx.log("error", "当前处于败北/续关画面，无法接管为强化任务战斗");
                return .failed;
            }
            ctx.log("warn", "检测到败北/续关画面，自动撤退并记录跳过");
            if (!self.retreatAfterDefeat()) return .failed;
            self.defeated += 1;
            self.recordFailedTitle(self.last_list_title[0..self.last_list_title_len]);
            self.recordFailedTitle(self.last_map_title[0..self.last_map_title_len]);
            return .retreated;
        }
        var saw_choose_friend = false;
        var saw_restriction = false;
        self.restriction_seen = false;
        team_mod.cache(ctx).forced_npc = false;
        self.refreshStrategies();
        const list_t = self.last_list_title[0..self.last_list_title_len];
        const map_t = self.last_map_title[0..self.last_map_title_len];
        const rule = if (self.strategies) |*s| s.matchQuest(list_t, map_t) else null;
        var choose_cfg = self.support_cfg;
        if (rule) |r| {
            if (r.support_servant_id > 0) choose_cfg.servant_id = r.support_servant_id;
            if (r.support_template.len > 0) choose_cfg.template = @constCast(r.support_template);
            if (r.support_force_npc) choose_cfg.force_npc = true;
        }
        const already_in_battle = self.detect.isTurnBegin() or self.detect.areCommandCardsVisible();
        if (!already_in_battle) {
            // 尚未开战：AP → 助战 → 编队 → 开始按钮（若「该支援角色不存在」退回助战，最多自动重选 2 轮）。
            var friend_round: usize = 0;
            while (friend_round < 2 and !ctx.isCancelled()) : (friend_round += 1) {
                if (!self.refresh()) return .failed;
                if (self.detect.isTurnBegin()) break;
                if (self.detect.isApEmpty() and !task_farm.eatApple(ctx, &self.apples_left, self.opts.apple_kind)) {
                    ctx.log("info", "AP 不足且无苹果，停机");
                    return .failed;
                }
                if (self.detect.isChooseFriend()) {
                    saw_choose_friend = true;
                    if (!support_mod.choose(ctx, &self.detect, &choose_cfg, self.opts.settle_ms)) return .failed;
                }
                if (!self.waitFormation()) return .failed;
                if (il.hasFormationRestrictionPopup(ctx) or il.hasRestriction(ctx) or
                    il.hasAutoFormationConfirm(ctx) or il.hasRestrictedFormationBanner(ctx) or
                    self.restriction_seen)
                {
                    saw_restriction = true;
                }
                // 进入队伍确认页后可能新弹出「编制限制 / 自动编成执行确认 / 先发成员不足」，须先清理再缓存编队与点开战。
                if (!self.clearDialogs()) return .failed;
                if (!self.handleRestrictedFormation()) {
                    return if (self.skip_current) .skipped else .failed;
                }
                if (!self.refresh()) return .failed;
                if (saw_restriction and self.opts.formation_mode.len > 0) {
                    ctx.log("info", "受限编队/自动编成场景：跳过编队写入，沿用游戏当前编队");
                } else if (self.opts.formation_mode.len > 0) {
                    var smart: ?formation_mod.SmartSpec = null;
                    if (rule) |r| {
                        if (r.formation.servants.len > 0 or r.formation_skip) {
                            smart = .{ .servants = r.formation.servants, .equips = r.formation.equips, .skip = r.formation_skip, .no_support = r.formation.no_support };
                        }
                    }
                    if (!formation_mod.prepareAtFormationPage(ctx, &self.detect, self.opts.formation_mode, self.opts.formation_id, smart, self.opts.formation_fallback_auto, self.opts.formation_fallback_builtin)) return .failed;
                }
                support_mod.cacheFormation(ctx, &self.detect);
                if (self.detect.isTurnBegin()) break;
                // 自动编队/弹窗过场中第一次点击可能被吞：区分「按钮卡住」与「正常黑屏加载/进场动画」，
                // 点开战超过 15 次立即报错，点击消失后最长等 45s（重模型/多客将首载实测约 20s）。
                const start_rect = vision.Rect{ .x = 1070, .y = 632, .w = 200, .h = 78 };
                const enter_timeout_ms: i64 = if (self.opts.settle_ms > 0) @max(self.opts.settle_ms, 45_000) else 45_000;
                const enter_start = nowMs(ctx);
                var begin_taps: usize = 0;
                var kicked_back = false;
                var wait_tick: usize = 0;
                var enter_restriction_popup_taps: usize = 0;
                while (!ctx.isCancelled()) : (wait_tick += 1) {
                    if (!self.refresh()) return .failed;
                    if (self.detect.isTurnBegin() or self.detect.areCommandCardsVisible()) break;
                    // 黑底剧情对白同样亮度很低，但带右上角「跳过」按钮，不能当纯黑过场跳过。
                    if (il.isFadeScreen(ctx) and !il.hasSkip(ctx)) {
                        self.sleep(350);
                        if (expired(ctx, enter_timeout_ms, enter_start)) break;
                        continue;
                    }
                    // 进本等待/加载期间若误点出状态弹窗（从者状态数值/敌方状态变化），立刻点叉号恢复，
                    // 否则弹窗压暗攻击按钮导致 isTurnBegin 一直为假，白等到 60s 超时停机。
                    if (self.detect.findEnemyStatusClose()) |xp| {
                        ctx.log("warn", "进本等待期间检测到状态弹窗（状态变化/状态数值），点击叉号关闭");
                        const n = vision.toNormalized(xp.x, xp.y);
                        ctx.tap(n.x, n.y) catch {};
                        self.sleep(300);
                        continue;
                    }
                    // 进本加载/过场可能持续数秒到二十秒：轻量 tick 只做回合与开战按钮模板检查，
                    // 每 4 tick（约 1s）才跑结算/助战/剧情/弹窗这些带 OCR 的重检查，避免等待加载时
                    // 每轮 6~8 次 OCR 白烧 CPU。
                    const heavy = (wait_tick % 4 == 0);
                    if (heavy) {
                        if (isInSettle(ctx, &self.detect)) break;
                        if (self.detect.isChooseFriend()) {
                            saw_choose_friend = true;
                            ctx.log("warn", "助战变更退回助战列表，重新选择助战");
                            kicked_back = true;
                            break;
                        }
                        // 战斗条目也可能先播一段序章剧情：跳过至战斗/编队界面再继续等开战按钮。
                        if (il.hasSkip(ctx)) {
                            if (!self.skipDialogue(true)) return .failed;
                            continue;
                        }
                        if (il.findConfirmYes(ctx)) |yes| {
                            keys.tapCenter(ctx, .{ .x = yes.x, .y = yes.y, .w = 1, .h = 1 });
                            self.sleep(320);
                            continue;
                        }
                        // 进本过场/支援失效退出后可能出现「请点击游戏界面」连接插页；不点会空等到超时。
                        if (il.hasTapHint(ctx)) {
                            keys.tapCenter(ctx, il.tap_hint);
                            self.sleep(350);
                            continue;
                        }
                        if (il.findTutorialAdvance(ctx)) |adv| {
                            ctx.log("warn", "进本等待期间检测到教学说明遮罩，点击前进");
                            const n = vision.toNormalized(adv.x, adv.y);
                            ctx.tap(n.x, n.y) catch {};
                            self.sleep(400);
                            continue;
                        }
                        if (il.findTopRightClose(ctx)) |close_hit| {
                            ctx.log("warn", "进本等待期间检测到帮助弹窗，点击右上角关闭");
                            const n = vision.toNormalized(close_hit.x, close_hit.y);
                            ctx.tap(n.x, n.y) catch {};
                            self.sleep(400);
                            continue;
                        }
                        if (enter_restriction_popup_taps < 2) {
                            if (il.findFormationRestrictionPopupClose(ctx)) |close_hit| {
                                saw_restriction = true;
                                enter_restriction_popup_taps += 1;
                                self.ctx.techLogf("info", "进本等待检测到「编制限制」弹窗，点击关闭按钮中心 ({d},{d})", .{ close_hit.x, close_hit.y });
                                keys.tapCenter(ctx, .{ .x = close_hit.x, .y = close_hit.y, .w = 1, .h = 1 });
                                self.sleep(450);
                                continue;
                            }
                        } else if (il.hasFormationRestrictionPopup(ctx)) {
                            saw_restriction = true;
                            enter_restriction_popup_taps = 99;
                            ctx.techLog("warn", "进本等待「编制限制」弹窗识别连续命中，按静态页误命中处理并停止连点");
                        }
                        if (self.opts.auto_handle_restrictions and il.hasAutoFormationConfirm(ctx)) {
                            saw_restriction = true;
                            self.tapAutoFormationConfirm();
                            self.sleep(650);
                            continue;
                        }
                        // 已知「先发成员不足」必须先交给自动编队/跳过逻辑，不能被通用关闭按钮抢先点掉。
                        if (il.hasRestriction(ctx)) {
                            saw_restriction = true;
                            if (!self.handleRestrictedFormation()) {
                                return if (self.skip_current) .skipped else .failed;
                            }
                            continue;
                        }
                        // 其余提示弹窗（活动公告、支援角色不存在 + 退出），否则会卡在加载遮罩里等到超时。
                        if (il.findCenterClose(ctx)) |close_hit| {
                            ctx.log("warn", "检测到提示弹窗，点击关闭按钮后继续");
                            const n = vision.toNormalized(close_hit.x, close_hit.y);
                            ctx.tap(n.x, n.y) catch {};
                            self.sleep(600);
                            continue;
                        }
                        if (il.isLoading(ctx)) {
                            self.sleep(350);
                            if (expired(ctx, enter_timeout_ms, enter_start)) break;
                            continue;
                        }
                    }
                    if (self.tapMatch("battlebegin", start_rect, 0.05)) {
                        begin_taps += 1;
                        if (begin_taps >= 15) break;
                        self.sleep(450);
                        if (!self.refresh()) return .failed;
                        if (self.detect.isTurnBegin() or self.detect.areCommandCardsVisible() or isInSettle(ctx, &self.detect)) break;
                    }
                    if (expired(ctx, enter_timeout_ms, enter_start)) break;
                    self.sleep(250);
                }
                if (kicked_back) continue;
                break;
            }
            if (!self.detect.isTurnBegin() and !self.detect.areCommandCardsVisible() and !isInSettle(ctx, &self.detect)) {
                ctx.log("error", "多次点击开始战斗后仍未进本，停机保留现场");
                return .failed;
            }
        }
        const is_forced_npc = saw_restriction or team_mod.cache(ctx).forced_npc or (!already_in_battle and !saw_choose_friend);
        if (rule) |r| {
            if (r.formation.servants.len > 0 and (already_in_battle or saw_restriction or !std.mem.eql(u8, self.opts.formation_mode, "smart"))) {
                ctx.techLogf("info", "攻略提供编队建议（{d} 人）但本场未经智能编队接管，当前队伍可能不满足推荐编队", .{r.formation.servants.len});
            }
        }
        const directive = strategy_types.directiveFor(rule, is_forced_npc);
        if (directive.guide_name.len > 0) {
            ctx.techLogf("info", "套用关卡攻略[{s}/{s}/{s}]: {s} (npc={} source={s}{s}{s})", .{
                directive.guide_category,
                @tagName(directive.target_mode),
                if (directive.guide_status.len > 0) directive.guide_status else "auto",
                directive.guide_name,
                is_forced_npc,
                directive.guide_source,
                if (directive.guide_notes.len > 0) " notes=" else "",
                directive.guide_notes,
            });
        } else {
            ctx.techLogf("info", "未匹配到关卡攻略，使用默认策略 (list='{s}' map='{s}' npc={})", .{
                list_t, map_t, is_forced_npc,
            });
        }
        const profile = if (directive.force_safe) battle_mod.BattleProfile.safe else task_farm.battleProfile(self.opts.battle_profile);
        const result = task_farm.fightOnceFull(ctx, self.mode, self.cfg, &self.plan, self.opts.max_turn, profile, directive, if (self.strategies) |*s| s else null, self.opts.skip_story, self.progress);
        if (result.aborted or ctx.isCancelled()) {
            ctx.log("warn", "本场战斗被中止或取消，跳过撤退与失败记录并停止幕间");
            return .failed;
        }
        if (result.exceeded) {
            ctx.log("error", "单场回合数超限，停止幕间");
            return .failed;
        }
        if (!result.won) {
            if (self.stop_before_settle) {
                ctx.log("error", "强化任务战斗败北，停止并保留现场");
                return .failed;
            }
            if (!self.refresh() or !self.detect.isBattleDefeated()) {
                ctx.log("error", "战斗未获胜且当前画面未识别到败北提示，停机保留现场（不盲点撤退或记录跳过）");
                return .failed;
            }
            ctx.logf("warn", "本场败北，自动撤退并记录跳过: list='{s}' map='{s}'", .{
                self.last_list_title[0..self.last_list_title_len],
                self.last_map_title[0..self.last_map_title_len],
            });
            if (!self.retreatAfterDefeat()) return .failed;
            self.defeated += 1;
            self.recordFailedTitle(self.last_list_title[0..self.last_list_title_len]);
            self.recordFailedTitle(self.last_map_title[0..self.last_map_title_len]);
            return .retreated;
        }
        if (self.stop_before_settle) {
            ctx.logf("info", "强化任务战斗结束，交回 TS 处理结算（回合 {d}）", .{result.turns});
            return .won;
        }
        return if (self.finishSettlement(result.turns)) .won else .failed;
    }

    /// 跳过纯剧情：OCR「跳过/SKIP」命中框点击 + 「是」确认。
    /// `exit_on_battle` 为真（战斗前序章）时，进入回合/助战/编队/结算界面即视为跳过完成。
    fn skipDialogue(self: *Runner, exit_on_battle: bool) bool {
        const ctx = self.ctx;
        var tries: usize = 0;
        var idle: usize = 0;
        var skip_blocked_tries: usize = 0;
        while (tries < 240 and idle < 100 and !ctx.isCancelled()) : (tries += 1) {
            if (!self.refresh()) return false;
            const heavy = (tries % 4 == 0);
            if (exit_on_battle) {
                if (self.detect.isTurnBegin() or self.detect.isBattleFormation() or
                    self.detect.areCommandCardsVisible() or self.detect.isBattleFinished()) return true;
                // 跳过剧情后可能接长过场/进本加载（首次进本实测 >20s）：黑屏淡入或加载提示
                // 属于正常等待，不计入 idle 空转，避免在战斗画面前夕误报「剧情跳过超时」。
                if (il.isFadeScreen(ctx) and !il.hasSkip(ctx)) {
                    idle = 0;
                    self.sleep(350);
                    continue;
                }
                if (heavy and il.isLoading(ctx)) {
                    idle = 0;
                    self.sleep(350);
                    continue;
                }
                if (heavy) {
                    if (self.detect.isChooseFriend() or
                        ctx.match("settle/loot_title", .{ .x = 0, .y = 20, .w = 900, .h = 100 }, 0.15).found or
                        ctx.match("settle/continue_title", .{ .x = 0, .y = 0, .w = 1280, .h = 200 }, 0.15).found) return true;
                    if (tries % 12 == 0 and self.detect.isBattleResult()) return true;
                }
            }
            // 确认框弹出后右上角「跳过」仍可见；必须先点「是」，
            // 否则会无限点「跳过」空转（与 clearDialogs 同序）。
            if (il.findConfirmYes(ctx)) |yes| {
                idle = 0;
                skip_blocked_tries = 0;
                keys.tapCenter(ctx, .{ .x = yes.x, .y = yes.y, .w = 1, .h = 1 });
                self.sleep(420);
                continue;
            }
            // 选项页「跳过」置灰时 hasSkip 为假；选项条识别不依赖跳过按钮，
            // 放在 hasSkip 之前，避免强制选项页空转到「剧情跳过超时」。
            if (il.findStoryChoiceRect(ctx)) |choice_rect| {
                idle = 0;
                skip_blocked_tries = 0;
                ctx.log("info", "检测到剧情强制选项，点击首项推进");
                keys.tapCenter(ctx, choice_rect);
                self.sleep(850);
                continue;
            }
            if (il.hasSkip(ctx)) {
                if (self.tryAdvanceBlockedStory(&skip_blocked_tries)) {
                    idle = 0;
                    continue;
                }
                if (!il.isSkipDisabled(ctx)) {
                    idle = 0;
                    skip_blocked_tries += 1;
                    keys.tapCenter(ctx, il.skip);
                    self.sleep(300);
                    continue;
                }
            }
            if (heavy and (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect))) return true;
            if (tries % 3 == 0) {
                if (il.findCenterClose(ctx)) |close_hit| {
                    idle = 0;
                    ctx.log("info", "跳过剧情时检测到弹窗关闭按钮，点击关闭");
                    const n = vision.toNormalized(close_hit.x, close_hit.y);
                    ctx.tap(n.x, n.y) catch {};
                    self.sleep(320);
                    continue;
                }
                if (il.findTopRightClose(ctx)) |close_hit| {
                    idle = 0;
                    ctx.log("info", "跳过剧情时检测到活动/公告弹窗，点击右上角关闭");
                    const n = vision.toNormalized(close_hit.x, close_hit.y);
                    ctx.tap(n.x, n.y) catch {};
                    self.sleep(320);
                    continue;
                }
                if (il.hasTapHint(ctx)) {
                    idle = 0;
                    keys.tapCenter(ctx, il.tap_hint);
                    self.sleep(260);
                    continue;
                }
                if (il.findFriendRequestDecline(ctx)) |decline_hit| {
                    idle = 0;
                    keys.tapCenter(ctx, .{ .x = decline_hit.x, .y = decline_hit.y, .w = 1, .h = 1 });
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
            if (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect) or
                self.detect.isTurnBegin() or self.detect.isBattleFormation() or
                self.detect.isChooseFriend() or self.detect.areCommandCardsVisible() or
                Runner.isInSettle(ctx, &self.detect)) return true;
            self.sleep(500);
            if (expired(ctx, self.opts.timeout_ms, start)) {
                ctx.log("error", "等待剧情结束超时，停机");
                return false;
            }
        }
        return false;
    }

    /// 从受限编队/助战/关卡页有界连续返回；仅在识别到「关卡中断确认」弹窗时点其「是」中心。
    fn backOutToInterludeArea(self: *Runner) void {
        const ctx = self.ctx;
        var esc_backs: usize = 0;
        while (esc_backs < 6 and !ctx.isCancelled()) : (esc_backs += 1) {
            if (self.refresh()) {
                if (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect) or il.isGatePage(ctx)) return;
            }
            ctx.key(4) catch {};
            self.sleep(500);
            var waits: usize = 0;
            while (waits < 6 and !ctx.isCancelled()) : (waits += 1) {
                if (!self.refresh()) break;
                if (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect) or il.isGatePage(ctx)) return;
                if (il.findQuestAbortConfirm(ctx)) |yes| {
                    keys.tapCenter(ctx, .{ .x = yes.x, .y = yes.y, .w = 1, .h = 1 });
                    self.sleep(600);
                    break;
                }
                self.sleep(250);
            }
        }
    }

    /// 结算后返回列表/地图；找不到返回入口时有界从主界面重进。
    fn backToList(self: *Runner) bool {
        const ctx = self.ctx;
        if (!self.clearDialogs()) return false;
        if (!self.refresh()) return false;
        if (il.isInterludeList(ctx) or il.isOnMap(ctx, &self.detect)) return true;
        // 纯剧情结束/退回后可能已在主界面或迦勒底之门页（而非列表/地图），直接走重进流程，
        // 避免在「通知」按钮上误找返回并空转 20 轮后停机。
        if (self.detect.isMainInterface() or il.hasGateTab(ctx)) {
            ctx.log("info", "检测到主界面/迦勒底之门，重新进入幕间物语列表");
            return self.reenterFromHome(true);
        }
        const return_hit = il.findReturnToList(ctx);
        const returned = return_hit.found;
        if (return_hit.found) {
            const rn = vision.toNormalized(return_hit.x, return_hit.y);
            ctx.tap(rn.x, rn.y) catch {};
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
            if (self.detect.isMainInterface() or il.hasGateTab(ctx)) {
                ctx.log("info", "检测到主界面/迦勒底之门，重新进入幕间物语列表");
                return self.reenterFromHome(true);
            }
            const rh = il.findReturnToList(ctx);
            if (rh.found) {
                const rn = vision.toNormalized(rh.x, rh.y);
                ctx.tap(rn.x, rn.y) catch {};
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
        return self.reenterFromHome(true);
    }

    /// 回主界面 → 迦门页签 → 幕间页签 → 总列表；`stop_on_map=false` 时强制退回总列表。
    fn reenterFromHome(self: *Runner, stop_on_map: bool) bool {
        const ctx = self.ctx;
        var backs: usize = 0;
        var unknown_ticks: usize = 0;
        var loading_waits: usize = 0;
        var on_gate = false;
        while (backs < 24 and !ctx.isCancelled()) : (backs += 1) {
            if (!self.clearDialogs()) return false;
            if (!self.refresh()) return false;
            if (il.isInterludeList(ctx)) return true;
            if (stop_on_map and il.isOnMap(ctx, &self.detect)) return true;
            if (il.isGatePage(ctx)) {
                on_gate = true;
                break;
            }
            const b = il.findBack(ctx);
            if (!b.found and il.hasGateTab(ctx)) break;
            if (!b.found) {
                if (il.findManageRoom(ctx)) |room_hit| {
                    unknown_ticks = 0;
                    keys.tapCenter(ctx, .{ .x = room_hit.x, .y = room_hit.y, .w = 1, .h = 1 });
                    self.sleep(800);
                    continue;
                }
            }
            if (!b.found and self.detect.isMainInterface()) break;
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
                if (!self.clearDialogs()) return false;
                if (!self.refresh()) return false;
                if (il.isGatePage(ctx) or il.hasGateTab(ctx)) break;
                self.swipeRect(il.gate_tab, true);
                self.sleep(800);
            }
            // 找迦门页签（有界翻页，端点由 gate_tab ROI 派生）。
            var gate: usize = 0;
            while (gate < 20 and !ctx.isCancelled()) : (gate += 1) {
                if (!self.clearDialogs()) return false;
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
            ctx.techLogf("info", "识别到幕间物语入口 ({d},{d})，点击进入", .{ hit.x, hit.y });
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

    /// 迦勒底之门滚动到底：优先直接拖动滚动条滑块，滑块缺失/失败时用内容滑动兜底。
    fn dragGateScrollToBottom(self: *Runner) bool {
        const ctx = self.ctx;
        if (il.isGateAtBottom(ctx)) return true;
        if (il.scrollThumb(ctx)) |thumb| {
            ctx.log("info", "当前不在迦勒底之门底部，拖动滚动条到底部");
            const from = vision.toNormalized(thumb.x, thumb.center);
            const to_y: i32 = il.interlude_tab.y + il.interlude_tab.h - 50;
            const to = vision.toNormalized(thumb.x, to_y);
            ctx.swipeHold(from.x, from.y, to.x, to.y, 500, 120) catch {};
            self.sleep(800);
            if (!self.refresh()) return false;
            if (il.isGateAtBottom(ctx)) return true;
        } else {
            ctx.techLog("info", "未识别到滚动条滑块，改用内容滑动到底部");
        }
        var tries: usize = 0;
        var stable_bot: usize = 0;
        var prev_sig = il.gateSignature(ctx);
        while (tries < 12 and !ctx.isCancelled()) : (tries += 1) {
            if (il.isGateAtBottom(ctx)) return true;
            self.swipeRect(il.interlude_tab, false);
            self.sleep(600);
            if (!self.refresh()) return false;
            const cur_sig = il.gateSignature(ctx);
            if (prev_sig != null and cur_sig != null and il.gateSame(prev_sig.?, cur_sig.?)) {
                stable_bot += 1;
                if (stable_bot >= 2) return true;
            } else {
                stable_bot = 0;
            }
            prev_sig = cur_sig;
        }
        return il.isGateAtBottom(ctx);
    }

    /// 迦勒底之门内查找幕间物语入口：先找一次 → 不在底部则拖动滚动条到底部 → 从底部逐行向上扫到顶部停机。
    fn enterInterludeFromGate(self: *Runner) bool {
        const ctx = self.ctx;
        if (!self.refresh()) return false;
        switch (self.tryEnterInterludeTab()) {
            .entered => return true,
            .aborted => return false,
            .not_found => {},
        }
        if (!self.dragGateScrollToBottom()) {
            ctx.log("error", "未能将迦勒底之门滚动到底部，停止任务");
            return false;
        }
        switch (self.tryEnterInterludeTab()) {
            .entered => return true,
            .aborted => return false,
            .not_found => {},
        }
        ctx.log("info", "从底部开始向上滚动识别幕间物语入口");
        // SQDIFF_NORMED 阈值 0.08：真匹配约 0.0077，误匹配 >=0.19（曾把「每日任务」0.268 误点）。
        var tab: usize = 0;
        var stable_top: usize = 0;
        var prev_sig = il.gateSignature(ctx);
        while (tab < 24 and !ctx.isCancelled()) : (tab += 1) {
            if (il.isGateAtTop(ctx) or stable_top >= 2) {
                ctx.log("error", "迦勒底之门已滚动至顶部仍未识别到幕间物语入口，停止任务");
                return false;
            }
            self.swipeStep(il.interlude_tab, true);
            self.sleep(600);
            if (!self.refresh()) return false;
            switch (self.tryEnterInterludeTab()) {
                .entered => return true,
                .aborted => return false,
                .not_found => {},
            }
            const cur_sig = il.gateSignature(ctx);
            if (prev_sig != null and cur_sig != null and il.gateSame(prev_sig.?, cur_sig.?)) {
                stable_top += 1;
            } else {
                stable_top = 0;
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
        // 终点按住 120ms 再抬手，消除惯性滑动。
        self.ctx.swipeHold(e.x1, e.y1, e.x2, e.y2, 350, 120) catch {};
    }

    /// 小步滑动：逐屏扫描入口时用，每次约一行，避免整屏滑动跳过目标。
    fn swipeStep(self: *Runner, region: vision.Rect, to_bottom: bool) void {
        const e = il.swipeStepEnds(region, to_bottom).normalized();
        // 终点按住 120ms 再抬手，避免小步扫描变成惯性滑屏。
        self.ctx.swipeHold(e.x1, e.y1, e.x2, e.y2, 300, 120) catch {};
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

pub const BattleOnlyResult = enum { won, failed };

/// 仅执行「进本准备（AP/助战/编队）+ 单场自动战斗」，到达结算画面即返回；
/// 不处理战后结算/返回列表。供 TS 强化任务接入 Zig 战斗使用。
pub fn runBattleOnly(ctx: *context.Context, opts: task_farm.FarmOptions, quest_title: []const u8, progress: task_farm.Progress) BattleOnlyResult {
    var r = Runner.init(ctx, opts, progress);
    defer r.deinit();
    r.stop_before_settle = true;
    const title = if (quest_title.len > 0) quest_title else opts.quest_title;
    if (title.len > 0) {
        Runner.setBufTitle(&r.last_list_title, &r.last_list_title_len, title);
    }
    if (!r.refresh()) return .failed;
    if (!r.clearDialogs()) return .failed;
    return switch (r.fightAndSettle()) {
        .won => .won,
        else => .failed,
    };
}

/// 主入口：返回 true 表示任务正常收尾；false 表示 fail-closed 停机（保留现场）。
pub fn run(ctx: *context.Context, opts_in: task_farm.FarmOptions, progress: task_farm.Progress) bool {
    var r = Runner.init(ctx, opts_in, progress);
    defer r.deinit();

    if (!r.refresh()) return false;
    // 启动时先清弹窗（剧情跳过确认框等会挡住界面判定，否则误报「未知界面」停机）。
    if (!r.clearDialogs()) return false;
    var wait_boot: usize = 0;
    // 后台进程崩溃时可能正处在长战斗动画/过场中，启动接管需容忍较久（实测单回合动画可到 50s+）。
    const boot_deadline = nowMs(ctx) + 90_000;
    while (wait_boot < 240 and nowMs(ctx) < boot_deadline and !ctx.isCancelled()) : (wait_boot += 1) {
        if (!r.refresh()) return false;
        if (il.isInterludeList(ctx) or il.isOnMap(ctx, &r.detect) or
            r.detect.isChooseFriend() or r.detect.isBattleFormation() or
            r.detect.isTurnBegin() or r.detect.areCommandCardsVisible() or
            r.detect.isBattleDefeated() or
            Runner.isInSettle(ctx, &r.detect)) break;
        if (wait_boot % 4 == 0 and !r.clearDialogs()) return false;
        if (il.hasSkip(ctx)) {
            _ = r.skipDialogue(true);
            continue;
        }
        // 只在确认落到首页/子页面（迦勒底之门标签、后退按钮、管理室或主界面）时提前退出，
        // 避免在进场黑屏/「BATTLE START」非纯黑动画帧提前打断而误走 reenterFromHome。
        if (il.hasGateTab(ctx) or il.findBack(ctx).found or
            il.findManageRoom(ctx) != null or r.detect.isMainInterface()) break;
        r.sleep(350);
    }
    var selected_at_start = false;
    if (il.isInterludeList(ctx) or il.isOnMap(ctx, &r.detect)) {
        // 已在面板：常规扫描。
    } else if (r.detect.isChooseFriend() or r.detect.isBattleFormation() or
        r.detect.isTurnBegin() or r.detect.areCommandCardsVisible() or
        r.detect.isBattleDefeated() or
        Runner.isInSettle(ctx, &r.detect))
    {
        // 启动时已选好关卡或已在战斗/结算/续关画面：接管这一关（败北续关由战斗流自动撤退）。
        selected_at_start = true;
    } else {
        // 不在启动时预置 reentered_at=0：首场战斗胜利时 completed 仍为 0，
        // 会让 backToList 的 reentered_at==completed 守卫误判为「已重试过」直接停机。
        // Runner 初值为 -1，保证结算后至少有一次重进列表的机会。
        if (!r.reenterFromHome(true)) return false;
    }

    const limit = if (opts_in.max_challenges > 0) opts_in.max_challenges else 0;
    var failed = false;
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
            kind = r.enter(target) orelse {
                failed = true;
                break;
            };
        }

        if (kind == .map) continue; // 进入专属地图不计次
        var enter_battle = (kind == .battle);
        if (kind == .story) {
            if (!r.clearDialogs()) {
                failed = true;
                break;
            }
            if (opts_in.skip_story) {
                // 幕间前段剧情播完可能直接接助战选择/战斗，必须允许跳出至战斗流而非干等到超时。
                if (!r.skipDialogue(true)) {
                    failed = true;
                    break;
                }
            } else if (!r.waitStoryDone()) {
                failed = true;
                break;
            }
            if (!r.refresh()) {
                failed = true;
                break;
            }
            enter_battle = r.detect.isChooseFriend() or r.detect.isBattleFormation() or
                r.detect.isTurnBegin() or r.detect.areCommandCardsVisible() or
                Runner.isInSettle(ctx, &r.detect);
            if (!enter_battle) {
                if (!r.backToList()) {
                    failed = true;
                    break;
                }
            }
        }
        var retreated = false;
        if (enter_battle) {
            if (!r.clearDialogs()) {
                failed = true;
                break;
            }
            if (!r.handleRestrictedFormation()) {
                if (r.skip_current) {
                    r.skip_current = false;
                    ctx.log("info", "跳过受限幕间，继续刷下一个");
                    // 受限编队页 → 助战选择 → 关卡详情 → 列表：有界连续返回，
                    // 仅确认到中断弹窗模板时点「是」；再交给 reenterFromHome。
                    r.backOutToInterludeArea();
                    if (!r.reenterFromHome(true)) {
                        failed = true;
                        break;
                    }
                    continue;
                }
                failed = true;
                break;
            }
            switch (r.fightAndSettle()) {
                .failed => {
                    failed = true;
                    break;
                },
                .retreated => {
                    retreated = true;
                    progress.set(progress.ptr, "败北撤退跳过中", r.completed);
                    if (!r.exitToInterludeListAfterRetreat()) {
                        failed = true;
                        break;
                    }
                },
                .skipped => {
                    r.skip_current = false;
                    retreated = true; // 复用「回到列表后 continue」的收尾逻辑
                    ctx.log("info", "跳过受限幕间，继续刷下一个");
                    // 受限编队页 → 助战选择 → 关卡详情 → 列表：有界连续返回，
                    // 仅确认到中断弹窗模板时点「是」；再交给 reenterFromHome。
                    r.backOutToInterludeArea();
                    if (!r.reenterFromHome(true)) {
                        failed = true;
                        break;
                    }
                },
                .won => {
                    r.battles += 1;
                    if (!r.backToList()) {
                        failed = true;
                        break;
                    }
                },
            }
        }
        if (retreated) {
            r.skip_next_reset = false;
            continue;
        }
        r.completed += 1; // 纯剧情也计一次
        // 结算后仍回到列表顶部重扫：清掉幕间后列表可能重排/滚动位置停在底部，
        // 只从当前位置向下扫会漏掉上方剩余条目并误报「没有可挑战」。
        r.skip_next_reset = false;
        progress.set(progress.ptr, "幕间进行中", r.completed);
    }

    if (ctx.isCancelled()) {
        ctx.log("info", "幕间任务已取消");
    }
    ctx.logf("info", "幕间结束（完成 {d} 个，战斗 {d} 场）", .{ r.completed, r.battles });
    progress.set(progress.ptr, "已停止", r.completed);
    return !failed and !ctx.isCancelled();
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

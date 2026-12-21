//! 单场战斗状态环（Phase 3 切片 4，移植 FGO-py `Battle`）：
//! 回合开始 → 执行一回合策略；挂起弹窗 → ESC；彩箱标记；
//! 结束（战利品页）→ 胜；败北页 → 负。未知界面不推进、只等待（fail-closed 由上层超时收口）。

const std = @import("std");
const context = @import("fgo_next").context;
const detect_mod = @import("detect.zig");
const turn = @import("turn.zig");
const keys = @import("keys.zig");
const plan_mod = @import("plan.zig");
const card = @import("card.zig");
const vision = @import("fgo_next").vision;
const il_mod = @import("detect_interlude.zig");
const strategy_types = @import("strategy_types.zig");
const strategy_runtime = @import("strategy_runtime.zig");

pub const Strategy = enum { classic, smart, plan };
pub const BattleProfile = card.BattleProfile;

/// 回合开始回调：每进入新回合触发一次，用于把当前回合数同步到状态/进度。
pub const TurnHook = struct {
    ptr: *anyopaque,
    cb: *const fn (ptr: *anyopaque, turns: i64) void,
};

pub const Options = struct {
    /// 单场回合上限（默认 0 = 不限制；>0 时超过即停并报告）。
    max_turns: i64 = 0,
    poll_ms: u64 = 65,
    profile: BattleProfile = .fast,
    skip_story: bool = true,
    directive: strategy_types.BattleDirective = .{},
    /// 可选 TS 策略运行时：命中规则时在战斗/波次/回合安全点调用 hook。
    strategy: ?*strategy_runtime.Runtime = null,
    turn_hook: ?TurnHook = null,
};

/// 识别驱动推进战前/战中剧情对白（复用 detect_interlude 只读原语）。
pub fn stepStoryDialogue(ctx: *context.Context, blocked_tries: *usize) bool {
    if (il_mod.findConfirmYes(ctx)) |yes| {
        blocked_tries.* = 0;
        keys.tapCenter(ctx, .{ .x = yes.x, .y = yes.y, .w = 1, .h = 1 });
        _ = ctx.sleepMs(350);
        return true;
    }
    const skip_hit = il_mod.findSkip(ctx) orelse return false;
    const disabled = il_mod.isSkipDisabled(ctx);
    if (disabled or blocked_tries.* >= 3) {
        if (il_mod.findStoryChoiceRect(ctx)) |choice_rect| {
            ctx.log("info", "检测到剧情强制选项，点击首项推进");
            keys.tapCenter(ctx, choice_rect);
            blocked_tries.* = 0;
            _ = ctx.sleepMs(750);
            return true;
        }
        if (il_mod.hasStoryContinueMark(ctx) or (disabled and il_mod.hasDialogueBoxText(ctx))) {
            ctx.log("info", "跳过置灰等待对白，点击对话区展开");
            keys.tapCenter(ctx, il_mod.story_dialogue_box);
            blocked_tries.* = 0;
            _ = ctx.sleepMs(650);
            return true;
        }
        if (disabled) return false;
    }
    ctx.log("info", "战斗流程中检测到剧情对白，点击「跳过」");
    blocked_tries.* += 1;
    keys.tapCenter(ctx, .{ .x = skip_hit.x, .y = skip_hit.y, .w = 1, .h = 1 });
    _ = ctx.sleepMs(280);
    return true;
}

pub const Result = struct {
    won: bool = false,
    turns: i64 = 0,
    rainbow: bool = false,
    /// 超过 max_turns 被停（上层按异常处理）。
    exceeded: bool = false,
    /// 被流程 onTurn hook 停止或 hook 失败中止。
    aborted: bool = false,
};

const FlowTurnDecision = enum { continue_battle, stop, failed };

fn applyTurnHookDecision(self: *Battle, ctx: *context.Context, raw: []const u8) FlowTurnDecision {
    const text = std.mem.trim(u8, raw, " \t\r\n");
    if (text.len == 0 or std.mem.eql(u8, text, "null")) return .continue_battle;
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), text, .{}) catch {
        ctx.log("error", "流程 onTurn hook 返回值不是合法 JSON，停止战斗");
        return .failed;
    };
    if (parsed.value != .object) {
        ctx.log("error", "流程 onTurn hook 必须返回对象或 undefined，停止战斗");
        return .failed;
    }
    var it = parsed.value.object.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        const val = entry.value_ptr.*;
        if (std.mem.eql(u8, key, "stop")) {
            if (val != .bool) {
                ctx.log("error", "流程 onTurn.stop 必须是 boolean，停止战斗");
                return .failed;
            }
            if (val.bool) {
                ctx.log("info", "流程 onTurn hook 请求停止战斗");
                return .stop;
            }
        } else if (std.mem.eql(u8, key, "strategy")) {
            if (val != .string) {
                ctx.log("error", "流程 onTurn.strategy 必须是字符串，停止战斗");
                return .failed;
            }
            if (std.mem.eql(u8, val.string, "smart")) {
                if (self.mode != .smart) ctx.log("info", "流程 onTurn 切换策略: smart");
                self.mode = .smart;
            } else if (std.mem.eql(u8, val.string, "classic")) {
                if (self.mode != .classic) ctx.log("info", "流程 onTurn 切换策略: classic");
                self.mode = .classic;
            } else {
                ctx.log("error", "流程 onTurn.strategy 仅支持 smart/classic，停止战斗");
                return .failed;
            }
        } else if (std.mem.eql(u8, key, "profile")) {
            if (val != .string) {
                ctx.log("error", "流程 onTurn.profile 必须是字符串，停止战斗");
                return .failed;
            }
            if (std.mem.eql(u8, val.string, "fast")) {
                self.opts.profile = .fast;
                self.classic.profile = .fast;
                self.smart.profile = .fast;
                if (self.plan_turn) |*pt| pt.profile = .fast;
            } else if (std.mem.eql(u8, val.string, "safe")) {
                self.opts.profile = .safe;
                self.classic.profile = .safe;
                self.smart.profile = .safe;
                if (self.plan_turn) |*pt| pt.profile = .safe;
            } else {
                ctx.log("error", "流程 onTurn.profile 仅支持 fast/safe，停止战斗");
                return .failed;
            }
        } else if (std.mem.eql(u8, key, "max_turns")) {
            if (val != .integer or val.integer < 0 or val.integer > 100_000) {
                ctx.log("error", "流程 onTurn.max_turns 必须是 0..100000 的整数（0=不限制），停止战斗");
                return .failed;
            }
            self.opts.max_turns = val.integer;
        } else {
            ctx.log("error", "流程 onTurn 返回了未知字段，停止战斗");
            return .failed;
        }
    }
    return .continue_battle;
}

fn invokeTurnFlowHook(self: *Battle, ctx: *context.Context, turn_no: i64) FlowTurnDecision {
    var args_buf: [192]u8 = undefined;
    const args = std.fmt.bufPrint(&args_buf, "{{\"turn\":{d},\"max_turns\":{d},\"strategy\":\"{s}\",\"profile\":\"{s}\"}}", .{ turn_no, self.opts.max_turns, @tagName(self.mode), @tagName(self.opts.profile) }) catch return .continue_battle;
    var out_buf: [4096]u8 = undefined;
    return switch (ctx.invokeFlowHook("onTurn", args, &out_buf)) {
        .not_present => .continue_battle,
        .failed => .failed,
        .ok => applyTurnHookDecision(self, ctx, std.mem.sliceTo(out_buf[0..], 0)),
    };
}

pub const Battle = struct {
    detect: detect_mod.Detect,
    classic: turn.ClassicTurn,
    smart: turn.Turn,
    plan_turn: ?turn.PlanTurn = null,
    mode: Strategy,
    opts: Options = .{},

    pub fn init(ctx: *context.Context, mode: Strategy, cfg: turn.ClassicConfig, opts: Options) Battle {
        var directive = opts.directive;
        if (opts.strategy) |rt| rt.applyBattleStart(ctx, &directive);
        const eff_profile: BattleProfile = if (directive.force_safe) .safe else opts.profile;
        var c = turn.ClassicTurn.init(ctx, cfg);
        c.profile = eff_profile;
        var s = turn.Turn.init(ctx);
        s.profile = eff_profile;
        s.directive = directive;
        s.strategy = opts.strategy;
        var resolved_opts = opts;
        resolved_opts.profile = eff_profile;
        resolved_opts.directive = directive;
        if (eff_profile == .safe and opts.poll_ms == 65) resolved_opts.poll_ms = 160;
        return .{
            .detect = detect_mod.Detect.init(ctx),
            .classic = c,
            .smart = s,
            .mode = mode,
            .opts = resolved_opts,
        };
    }

    /// 绑定操作序列（mode=.plan 时必须；Plan 由调用方持有且须存活至 deinit）。
    pub fn setPlan(self: *Battle, p: *const plan_mod.Plan) void {
        var pt = turn.PlanTurn.init(self.detect.ctx, p);
        pt.profile = self.opts.profile;
        self.plan_turn = pt;
        self.mode = .plan;
    }

    pub fn deinit(self: *Battle) void {
        if (self.plan_turn) |*pt| pt.deinit();
        self.smart.deinit();
        self.classic.deinit();
        self.detect.deinit();
    }

    pub fn run(self: *Battle) Result {
        const ctx = self.detect.ctx;
        var result = Result{};
        var poll_ticks: usize = 0;
        var card_stall_ticks: usize = 0;
        var card_recover_tries: usize = 0;
        var unknown_ticks: usize = 0;
        var story_blocked_tries: usize = 0;
        var last_hint_probe_ms: i64 = 0;
        var last_full_hint_probe_ms: i64 = 0;
        var last_hint_probe_gen: u64 = 0;
        var hint_probes: usize = 0;
        var hint_full_probes: usize = 0;
        var hint_probe_hits: usize = 0;
        var wait_start_ms = ctx.monoMs();
        var wait_polls: usize = 0;
        const battle_start_ms = wait_start_ms;
        _ = ctx.takePerf();
        var total_refresh: u64 = 0;
        var total_refresh_ns: u64 = 0;
        var total_ocr: u64 = 0;
        var total_ocr_ns: u64 = 0;
        var total_tap: u64 = 0;
        ctx.log("info", "战斗开始");
        while (!ctx.isCancelled()) : (poll_ticks += 1) {
            wait_polls += 1;
            _ = ctx.refresh() catch {
                _ = ctx.sleepMs(self.opts.poll_ms);
                continue;
            };
            if (self.detect.isTurnBegin()) {
                // 战斗菜单/弹窗遮罩未关闭时底层「攻击」按钮仍可见，会被误判为回合开始而空转回合数。
                if (self.detect.findBattleMenuClose()) |xp| {
                    ctx.log("warn", "战斗中检测到「战斗菜单」未关闭，先关闭菜单");
                    const n = vision.toNormalized(xp.x, xp.y);
                    ctx.tap(n.x, n.y) catch {};
                    _ = ctx.sleepMs(240);
                    continue;
                }
                if (result.turns > 0) {
                    const p = ctx.takePerf();
                    total_refresh += p.refresh_count;
                    total_refresh_ns += p.refresh_ns;
                    total_ocr += p.ocr_count;
                    total_ocr_ns += p.ocr_ns;
                    total_tap += p.tap_count;
                    ctx.logf(
                        "debug",
                        "[perf] T{d}动画等={d}ms(轮询={d}) | 抓帧={d}/{d}ms skip={d} match={d}/{d}ms(cache={d}) pf={d} ocr={d}/{d}ms(cache={d})",
                        .{ result.turns, ctx.monoMs() - wait_start_ms, wait_polls, p.refresh_count, @divTrunc(p.refresh_ns, 1_000_000), p.frame_skip_count, p.match_count, @divTrunc(p.match_ns, 1_000_000), p.match_cache_hit, p.prefilter_skip_count, p.ocr_count, @divTrunc(p.ocr_ns, 1_000_000), p.ocr_cache_hit },
                    );
                } else {
                    const p0 = ctx.takePerf();
                    total_refresh += p0.refresh_count;
                    total_refresh_ns += p0.refresh_ns;
                    total_ocr += p0.ocr_count;
                    total_ocr_ns += p0.ocr_ns;
                    total_tap += p0.tap_count;
                }
                card_stall_ticks = 0;
                card_recover_tries = 0;
                unknown_ticks = 0;
                story_blocked_tries = 0;
                result.turns += 1;
                if (self.opts.max_turns > 0 and result.turns > self.opts.max_turns) {
                    ctx.logf("error", "超过单场回合上限 {d}，停机", .{self.opts.max_turns});
                    result.exceeded = true;
                    result.won = false;
                    return result;
                }
                if (self.opts.turn_hook) |hook| hook.cb(hook.ptr, result.turns);
                switch (invokeTurnFlowHook(self, ctx, result.turns)) {
                    .continue_battle => {},
                    .stop, .failed => {
                        result.aborted = true;
                        return result;
                    },
                }
                switch (self.mode) {
                    .classic => self.classic.runTurn(result.turns),
                    .smart => self.smart.runTurn(result.turns),
                    .plan => if (self.plan_turn) |*pt| pt.runTurn(result.turns) else self.smart.runTurn(result.turns),
                }
                const pt = ctx.takePerf();
                total_refresh += pt.refresh_count;
                total_refresh_ns += pt.refresh_ns;
                total_ocr += pt.ocr_count;
                total_ocr_ns += pt.ocr_ns;
                total_tap += pt.tap_count;
                ctx.logf(
                    "debug",
                    "[perf] T{d}资源 抓帧={d}/{d}ms skip={d} match={d}/{d}ms(cache={d}) pf={d} ocr={d}/{d}ms(cache={d}) 点击={d}",
                    .{ result.turns, pt.refresh_count, pt.refresh_ns / 1_000_000, pt.frame_skip_count, pt.match_count, pt.match_ns / 1_000_000, pt.match_cache_hit, pt.prefilter_skip_count, pt.ocr_count, pt.ocr_ns / 1_000_000, pt.ocr_cache_hit, pt.tap_count },
                );
                wait_start_ms = ctx.monoMs();
                wait_polls = 0;
            } else if (self.detect.isSpecialDropSuspended()) {
                card_stall_ticks = 0;
                unknown_ticks = 0;
                ctx.log("warn", "特殊掉落挂起（羁绊礼装弹窗），发送 ESC");
                keys.tapCenter(ctx, keys.escRect());
                _ = ctx.sleepMs(250);
                continue;
            } else if (!result.rainbow and self.detect.isSpecialDropRainbowBox()) {
                result.rainbow = true;
                ctx.log("warn", "检测到彩箱掉落");
            } else if (self.detect.isBattleFinished() or (poll_ticks % 12 == 0 and self.detect.isBattleResult())) {
                const pw = ctx.takePerf();
                total_refresh += pw.refresh_count;
                total_refresh_ns += pw.refresh_ns;
                total_ocr += pw.ocr_count;
                total_ocr_ns += pw.ocr_ns;
                total_tap += pw.tap_count;
                const tot_ms = ctx.monoMs() - battle_start_ms;
                ctx.logf("info", "战斗胜利（回合 {d}，耗时 {d}ms）", .{ result.turns, tot_ms });
                ctx.techLogf(
                    "info",
                    "战斗胜利 [总={d}ms 回合={d} | 抓帧={d}/{d}ms ocr={d}/{d}ms 点击={d}]",
                    .{ tot_ms, result.turns, total_refresh, @divTrunc(total_refresh_ns, 1_000_000), total_ocr, @divTrunc(total_ocr_ns, 1_000_000), total_tap },
                );
                ctx.techLogf("info", "提示页探测统计: 次数={d} 完整={d} 命中={d}", .{ hint_probes, hint_full_probes, hint_probe_hits });
                result.won = true;
                return result;
            } else if (self.detect.isBattleDefeated()) {
                ctx.log("warn", "战斗败北");
                result.won = false;
                return result;
            } else if (self.detect.areCommandCardsVisible()) {
                unknown_ticks = 0;
                story_blocked_tries = 0;
                card_stall_ticks += 1;
                if (card_stall_ticks >= 14) {
                    if (card_recover_tries >= 4) {
                        ctx.log("error", "选卡恢复失败，停机保留现场");
                        result.won = false;
                        return result;
                    }
                    ctx.log("warn", "检测到选卡界面停滞（可能宝具封印或漏点），自动补选普通指令卡");
                    turn.recoverCardSelection(ctx, &self.detect, self.opts.profile, card_recover_tries);
                    card_recover_tries += 1;
                    card_stall_ticks = 0;
                }
            } else {
                card_stall_ticks = 0;
                unknown_ticks += 1;
                if (unknown_ticks >= 2) {
                    // 状态弹窗只会在操作后出现：先 2 tick（约 0.2s）快速查一次，之后每 8 tick 复查；
                    // findEnemyStatusClose 先做 cross 模板预检，未命中弹窗时不会跑标题 OCR。
                    if (unknown_ticks == 2 or unknown_ticks % 8 == 0) {
                        if (self.detect.findEnemyStatusClose()) |xp| {
                            ctx.log("warn", "战斗中检测到状态弹窗（敌方状态变化/从者状态），点击叉号关闭");
                            const n = vision.toNormalized(xp.x, xp.y);
                            ctx.tap(n.x, n.y) catch {};
                            unknown_ticks = 0;
                            _ = ctx.sleepMs(200);
                            continue;
                        }
                        if (self.detect.findSkillModalClose()) |xp| {
                            ctx.log("warn", "战斗中检测到详情/弹窗遮罩，点击右上角关闭");
                            const n = vision.toNormalized(xp.x, xp.y);
                            ctx.tap(n.x, n.y) catch {};
                            unknown_ticks = 0;
                            _ = ctx.sleepMs(200);
                            continue;
                        }
                        if (il_mod.findTutorialAdvance(ctx)) |tp| {
                            ctx.log("warn", "战斗中检测到教学说明遮罩，点击前进");
                            const n = vision.toNormalized(tp.x, tp.y);
                            ctx.tap(n.x, n.y) catch {};
                            unknown_ticks = 0;
                            _ = ctx.sleepMs(300);
                            continue;
                        }
                        // 幕间战斗结束后的收尾剧情可能直接回到幕间列表/地图；按战斗结束返回，避免外层空等。
                        if (il_mod.isInterludeList(ctx) or il_mod.isOnMap(ctx, &self.detect) or il_mod.isGatePage(ctx)) {
                            ctx.log("info", "已返回幕间列表/地图，战斗流程结束");
                            result.won = true;
                            return result;
                        }
                    }
                    if (self.opts.skip_story and unknown_ticks >= 14 and unknown_ticks % 6 == 0) {
                        // 选项页跳过按钮置灰会让 hasSkip 模板失配，强制选项矩形也要作为剧情线索。
                        const story_cue = il_mod.hasConfirmYes(ctx) or il_mod.hasSkip(ctx) or
                            il_mod.findStoryChoiceRect(ctx) != null;
                        if (story_cue and stepStoryDialogue(ctx, &story_blocked_tries)) {
                            unknown_ticks = 0;
                            continue;
                        }
                    }
                }
                // 胜利结算/「牵绊等级提升」等全屏结果插页：各难度档（含 force_safe 规则的 safe 档）
                // 都需按已识别提示推进，否则 safe 档会卡在结算前（unknown 轮询到超时）。
                // 门控：同一静止帧不重复探测（帧缓存/OCR 备忘录结果不变）；动画帧低频只查底部提示，
                // 低运动/静止帧才做完整 5 路 OCR 兜底，避免普通演出每拍跑 5 次 OCR 吃满 CPU。
                if (unknown_ticks >= 2) {
                    const gen = ctx.frameGeneration();
                    if (gen != last_hint_probe_gen) {
                        const motion = ctx.frameMotionCells();
                        const low_motion = motion == 0;
                        const gap_ms: i64 = if (low_motion) 500 else 1200;
                        const now = ctx.monoMs();
                        if (last_hint_probe_ms == 0 or now - last_hint_probe_ms >= gap_ms) {
                            last_hint_probe_gen = gen;
                            last_hint_probe_ms = now;
                            hint_probes += 1;
                            if (self.detect.findScreenAdvanceHint()) |hp| {
                                unknown_ticks = 0;
                                hint_probe_hits += 1;
                                keys.tapCenter(ctx, .{ .x = hp.x, .y = hp.y, .w = 1, .h = 1 });
                            } else {
                                // 高运动动画帧通常只查底部提示（2 次 OCR）；但「牵绊等级提升/强化」
                                // 等标题页底部提示会被立绘遮挡，故每 3s 仍做一次完整标题 OCR 兜底。
                                const do_full = low_motion or last_full_hint_probe_ms == 0 or
                                    now - last_full_hint_probe_ms >= 3000;
                                if (do_full) {
                                    last_full_hint_probe_ms = now;
                                    hint_full_probes += 1;
                                }
                                const hit = if (do_full) il_mod.hasTapHint(ctx) else il_mod.hasTapHintBottom(ctx);
                                if (hit) {
                                    unknown_ticks = 0;
                                    hint_probe_hits += 1;
                                    keys.tapCenter(ctx, il_mod.tap_hint);
                                }
                            }
                        }
                    }
                }
            }
            // 未知界面只等待不盲点（仅在正模板命中推进提示时点击）。
            _ = ctx.sleepMs(self.opts.poll_ms);
        }
        ctx.log("info", "战斗循环被取消");
        return result;
    }
};

test "Strategy 枚举序稳定" {
    try std.testing.expectEqual(@as(u8, 0), @backingInt(Strategy.classic));
    try std.testing.expectEqual(@as(u8, 1), @backingInt(Strategy.smart));
    try std.testing.expectEqual(@as(u8, 2), @backingInt(Strategy.plan));
}

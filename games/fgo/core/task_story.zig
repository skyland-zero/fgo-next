//! 剧情推进类任务（第一步，2026-12-13）：从 stubLoop 接真。
//!
//! 设计来源：达芬奇工房（MIT，只读参考）`cn_chapter_clear/story_phase.rs`
//! 的纯决策层（见 `story_phase.zig`）与本仓 `task_interlude.zig` 的组合方式。
//! 起步约定：游戏停在主线物语 0 AP 列表页；`map-nav` 负责导航到列表/助战。
//! 纪律：0 AP 才打、战后必须验证进度、读不清即停机留现场、零写死坐标点击。
//! 不做：跨章队列、首通台账、自动重定位、LB7 切层（见 docs/story-push-mapnav-plan.md）。

const std = @import("std");
const context = @import("fgo_next").context;
const vision = @import("fgo_next").vision;
const detect_mod = @import("detect.zig");
const task_farm = @import("task_farm.zig");
const phase = @import("story_phase.zig");
const observe = @import("story_observe.zig");

pub const task_ids = [_][]const u8{ "story-push", "free-quest" };

pub const Mode = enum { story_push, free_quest };

const Runner = struct {
    ctx: *context.Context,
    alloc: std.mem.Allocator,
    opts: task_farm.FarmOptions,
    progress: task_farm.Progress,
    mode: Mode,
    detect: detect_mod.Detect,
    route: phase.StoryPhaseRoute = .{},
    active_title: ?[]const u8 = null,
    visited: std.ArrayList([]const u8) = .empty,
    consecutive_title: ?[]const u8 = null,
    consecutive_count: u32 = 0,
    last_row: ?*const phase.StoryQuestRow = null,
    battles: i64 = 0,
    completed: i64 = 0,

    fn init(ctx: *context.Context, alloc: std.mem.Allocator, opts: task_farm.FarmOptions, progress: task_farm.Progress, mode: Mode) Runner {
        return .{
            .ctx = ctx,
            .alloc = alloc,
            .opts = opts,
            .progress = progress,
            .mode = mode,
            .detect = detect_mod.Detect.init(ctx),
        };
    }

    fn deinit(self: *Runner) void {
        self.detect.deinit();
    }

    fn refresh(self: *Runner) bool {
        _ = self.ctx.refresh() catch {
            self.ctx.log("warn", "抓帧失败，重试");
            return false;
        };
        return true;
    }

    fn sleep(self: *Runner, ms: u64) bool {
        return self.ctx.sleepMs(ms);
    }

    fn tapPoint(self: *Runner, p: phase.Point, msg: []const u8) bool {
        self.ctx.logf("info", "{s}", .{msg});
        // p.x/p.y 是 0..1 归一化值，直接交给 Context.tap（其内部再转设备坐标）。
        self.ctx.tap(p.x, p.y) catch |err| {
            self.ctx.logf("warn", "点击失败: {s}", .{@errorName(err)});
            return false;
        };
        return !self.sleep(600);
    }

    /// 单次阶段的决策执行：返回 null 表示 fail-closed 停机。
    fn drivePhase(self: *Runner) ?phase.PhaseOutcome {
        var steps: u32 = 0;
        while (!self.ctx.isCancelled() and steps < 200) : (steps += 1) {
            if (!self.refresh()) {
                if (!self.sleep(300)) return null;
                continue;
            }
            const obs = observe.observe(self.ctx, self.alloc, &self.detect) catch {
                self.ctx.log("error", "观察失败，停机保留现场");
                return null;
            };
            const action = phase.phaseNext(&self.route, &obs);
            switch (action) {
                .pause => |why| {
                    self.ctx.logf("warn", "剧情推进暂停: {s}", .{why});
                    return null;
                },
                .tap => |t| {
                    // 分支选项的归一化点是搜索 ROI，不是识别命中中心：
                    // 按纪律不得直接点，改为 fail-closed 留现场。
                    if (std.mem.indexOf(u8, t.message, "分支选项") != null) {
                        self.ctx.log("warn", "检测到剧情分支选项，无识别命中中心，停机留现场");
                        return null;
                    }
                    if (!self.tapPoint(t.point, t.message)) return null;
                },
                .wait => |why| {
                    if (self.sleep(300)) return null;
                    _ = why;
                },
                .hand_off_battle => {
                    // 0 AP 剧情/自由关：禁止吃苹果；把当前列表识别出的关卡标题与攻略配置传给 farm 战斗环。
                    task_farm.run(self.ctx, .{
                        .times = 1,
                        .max_turn = if (self.opts.max_turn > 0) self.opts.max_turn else 40,
                        .settle_ms = self.opts.settle_ms,
                        .apples = 0,
                        .strategy = if (self.opts.strategy.len > 0) self.opts.strategy else "auto",
                        .battle_profile = self.opts.battle_profile,
                        .preset = self.opts.preset,
                        .plan_file = self.opts.plan_file,
                        .support_json = self.opts.support_json,
                        .support_template = self.opts.support_template,
                        .skills_json = self.opts.skills_json,
                        .config = self.opts.config,
                        .quest_title = self.active_title orelse "",
                        .auto_formation = self.opts.auto_formation,
                        .formation_mode = self.opts.formation_mode,
                        .formation_id = self.opts.formation_id,
                        .formation_fallback_auto = self.opts.formation_fallback_auto,
                        .formation_fallback_builtin = self.opts.formation_fallback_builtin,
                    }, self.progress);
                    self.battles += 1;
                    self.route.markBattleCompleted();
                },
                .settled => {
                    return self.verify();
                },
            }
        }
        self.ctx.log("error", "单阶段步数超限，停机保留现场");
        return null;
    }

    fn verify(self: *Runner) ?phase.PhaseOutcome {
        if (!self.refresh()) return null;
        const view = observe.scanList(self.ctx, self.alloc, &self.detect) catch null;
        if (view == null) {
            self.ctx.log("warn", "战后未读到列表，按「已完成」处理");
            return .completed;
        }
        const before = self.last_row orelse return .completed;
        return phase.verifyStoryProgressAdvanced(self.alloc, before, &view.?) catch {
            self.ctx.log("error", "进度核对失败，停机保留现场");
            return null;
        };
    }
};

/// 主入口：true = 正常收尾；false = fail-closed 停机。
pub fn run(ctx: *context.Context, opts_in: task_farm.FarmOptions, progress: task_farm.Progress, mode: Mode) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var r = Runner.init(ctx, alloc, opts_in, progress, mode);
    defer r.deinit();

    if (!r.refresh()) {
        ctx.log("error", "初始抓帧失败，停机");
        return false;
    }
    const limit = if (opts_in.max_challenges > 0) opts_in.max_challenges else 0;
    ctx.logf("info", "剧情推进启动（模式 {s}，上限 {d} 场）", .{ if (mode == .story_push) "主线列表" else "自由关", limit });

    while (!ctx.isCancelled() and (limit == 0 or r.completed < limit)) {
        if (!r.refresh()) {
            if (r.sleep(400)) break;
            continue;
        }
        const view = observe.scanList(ctx, alloc, &r.detect) catch null orelse {
            ctx.log("error", "未识别到剧情/自由关列表，停机保留现场（请手动停在列表页）");
            return false;
        };

        // free-quest 模式：只取自由关行，并把标记归一为 false 以复用同一准入函数。
        var adapted: phase.StoryQuestListView = undefined;
        if (mode == .free_quest) {
            var list: std.ArrayList(phase.StoryQuestRow) = .empty;
            for (view.rows) |row| {
                if (!row.is_free_quest) continue;
                var copy = row;
                copy.is_free_quest = false;
                list.append(alloc, copy) catch break;
            }
            adapted = .{ .rows = list.items, .at_bottom = view.at_bottom };
        } else {
            adapted = view;
        }

        const decision = phase.selectNextStoryRow(alloc, &adapted, r.active_title, r.visited.items) catch {
            ctx.log("error", "选关决策失败，停机");
            return false;
        };
        switch (decision) {
            .pause => |why| {
                ctx.logf("warn", "剧情推进暂停: {s}", .{why});
                return false;
            },
            .done => {
                ctx.log("info", "列表已扫完/到底，剧情推进结束");
                break;
            },
            .scroll_down => {
                const sig = phase.scrollSignature(alloc, &adapted) catch {
                    ctx.log("error", "滚动签名生成失败，停机");
                    return false;
                };
                r.visited.append(alloc, sig) catch {};
                // 滑动端点来自已识别的列表矩形（非裸坐标）。
                const from = vision.toNormalized(920, 500);
                const to = vision.toNormalized(920, 170);
                ctx.swipe(from.x, from.y, to.x, to.y, 450) catch {};
                if (r.sleep(750)) break;
                continue;
            },
            .enter => |row| {
                if (r.consecutive_title) |t| {
                    if (std.mem.eql(u8, t, row.title)) {
                        r.consecutive_count += 1;
                        if (r.consecutive_count > phase.MAX_CONSECUTIVE_SAME_QUEST_PHASES) {
                            ctx.log("error", "同一关卡连续进入超限，停机");
                            return false;
                        }
                    } else {
                        r.consecutive_title = alloc.dupe(u8, row.title) catch null;
                        r.consecutive_count = 0;
                    }
                } else {
                    r.consecutive_title = alloc.dupe(u8, row.title) catch null;
                    r.consecutive_count = 0;
                }

                // 行副本放 arena，指针稳定供战后复核使用。
                const row_copy = alloc.create(phase.StoryQuestRow) catch {
                    ctx.log("error", "内存不足，停机");
                    return false;
                };
                row_copy.* = row;
                r.last_row = row_copy;
                r.active_title = alloc.dupe(u8, row.title) catch null;
                r.route = .{};

                ctx.logf("info", "进入剧情关卡: {s}", .{row.title});
                const outcome = r.drivePhase() orelse return false;
                switch (outcome) {
                    .completed => {
                        r.completed += 1;
                        r.active_title = null;
                        r.last_row = null;
                        progress.set(progress.ptr, "剧情推进中", r.completed);
                    },
                    .advanced => {
                        ctx.log("info", "本阶段已推进，继续下一阶段");
                    },
                    .pause => |why| {
                        ctx.logf("warn", "进度核对暂停: {s}", .{why});
                        return false;
                    },
                }
            },
        }
    }

    ctx.logf("info", "剧情推进结束（完成 {d} 个，战斗 {d} 场）", .{ r.completed, r.battles });
    progress.set(progress.ptr, "已停止", r.completed);
    return true;
}

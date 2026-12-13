//! 单场战斗状态环（Phase 3 切片 4，移植 FGO-py `Battle`）：
//! 回合开始 → 执行一回合策略；挂起弹窗 → ESC；彩箱标记；
//! 结束（战利品页）→ 胜；败北页 → 负。未知界面不推进、只等待（fail-closed 由上层超时收口）。

const std = @import("std");
const context = @import("context.zig");
const detect_mod = @import("detect.zig");
const turn = @import("turn.zig");
const keys = @import("keys.zig");
const plan_mod = @import("plan.zig");
const card = @import("card.zig");

pub const Strategy = enum { classic, smart, plan };
pub const BattleProfile = card.BattleProfile;

pub const Options = struct {
    /// 单场回合上限（源统一默认 40）：超过即停并报告（fail-closed）。
    max_turns: i64 = 40,
    poll_ms: u64 = 90,
    profile: BattleProfile = .fast,
};

pub const Result = struct {
    won: bool = false,
    turns: i64 = 0,
    rainbow: bool = false,
    /// 超过 max_turns 被停（上层按异常处理）。
    exceeded: bool = false,
};

pub const Battle = struct {
    detect: detect_mod.Detect,
    classic: turn.ClassicTurn,
    smart: turn.Turn,
    plan_turn: ?turn.PlanTurn = null,
    mode: Strategy,
    opts: Options = .{},

    pub fn init(ctx: *context.Context, mode: Strategy, cfg: turn.ClassicConfig, opts: Options) Battle {
        var c = turn.ClassicTurn.init(ctx, cfg);
        c.profile = opts.profile;
        var s = turn.Turn.init(ctx);
        s.profile = opts.profile;
        var resolved_opts = opts;
        if (opts.profile == .safe and opts.poll_ms == 90) resolved_opts.poll_ms = 160;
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
        ctx.log("info", "战斗开始");
        while (!ctx.isCancelled()) : (poll_ticks += 1) {
            _ = ctx.refresh() catch {
                _ = ctx.sleepMs(self.opts.poll_ms);
                continue;
            };
            if (self.detect.isTurnBegin()) {
                result.turns += 1;
                if (result.turns > self.opts.max_turns) {
                    ctx.logf("error", "超过单场回合上限 {d}，停机", .{self.opts.max_turns});
                    result.exceeded = true;
                    result.won = false;
                    return result;
                }
                switch (self.mode) {
                    .classic => self.classic.runTurn(result.turns),
                    .smart => self.smart.runTurn(result.turns),
                    .plan => if (self.plan_turn) |*pt| pt.runTurn(result.turns) else self.smart.runTurn(result.turns),
                }
            } else if (self.detect.isSpecialDropSuspended()) {
                ctx.log("warn", "特殊掉落挂起（羁绊礼装弹窗），发送 ESC");
                keys.tapCenter(ctx, keys.escRect());
                _ = ctx.sleepMs(250);
                continue;
            } else if (!result.rainbow and self.detect.isSpecialDropRainbowBox()) {
                result.rainbow = true;
                ctx.log("warn", "检测到彩箱掉落");
            } else if (self.detect.isBattleFinished() or (poll_ticks % 12 == 0 and self.detect.isBattleResult())) {
                ctx.log("info", "战斗胜利");
                result.won = true;
                return result;
            } else if (self.detect.isBattleDefeated()) {
                ctx.log("warn", "战斗败北");
                result.won = false;
                return result;
            } else if (self.opts.profile == .fast) {
                if (self.detect.findScreenAdvanceHint()) |hp| {
                    keys.tapCenter(ctx, .{ .x = hp.x, .y = hp.y, .w = 1, .h = 1 });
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
    try std.testing.expectEqual(@as(u8, 0), @intFromEnum(Strategy.classic));
    try std.testing.expectEqual(@as(u8, 1), @intFromEnum(Strategy.smart));
    try std.testing.expectEqual(@as(u8, 2), @intFromEnum(Strategy.plan));
}

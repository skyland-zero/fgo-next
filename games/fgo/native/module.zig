//! FGO 游戏包 native 模块：向通用 Core 注册 FGO native 任务/操作。
//!
//! 复杂/高频逻辑留在 Zig；TSX 流程通过 ctx.runNative 调用（需 flow.json 白名单）。
//! 原生循环可在安全点反向调用 TSX hook（例如战斗每回合开始前触发 onTurn）。

const std = @import("std");
const fgo = @import("fgo_next");
const core = @import("../core/root.zig");
const tasks = @import("tasks.zig");
const runtime_mod = @import("runtime.zig");

pub const task_meta = [_]fgo.flow_native_registry.TaskMeta{
    .{ .id = "fgo.login", .title = "登录", .description = "启动游戏并推进公告/更新到主界面；argsJson 可选 {pkg,timeout_ms}" },
    .{ .id = "fgo.daily-fp", .title = "每日免费友情池", .description = "执行每日免费友情池抽卡（复用 task_daily.runFp）" },
    .{ .id = "fgo.battle-once", .title = "单场战斗", .description = "从当前战斗界面打完一场（复用 task_farm.fightOnceFull）；每回合开始前调用流程 hooks.onTurn，argsJson 可选 {strategy,max_turns,profile}" },
    .{ .id = "fgo.rankup-battle", .title = "强化任务编队战斗", .description = "从当前画面完成 AP/苹果、助战、编队、开战并执行 Zig 自动战斗，战斗结束到达结算画面立即返回（不结算）；argsJson 兼容 farm/interlude 选项，可带 quest_title 用于 TS 策略匹配" },
    .{ .id = "fgo.enhance-campaign-save", .title = "保存强化活动缓存", .description = "把 argsJson（JSON 对象，如从者强化入口横幅的活动类型/剩余时间/过期时间）原子写入 %LOCALAPPDATA%\\automation\\enhance_campaigns.json；覆盖写，不读取" },
    .{ .id = "fgo.list-dense", .title = "选择列表切密排", .description = "确保当前从者/礼装选择列表为最密档 4x4（点击左下角缩放按钮直到 inventory/icon_scale_small 精确命中）；确认不了返回失败" },
    .{ .id = "fgo.servant-pick", .title = "列表选从者（单页）", .description = "在密排从者选择列表当前页按头像眼部特征找目标从者并点击；argsJson {servant_id, exp_bonus?, reset?}；本页没有返回失败（由流程翻页）；exp_bonus 按闪烁相位多帧采样；reset 清空黑名单" },
    .{ .id = "fgo.servant-verify", .title = "核验已选从者", .description = "核验强化页当前已选从者就是目标：已选（无+框）、等级可读、HP/ATK 与数值表某级一致；argsJson {servant_id}；失败会把最近一次点击位置加入选人黑名单" },
};

pub fn getTaskMeta() []const fgo.flow_native_registry.TaskMeta {
    return &task_meta;
}

/// FGO 游戏包组合根：创建游戏运行时并向通用 GameHost 注册扩展。
pub fn install(host: *fgo.GameHost) void {
    _ = runtime_mod.Runtime.install(host);
    register(host);
}

pub fn register(host: *fgo.GameHost) void {
    const handlers = [_]fgo.flow_native_registry.Handler{ runLogin, runDailyFp, runBattleOnce, runRankupBattle, runEnhanceCampaignSave, runListDense, runServantPick, runServantVerify };
    inline for (task_meta, handlers) |m, h| {
        host.registerNativeTask(.{
            .id = m.id,
            .title = m.title,
            .description = m.description,
            .run = h,
        });
    }
    tasks.register(host);
}

fn runLogin(ctx: *fgo.context.Context, args_json: []const u8) bool {
    var pkg: []const u8 = "";
    var timeout_ms: i64 = 90_000;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    if (args_json.len > 0) {
        const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
            ctx.log("error", "fgo.login: argsJson 不是合法 JSON");
            return false;
        };
        if (parsed.value != .object) {
            ctx.log("error", "fgo.login: argsJson 必须是 JSON 对象");
            return false;
        }
        const obj = parsed.value.object;
        if (obj.get("pkg")) |v| {
            if (v != .string) {
                ctx.log("error", "fgo.login: pkg 必须是字符串");
                return false;
            }
            pkg = arena.allocator().dupe(u8, v.string) catch return false;
        }
        if (obj.get("timeout_ms")) |v| {
            if (v != .integer or v.integer < 1000 or v.integer > 600_000) {
                ctx.log("error", "fgo.login: timeout_ms 必须是 1000..600000 的整数");
                return false;
            }
            timeout_ms = v.integer;
        }
    }
    return core.task_login.run(ctx, .{ .pkg = pkg, .timeout_ms = timeout_ms });
}

fn runEnhanceCampaignSave(ctx: *fgo.context.Context, args_json: []const u8) bool {
    const alloc = ctx.deps.allocator;
    const io = ctx.deps.io;
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
        ctx.log("error", "fgo.enhance-campaign-save: argsJson 不是合法 JSON");
        return false;
    };
    if (parsed.value != .object) {
        ctx.log("error", "fgo.enhance-campaign-save: argsJson 必须是 JSON 对象");
        return false;
    }
    const path = fgo.app_paths.localDataPath(alloc, "enhance_campaigns.json") catch {
        ctx.log("error", "fgo.enhance-campaign-save: 数据目录不可用");
        return false;
    };
    defer alloc.free(path);
    if (std.fs.path.dirname(path)) |dir_path| {
        std.Io.Dir.cwd().createDirPath(io, dir_path) catch {};
    }
    const tmp = std.fmt.allocPrint(alloc, "{s}.tmp", .{path}) catch return false;
    defer alloc.free(tmp);
    var file = std.Io.Dir.cwd().createFile(io, tmp, .{}) catch |err| {
        ctx.logf("error", "fgo.enhance-campaign-save: 创建临时文件失败 {s}", .{@errorName(err)});
        return false;
    };
    file.writeStreamingAll(io, args_json) catch |err| {
        file.close(io);
        ctx.logf("error", "fgo.enhance-campaign-save: 写入失败 {s}", .{@errorName(err)});
        return false;
    };
    file.close(io);
    const cwd = std.Io.Dir.cwd();
    cwd.rename(tmp, cwd, path, io) catch |err| {
        ctx.logf("error", "fgo.enhance-campaign-save: 重命名失败 {s}", .{@errorName(err)});
        return false;
    };
    ctx.logf("info", "强化活动缓存已写入 {s}", .{path});
    return true;
}

fn runListDense(ctx: *fgo.context.Context, args_json: []const u8) bool {
    _ = args_json;
    return core.task_enhance.listDense(ctx);
}

fn runServantPick(ctx: *fgo.context.Context, args_json: []const u8) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch return false;
    if (parsed.value != .object) return false;
    const o = parsed.value.object;
    const id = if (o.get("servant_id")) |v| (if (v == .string) v.string else "") else "";
    if (id.len == 0) {
        ctx.log("error", "fgo.servant-pick: 缺少 servant_id");
        return false;
    }
    const exp_bonus = if (o.get("exp_bonus")) |v| (v == .bool and v.bool) else false;
    const reset = if (o.get("reset")) |v| (v == .bool and v.bool) else false;
    return core.task_enhance.servantPick(ctx, id, exp_bonus, reset);
}

fn runServantVerify(ctx: *fgo.context.Context, args_json: []const u8) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch return false;
    if (parsed.value != .object) return false;
    const id = if (parsed.value.object.get("servant_id")) |v| (if (v == .string) v.string else "") else "";
    if (id.len == 0) {
        ctx.log("error", "fgo.servant-verify: 缺少 servant_id");
        return false;
    }
    return core.task_enhance.servantVerify(ctx, id);
}

fn runDailyFp(ctx: *fgo.context.Context, args_json: []const u8) bool {
    _ = args_json;
    return core.task_daily.runFp(ctx);
}

fn ignoreProgress(_: *anyopaque, _: []const u8, _: i64) void {}

fn runRankupBattle(ctx: *fgo.context.Context, args_json: []const u8) bool {
    var arena = std.heap.ArenaAllocator.init(ctx.deps.allocator);
    defer arena.deinit();
    const opts = tasks.parseFarmOptions(arena.allocator(), args_json) catch {
        ctx.log("error", "fgo.rankup-battle: argsJson 不是合法 JSON 对象");
        return false;
    };
    var dummy: u8 = 0;
    const progress = core.task_farm.Progress{ .ptr = &dummy, .set = ignoreProgress };
    const res = core.task_interlude.runBattleOnly(ctx, opts, opts.quest_title, progress);
    ctx.logf("info", "fgo.rankup-battle 结束: {s}", .{@tagName(res)});
    return res == .won;
}

fn runBattleOnce(ctx: *fgo.context.Context, args_json: []const u8) bool {
    var mode: core.battle.Strategy = .smart;
    var max_turns: i64 = 40;
    var profile: core.battle.BattleProfile = .fast;
    var skip_story = true;
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    if (args_json.len > 0 and !std.mem.eql(u8, std.mem.trim(u8, args_json, " \t\r\n"), "{}")) {
        const parsed = std.json.parseFromSlice(std.json.Value, arena.allocator(), args_json, .{}) catch {
            ctx.log("error", "fgo.battle-once: argsJson 不是合法 JSON");
            return false;
        };
        if (parsed.value != .object) {
            ctx.log("error", "fgo.battle-once: argsJson 必须是 JSON 对象");
            return false;
        }
        const obj = parsed.value.object;
        if (obj.get("strategy")) |v| {
            if (v != .string) {
                ctx.log("error", "fgo.battle-once: strategy 必须是字符串");
                return false;
            }
            if (std.mem.eql(u8, v.string, "classic") or std.mem.eql(u8, v.string, "cards")) {
                mode = .classic;
            } else if (std.mem.eql(u8, v.string, "smart") or std.mem.eql(u8, v.string, "auto")) {
                mode = .smart;
            } else {
                ctx.log("error", "fgo.battle-once: strategy 仅支持 smart/auto/classic/cards");
                return false;
            }
        }
        if (obj.get("max_turns")) |v| {
            if (v != .integer or v.integer < 1 or v.integer > 1000) {
                ctx.log("error", "fgo.battle-once: max_turns 必须是 1..1000 的整数");
                return false;
            }
            max_turns = v.integer;
        }
        if (obj.get("profile")) |v| {
            if (v != .string) {
                ctx.log("error", "fgo.battle-once: profile 必须是字符串");
                return false;
            }
            if (std.mem.eql(u8, v.string, "fast")) {
                profile = .fast;
            } else if (std.mem.eql(u8, v.string, "safe")) {
                profile = .safe;
            } else {
                ctx.log("error", "fgo.battle-once: profile 仅支持 fast/safe");
                return false;
            }
        }
        if (obj.get("skip_story")) |v| {
            if (v != .bool) {
                ctx.log("error", "fgo.battle-once: skip_story 必须是 boolean");
                return false;
            }
            skip_story = v.bool;
        }
    }
    const plan = core.plan.Plan{};
    var dummy: u8 = 0;
    const progress = core.task_farm.Progress{ .ptr = &dummy, .set = ignoreProgress };
    const res = core.task_farm.fightOnceFull(ctx, mode, .{}, &plan, max_turns, profile, .{}, null, skip_story, progress);
    ctx.logf("info", "fgo.battle-once 结束: won={} turns={d} exceeded={} aborted={}", .{ res.won, res.turns, res.exceeded, res.aborted });
    return res.won and !res.exceeded and !res.aborted;
}

//! 每日日常清单（2026-12-13）：数据驱动的一键日常。
//!
//! 清单在 `games/fgo/tables/daily.json`（内嵌；可用 `config` 选项指向用户文件覆盖）。
//! 每个步骤只声明任务 id / 是否启用 / 次数，执行语义在 task_daily.zig。
//! 依据：
//!   - Mooncell 御主任务/日常：通关 1/2/3 次关卡（各 10 魔力棱镜，完成自动领取）；
//!   - FGO-py dailyFpSummon / dailyStorySummon（每日免费友情 10 连、每日 1 石）；
//!   - MaaFgo 免费友情10连 / 常驻每日1抽（每日免费 1 抽）/ 每日1石（有偿）。
//! 纪律：默认不消耗有偿石；需要每日 1 石时显式 `paid` 或把该步骤 enabled 置 true。

const std = @import("std");

const builtin_json = @embedFile("builtin_daily");

pub const Step = struct {
    task: []const u8,
    enabled: bool = true,
    /// 需要次数的步骤使用（daily-battle：战斗次数；0=用任务默认值）。
    times: i64 = 0,
    note: []const u8 = "",
};

pub const Config = struct {
    version: i64 = 1,
    note: []const u8 = "",
    steps: []const Step = &.{},
};

/// 解析结果：config 的字符串/切片由 arena 持有，deinit 时一并释放。
pub const Loaded = struct {
    config: Config,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *Loaded) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn find(self: *const Loaded, task_id: []const u8) ?*const Step {
        for (self.config.steps) |*s| {
            if (std.mem.eql(u8, s.task, task_id)) return s;
        }
        return null;
    }
};

pub const ParseError = error{ InvalidDailyConfig, OutOfMemory };

/// 解析日常清单 JSON（未知字段忽略，空步骤/空 task 视为非法）。
pub fn parse(allocator: std.mem.Allocator, text: []const u8) ParseError!Loaded {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const config = std.json.parseFromSliceLeaky(Config, arena.allocator(), text, .{
        .ignore_unknown_fields = true,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidDailyConfig,
    };
    if (config.steps.len == 0) return error.InvalidDailyConfig;
    for (config.steps) |s| {
        if (s.task.len == 0) return error.InvalidDailyConfig;
    }
    return .{ .config = config, .arena = arena };
}

/// 读取内嵌默认清单。
pub fn loadBuiltin(allocator: std.mem.Allocator) ParseError!Loaded {
    return parse(allocator, builtin_json);
}

/// 读取用户清单文件（绝对/相对路径均可）。
pub fn loadFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !Loaded {
    const text = blk: {
        if (std.Io.Dir.path.isAbsolute(path)) {
            var dir = try std.Io.Dir.openDirAbsolute(io, std.Io.Dir.path.dirname(path) orelse "/", .{});
            defer dir.close(io);
            break :blk try dir.readFileAlloc(io, std.Io.Dir.path.basename(path), allocator, .limited(1 << 20));
        }
        break :blk try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(1 << 20));
    };
    defer allocator.free(text);
    return parse(allocator, text);
}

test "内置日常清单：顺序与默认开关" {
    const alloc = std.testing.allocator;
    var loaded = try loadBuiltin(alloc);
    defer loaded.deinit();
    try std.testing.expectEqual(@as(usize, 5), loaded.config.steps.len);
    try std.testing.expectEqualStrings("login", loaded.config.steps[0].task);
    try std.testing.expectEqualStrings("daily-fp", loaded.config.steps[1].task);
    try std.testing.expectEqualStrings("daily-permanent", loaded.config.steps[2].task);
    try std.testing.expectEqualStrings("daily-story", loaded.config.steps[3].task);
    try std.testing.expect(loaded.config.steps[3].enabled == false);
    try std.testing.expectEqualStrings("daily-battle", loaded.config.steps[4].task);
    try std.testing.expect(loaded.config.steps[4].enabled == false);
    try std.testing.expectEqual(@as(i64, 3), loaded.config.steps[4].times);
}

test "自定义清单：enabled/times 覆盖" {
    const alloc = std.testing.allocator;
    var loaded = try parse(alloc,
        \\{"steps":[{"task":"daily-fp","enabled":false},{"task":"daily-story","enabled":true},{"task":"mail","times":7}]}
    );
    defer loaded.deinit();
    try std.testing.expectEqual(@as(usize, 3), loaded.config.steps.len);
    try std.testing.expect(!loaded.config.steps[0].enabled);
    try std.testing.expect(loaded.config.steps[1].enabled);
    const mail = loaded.find("mail") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(i64, 7), mail.times);
}

test "空 steps / 空 task 拒绝" {
    const alloc = std.testing.allocator;
    try std.testing.expectError(error.InvalidDailyConfig, parse(alloc, "{\"steps\":[]}"));
    try std.testing.expectError(error.InvalidDailyConfig, parse(alloc, "{\"steps\":[{\"task\":\"\"}]}"));
}

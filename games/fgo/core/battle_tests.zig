//! 战斗策略与核心检测回归测试入口（只跑本入口覆盖的模块，不跑全量 zig build test）。
const std = @import("std");

test {
    _ = std;
    _ = @import("battle_planner.zig");
    _ = @import("battle_belief.zig");
    _ = @import("battlemeta.zig");
    _ = @import("mystic_code.zig");
    _ = @import("strategy_types.zig");
    _ = @import("tables.zig");
    _ = @import("detect.zig");
    _ = @import("story_observe.zig");
    _ = @import("task_daily.zig");
    _ = @import("task_mail.zig");
    _ = @import("formations.zig");
    _ = @import("task_scan.zig");
}

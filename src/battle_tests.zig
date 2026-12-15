//! 战斗策略相关测试入口（只跑本入口覆盖的模块，不跑全量 zig build test）。
const std = @import("std");

test {
    _ = std;
    _ = @import("core/battle_planner.zig");
    _ = @import("core/battle_belief.zig");
    _ = @import("core/battlemeta.zig");
    _ = @import("core/mystic_code.zig");
    _ = @import("core/interlude_strategy.zig");
    _ = @import("tables.zig");
}

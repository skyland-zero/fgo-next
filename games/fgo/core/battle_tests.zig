//! 战斗策略相关测试入口（只跑本入口覆盖的模块，不跑全量 zig build test）。
const std = @import("std");

test {
    _ = std;
    _ = @import("battle_planner.zig");
    _ = @import("battle_belief.zig");
    _ = @import("battlemeta.zig");
    _ = @import("mystic_code.zig");
    _ = @import("interlude_strategy.zig");
    _ = @import("tables.zig");
}

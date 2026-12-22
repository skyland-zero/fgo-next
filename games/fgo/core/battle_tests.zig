//! 战斗相关离线测试根（仅保留仍由 Zig 维护的识别/表/查询模块；Lua 战斗逻辑用 lua-check 校验）。
const std = @import("std");

test {
    _ = std;
    _ = @import("battlemeta.zig");
    _ = @import("battle_directive.zig");
    _ = @import("battle_plan_json.zig");
    _ = @import("tables.zig");
    _ = @import("detect.zig");
    _ = @import("formations.zig");
    _ = @import("presets.zig");
    _ = @import("task_scan.zig");
}

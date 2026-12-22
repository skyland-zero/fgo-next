-- Lua 任务 step() 返回值约定（与 games/fgo/core/lua_engine.zig 对应）。

return {
  RUNNING = 0,
  DONE = 1,
  FAILED = 2,
  CANCELLED = 3,
}

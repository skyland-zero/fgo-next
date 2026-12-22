//! GameHost: thin generic facade passed to a game package's install(host) entry.

const std = @import("std");
const engine_mod = @import("../engine/engine.zig");
const task_registry = @import("../engine/task_registry.zig");
const native_registry = @import("../flow/native_registry.zig");
const registry = @import("registry.zig");

pub const GameHost = struct {
    engine: *engine_mod.Engine,

    pub fn init(engine: *engine_mod.Engine) GameHost {
        return .{ .engine = engine };
    }

    pub fn registerTask(self: *GameHost, entry: task_registry.TaskEntry) void {
        self.engine.registerTask(entry);
    }

    pub fn registerNativeTask(self: *GameHost, def: native_registry.TaskDef) void {
        self.engine.registerNativeTask(def);
    }

    /// 解析后的游戏包目录（Lua 任务根目录：<game_dir>/<task>/dist/<task>.lua|json）。
    pub fn luaTasksDir(self: *GameHost) []const u8 {
        return self.engine.luaTasksDir();
    }

    pub fn io(self: *GameHost) std.Io {
        return self.engine.io;
    }

    pub fn allocator(self: *GameHost) std.mem.Allocator {
        return self.engine.allocator;
    }

    pub fn setStrategyLoader(self: *GameHost, f: task_registry.StrategyLoaderFn) void {
        self.engine.setStrategyLoader(f);
    }

    pub fn setTemplatesReloadHook(self: *GameHost, f: *const fn (std.Io) void) void {
        self.engine.setTemplatesReloadHook(f);
    }

    pub fn registerCapability(self: *GameHost, cap: registry.Capability) bool {
        return self.engine.capabilities.register(cap);
    }

    pub fn registerEventKind(self: *GameHost, ev: registry.EventKind) bool {
        return self.engine.event_kinds.register(ev);
    }

    pub fn setStatusProvider(self: *GameHost, provider: registry.StatusProvider) void {
        self.engine.status_provider = provider;
    }

    pub fn setContextInit(self: *GameHost, context_init: registry.ContextInit) void {
        self.engine.context_init = context_init;
    }

    pub fn setLifecycle(self: *GameHost, lifecycle: registry.Lifecycle) void {
        self.engine.lifecycle = lifecycle;
    }

    pub fn setLogObserver(self: *GameHost, observer: registry.LogObserver) void {
        self.engine.log_observer = observer;
    }

    pub fn setGameData(self: *GameHost, ptr: *anyopaque) void {
        self.engine.game_data = ptr;
    }

    pub fn emitGameEvent(self: *GameHost, kind: []const u8, text: []const u8) void {
        self.engine.emitGameEvent(kind, text);
    }

    pub fn setGameIdentity(self: *GameHost, id: []const u8, display_name: []const u8) void {
        self.engine.setGameIdentity(id, display_name);
    }

    pub fn setPreloadTemplates(self: *GameHost, names: []const []const u8) void {
        self.engine.setPreloadTemplates(names);
    }

    pub fn setTemplatesRegion(self: *GameHost, region: []const u8) void {
        self.engine.setTemplatesRegion(region);
    }
};

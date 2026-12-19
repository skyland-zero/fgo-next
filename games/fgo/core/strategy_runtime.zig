//! FGO TS 战斗策略运行时：加载 games/fgo/strategies/dist 策略包，经 QuickJS 纯 JSON 调度匹配规则/hook patch。
//! - 策略源码/打包由 games/fgo/tools/build_strategies.ts 生成；运行时只读 dist/manifest.json + dist/<category>.js。
//! - 热更新：文件内容哈希变化时创建新 VM 校验并原子替换；失败保留旧版本（启动期失败则回退默认智能战斗）。
//! - 策略 VM 不暴露设备能力；所有指令字段经 strategy_types.zig 白名单/范围校验后合并。

const std = @import("std");
const context = @import("fgo_next").context;
const svm = @import("fgo_next").strategy_vm;
const types = @import("strategy_types.zig");

pub const default_rel_dir = "games/fgo/strategies/dist";
const expected_api_version: i64 = 1;
const max_manifest_bytes: usize = 256 * 1024;
const max_bundle_bytes: usize = 1024 * 1024;
const match_out_bytes: usize = 64 * 1024;
const hook_out_bytes: usize = 16 * 1024;
const meta_out_bytes: usize = 64 * 1024;

pub const Validation = struct {
    rule_count: usize = 0,
    source: []const u8 = "",
};

const LoadDiag = struct {
    buf: [384]u8 = undefined,
    len: usize = 0,

    fn set(self: *LoadDiag, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(&self.buf, fmt, args) catch self.buf[0..0];
        self.len = s.len;
    }

    fn text(self: *const LoadDiag) []const u8 {
        return self.buf[0..self.len];
    }

    fn clear(self: *LoadDiag) void {
        self.len = 0;
    }
};

const ManifestCat = struct {
    category: []const u8 = "",
    file: []const u8 = "",
    count: i64 = 0,
    sha256: []const u8 = "",
    bytes: i64 = 0,
};

const ManifestCfg = struct {
    version: i64 = 0,
    apiVersion: i64 = 0,
    generatedAt: []const u8 = "",
    categories: []const ManifestCat = &.{},
};

const BundleSrc = struct {
    file: []const u8,
    source: []const u8,
};

const LoadedSource = struct {
    arena: std.heap.ArenaAllocator,
    label: []const u8 = "",
    manifest_bytes: []const u8 = "",
    bundles: []const BundleSrc = &.{},
    hash: u64 = 0,
    manifest_count: usize = 0,
    has_manifest: bool = false,

    fn deinit(self: *LoadedSource) void {
        self.arena.deinit();
    }
};

pub const Runtime = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    vm: ?svm.Vm = null,
    arena: std.heap.ArenaAllocator,
    /// 回合级 patch arena：每次 applyTurn 重置，防止长回合战斗在 self.arena 中无限累积。
    turn_arena: std.heap.ArenaAllocator,
    source_path: []u8 = &.{},
    rule_count: usize = 0,
    snapshot_hash: u64 = 0,
    has_snapshot: bool = false,
    has_failed_hash: bool = false,
    last_failed_hash: u64 = 0,
    /// 最近一次成功加载的 (custom_path, manifest+全部 bundle 路径与 mtime/size) 摘要；
    /// refreshCtx 未变化时跳过整包读盘与哈希。
    stat_sig: u64 = 0,
    has_stat_sig: bool = false,
    stat_custom_path: []u8 = &.{},
    stat_paths: std.ArrayList([]u8) = .empty,
    read_failure_logged: bool = false,
    last_ctx: ?*context.Context = null,
    active_id: []const u8 = "",
    info_json: []const u8 = "",
    hooks: types.HookFlags = .{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io) Runtime {
        return .{
            .allocator = allocator,
            .io = io,
            .arena = std.heap.ArenaAllocator.init(allocator),
            .turn_arena = std.heap.ArenaAllocator.init(allocator),
        };
    }

    fn clearStatCache(self: *Runtime) void {
        if (self.stat_custom_path.len > 0) self.allocator.free(self.stat_custom_path);
        self.stat_custom_path = &.{};
        for (self.stat_paths.items) |p| self.allocator.free(p);
        self.stat_paths.clearRetainingCapacity();
        self.has_stat_sig = false;
        self.stat_sig = 0;
    }

    pub fn deinit(self: *Runtime) void {
        if (self.vm) |*v| v.deinit();
        self.vm = null;
        if (self.source_path.len > 0) self.allocator.free(self.source_path);
        self.source_path = &.{};
        self.clearStatCache();
        self.stat_paths.deinit(self.allocator);
        self.turn_arena.deinit();
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn count(self: *const Runtime) usize {
        return self.rule_count;
    }

    pub fn sourcePath(self: *const Runtime) []const u8 {
        return self.source_path;
    }

    pub fn hasOnBattleStart(self: *const Runtime) bool {
        return self.vm != null and self.hooks.on_battle_start;
    }

    pub fn hasOnWaveStart(self: *const Runtime) bool {
        return self.vm != null and self.hooks.on_wave_start;
    }

    pub fn hasOnTurn(self: *const Runtime) bool {
        return self.vm != null and self.hooks.on_turn;
    }

    /// 加载/热重载策略包（失败保留当前版本；启动期失败回退默认智能战斗）。
    pub fn refreshCtx(self: *Runtime, ctx: *context.Context, custom_path: []const u8) void {
        self.last_ctx = ctx;
        const tdir = if (ctx.deps.templates) |t| t.dir else "";
        _ = self.refreshInternal(ctx, custom_path, tdir);
    }

    fn currentStatSig(self: *const Runtime, custom_path: []const u8) ?u64 {
        if (!self.has_stat_sig or self.vm == null) return null;
        if (!std.mem.eql(u8, self.stat_custom_path, custom_path)) return null;
        if (self.stat_paths.items.len == 0) return null;
        var h: u64 = 14695981039346656037;
        for (self.stat_paths.items) |p| {
            const st = std.Io.Dir.cwd().statFile(self.io, p, .{}) catch return null;
            hashUpdate(&h, p);
            const mtime_ns: i96 = st.mtime.toNanoseconds();
            hashUpdate(&h, std.mem.asBytes(&mtime_ns));
            hashUpdate(&h, std.mem.asBytes(&st.size));
        }
        return h;
    }

    fn saveStatCache(self: *Runtime, custom_path: []const u8, src: *const LoadedSource) void {
        var next_paths: std.ArrayList([]u8) = .empty;
        errdefer {
            for (next_paths.items) |p| self.allocator.free(p);
            next_paths.deinit(self.allocator);
        }
        const next_custom = self.allocator.dupe(u8, custom_path) catch return;
        errdefer self.allocator.free(next_custom);
        var h: u64 = 14695981039346656037;
        if (src.has_manifest) {
            const st = std.Io.Dir.cwd().statFile(self.io, src.label, .{}) catch {
                self.allocator.free(next_custom);
                return;
            };
            const mp = self.allocator.dupe(u8, src.label) catch {
                self.allocator.free(next_custom);
                return;
            };
            next_paths.append(self.allocator, mp) catch {
                self.allocator.free(mp);
                self.allocator.free(next_custom);
                return;
            };
            hashUpdate(&h, mp);
            const mtime_ns: i96 = st.mtime.toNanoseconds();
            hashUpdate(&h, std.mem.asBytes(&mtime_ns));
            hashUpdate(&h, std.mem.asBytes(&st.size));
            const base_dir = std.Io.Dir.path.dirname(src.label) orelse ".";
            for (src.bundles) |b| {
                const full = std.fs.path.join(self.allocator, &.{ base_dir, b.file }) catch {
                    for (next_paths.items) |p| self.allocator.free(p);
                    next_paths.deinit(self.allocator);
                    self.allocator.free(next_custom);
                    return;
                };
                const bst = std.Io.Dir.cwd().statFile(self.io, full, .{}) catch {
                    self.allocator.free(full);
                    for (next_paths.items) |p| self.allocator.free(p);
                    next_paths.deinit(self.allocator);
                    self.allocator.free(next_custom);
                    return;
                };
                next_paths.append(self.allocator, full) catch {
                    self.allocator.free(full);
                    for (next_paths.items) |p| self.allocator.free(p);
                    next_paths.deinit(self.allocator);
                    self.allocator.free(next_custom);
                    return;
                };
                hashUpdate(&h, full);
                const bm: i96 = bst.mtime.toNanoseconds();
                hashUpdate(&h, std.mem.asBytes(&bm));
                hashUpdate(&h, std.mem.asBytes(&bst.size));
            }
        } else {
            const st = std.Io.Dir.cwd().statFile(self.io, src.label, .{}) catch {
                self.allocator.free(next_custom);
                return;
            };
            const mp = self.allocator.dupe(u8, src.label) catch {
                self.allocator.free(next_custom);
                return;
            };
            next_paths.append(self.allocator, mp) catch {
                self.allocator.free(mp);
                self.allocator.free(next_custom);
                return;
            };
            hashUpdate(&h, mp);
            const mtime_ns: i96 = st.mtime.toNanoseconds();
            hashUpdate(&h, std.mem.asBytes(&mtime_ns));
            hashUpdate(&h, std.mem.asBytes(&st.size));
        }
        self.clearStatCache();
        self.stat_custom_path = next_custom;
        self.stat_paths = next_paths;
        self.stat_sig = h;
        self.has_stat_sig = true;
    }

    fn refreshInternal(self: *Runtime, ctx: ?*context.Context, custom_path: []const u8, templates_dir: []const u8) bool {
        if (self.currentStatSig(custom_path)) |sig| {
            if (sig == self.stat_sig) return true;
        }
        var diag: LoadDiag = .{};
        var src = self.loadSource(custom_path, templates_dir, &diag) catch |err| {
            if (ctx) |c| {
                if (!self.read_failure_logged) {
                    self.read_failure_logged = true;
                    if (diag.text().len > 0) {
                        c.techLogf("warn", "关卡策略包读取失败（{s}）: {s}，保持当前版本/默认策略", .{ @errorName(err), diag.text() });
                    } else {
                        c.techLogf("warn", "关卡策略包读取失败（{s}），保持当前版本/默认策略", .{@errorName(err)});
                    }
                }
            }
            return false;
        };
        defer src.deinit();
        self.read_failure_logged = false;

        if (self.has_snapshot and self.vm != null and self.snapshot_hash == src.hash) {
            self.saveStatCache(custom_path, &src);
            return true;
        }
        if (self.has_failed_hash and self.last_failed_hash == src.hash) return false;

        const had_vm = self.vm != null;
        self.installSource(&src, &diag) catch |err| {
            self.has_failed_hash = true;
            self.last_failed_hash = src.hash;
            if (ctx) |c| {
                if (diag.text().len > 0) {
                    c.techLogf("warn", "关卡策略包校验/加载失败（{s}）: {s}，保持当前版本/默认策略", .{ @errorName(err), diag.text() });
                } else {
                    c.techLogf("warn", "关卡策略包校验/加载失败（{s}），保持当前版本/默认策略", .{@errorName(err)});
                }
            }
            return false;
        };
        self.saveStatCache(custom_path, &src);
        if (ctx) |c| {
            c.techLogf("info", "{s}关卡策略包: {d} 条策略 ({s})", .{
                if (had_vm) "热更新" else "已加载",
                self.rule_count,
                self.source_path,
            });
        }
        return true;
    }

    /// 独立加载校验（不依赖任务 Context），用于 reload_strategies / 查询工具。
    pub fn loadFresh(allocator: std.mem.Allocator, io: std.Io, custom_path: []const u8, templates_dir: []const u8) !Runtime {
        var rt = Runtime.init(allocator, io);
        errdefer rt.deinit();
        var diag: LoadDiag = .{};
        var src = try rt.loadSource(custom_path, templates_dir, &diag);
        defer src.deinit();
        try rt.installSource(&src, &diag);
        return rt;
    }

    fn loadSource(self: *Runtime, custom_path: []const u8, templates_dir: []const u8, diag: *LoadDiag) !LoadedSource {
        var src = LoadedSource{ .arena = std.heap.ArenaAllocator.init(self.allocator) };
        errdefer src.arena.deinit();
        const a = src.arena.allocator();

        if (custom_path.len > 0) {
            if (std.mem.endsWith(u8, custom_path, ".js")) {
                const bytes = readFileText(a, self.io, custom_path, max_bundle_bytes) catch |err| {
                    diag.set("读取自定义策略包失败({s}): {s}", .{ custom_path, @errorName(err) });
                    return err;
                };
                const name = std.Io.Dir.path.basename(custom_path);
                const bundles = try a.alloc(BundleSrc, 1);
                bundles[0] = .{ .file = name, .source = bytes };
                src.label = custom_path;
                src.bundles = bundles;
                src.hash = fnv1a2(custom_path, bytes);
                src.manifest_count = 0;
                src.has_manifest = false;
                return src;
            }
            const manifest_path = if (std.mem.endsWith(u8, custom_path, ".json"))
                custom_path
            else
                std.fs.path.join(a, &.{ custom_path, "manifest.json" }) catch return error.OutOfMemory;
            self.fillManifestSource(&src, manifest_path, diag) catch |err| return err;
            return src;
        }

        var dirs: [4][]const u8 = undefined;
        var n_dirs: usize = 0;
        if (templates_dir.len > 0) {
            if (std.Io.Dir.path.dirname(templates_dir)) |base| {
                if (std.fs.path.join(a, &.{ base, "strategies", "dist" })) |d| {
                    dirs[n_dirs] = d;
                    n_dirs += 1;
                } else |_| {}
            }
        }
        dirs[n_dirs] = default_rel_dir;
        n_dirs += 1;
        dirs[n_dirs] = "../" ++ default_rel_dir;
        n_dirs += 1;
        dirs[n_dirs] = "strategies/dist";
        n_dirs += 1;

        var last_err: anyerror = error.ManifestNotFound;
        for (dirs[0..n_dirs]) |dir| {
            const manifest_path = std.fs.path.join(a, &.{ dir, "manifest.json" }) catch continue;
            diag.clear();
            if (self.fillManifestSource(&src, manifest_path, diag)) |_| {
                return src;
            } else |err| {
                last_err = err;
            }
        }
        if (diag.text().len == 0) diag.set("未找到 {s}/manifest.json", .{default_rel_dir});
        return last_err;
    }

    fn fillManifestSource(self: *Runtime, src: *LoadedSource, manifest_path: []const u8, diag: *LoadDiag) !void {
        const a = src.arena.allocator();
        const manifest_bytes = readFileText(a, self.io, manifest_path, max_manifest_bytes) catch |err| {
            diag.set("读取策略 manifest 失败({s}): {s}", .{ manifest_path, @errorName(err) });
            return err;
        };
        const cfg = std.json.parseFromSliceLeaky(ManifestCfg, a, manifest_bytes, .{
            .ignore_unknown_fields = true,
            .allocate = .alloc_always,
        }) catch {
            diag.set("策略 manifest 不是合法 JSON: {s}", .{manifest_path});
            return error.InvalidManifest;
        };
        if (cfg.version < 1 or cfg.apiVersion != expected_api_version) {
            diag.set("策略 manifest 版本不受支持 (version={d} apiVersion={d})", .{ cfg.version, cfg.apiVersion });
            return error.UnsupportedManifest;
        }
        if (cfg.categories.len == 0) {
            diag.set("策略 manifest 未列出任何类别", .{});
            return error.InvalidManifest;
        }
        const base_dir = std.Io.Dir.path.dirname(manifest_path) orelse ".";
        const bundles = try a.alloc(BundleSrc, cfg.categories.len);
        var hash: u64 = 14695981039346656037;
        hashUpdate(&hash, manifest_bytes);
        var total: usize = 0;
        for (cfg.categories, 0..) |cat, i| {
            if (cat.file.len == 0 or cat.file.len > 128 or containsPathSep(cat.file) or std.mem.indexOf(u8, cat.file, "..") != null) {
                diag.set("策略 manifest file 非法: {s}", .{cat.file});
                return error.InvalidManifest;
            }
            if (cat.category.len == 0 or cat.count < 0) {
                diag.set("策略 manifest 类别条目非法: {s}", .{cat.file});
                return error.InvalidManifest;
            }
            const path = std.fs.path.join(a, &.{ base_dir, cat.file }) catch return error.OutOfMemory;
            const bytes = readFileText(a, self.io, path, max_bundle_bytes) catch |err| {
                diag.set("读取策略包 {s} 失败: {s}", .{ cat.file, @errorName(err) });
                return err;
            };
            hashUpdate(&hash, cat.file);
            hashUpdate(&hash, bytes);
            bundles[i] = .{ .file = cat.file, .source = bytes };
            total += @intCast(cat.count);
        }
        src.label = manifest_path;
        src.manifest_bytes = manifest_bytes;
        src.bundles = bundles;
        src.hash = hash;
        src.manifest_count = total;
        src.has_manifest = true;
    }

    fn installSource(self: *Runtime, src: *const LoadedSource, diag: *LoadDiag) !void {
        // 直接在独立临时 VM 上 eval（失败由 errdefer 丢弃，不影响旧 VM），消除 SyntaxValidator 双倍编译。
        var vm = svm.Vm.init(self.allocator, self.io, .{}) catch |err| {
            diag.set("策略 VM 初始化失败（{s}；检查 flow_quickjs.dll）", .{@errorName(err)});
            return err;
        };
        errdefer vm.deinit();
        vm.eval(dispatch_prelude_js, "<strategy-prelude>") catch |err| {
            diag.set("策略调度 prelude 加载失败: {s}", .{vm.lastError()});
            return err;
        };
        for (src.bundles) |b| {
            vm.eval(b.source, b.file) catch |err| {
                diag.set("策略包 {s} 执行失败: {s} {s}", .{ b.file, @errorName(err), vm.lastError() });
                return err;
            };
        }
        const out_buf = try self.allocator.alloc(u8, meta_out_bytes);
        defer self.allocator.free(out_buf);
        vm.callJson("{\"op\":\"meta\"}", out_buf) catch |err| {
            diag.set("策略包校验调用失败: {s} {s}", .{ @errorName(err), vm.lastError() });
            return err;
        };
        var tmp = std.heap.ArenaAllocator.init(self.allocator);
        defer tmp.deinit();
        const ta = tmp.allocator();
        const meta_text = std.mem.sliceTo(out_buf, 0);
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, ta, meta_text, .{ .allocate = .alloc_always }) catch {
            diag.set("策略包校验返回非法 JSON", .{});
            return error.InvalidStrategyData;
        };
        if (parsed != .object) {
            diag.set("策略包校验返回非对象", .{});
            return error.InvalidStrategyData;
        }
        const obj = parsed.object;
        const ok_v = obj.get("ok") orelse {
            diag.set("策略包校验返回缺少 ok", .{});
            return error.InvalidStrategyData;
        };
        if (ok_v != .bool or !ok_v.bool) {
            const msg = if (obj.get("error")) |ev| (if (ev == .string) ev.string else "unknown") else "unknown";
            diag.set("策略包校验失败: {s}", .{msg});
            return error.InvalidStrategyData;
        }
        const count_v = obj.get("count") orelse {
            diag.set("策略包校验返回缺少 count", .{});
            return error.InvalidStrategyData;
        };
        if (count_v != .integer or count_v.integer < 1 or count_v.integer > 100000) {
            diag.set("策略包校验 count 非法", .{});
            return error.InvalidStrategyData;
        }
        const loaded_count: usize = @intCast(count_v.integer);
        if (src.has_manifest and src.manifest_count != loaded_count) {
            diag.set("策略数量不一致: manifest={d} bundle={d}", .{ src.manifest_count, loaded_count });
            return error.InvalidStrategyData;
        }
        const new_path = try self.allocator.dupe(u8, src.label);
        if (self.vm) |*old| old.deinit();
        self.vm = vm;
        if (self.source_path.len > 0) self.allocator.free(self.source_path);
        self.source_path = new_path;
        self.rule_count = loaded_count;
        self.snapshot_hash = src.hash;
        self.has_snapshot = true;
        self.has_failed_hash = false;
        return;
    }

    /// 按「secondary 优先，其次 primary；最长 key 命中且先出现者优先」匹配关卡策略。
    /// 返回的 QuestRule 切片由 Runtime 内部 arena 持有，至下次 matchQuest/refresh 前有效。
    pub fn matchQuest(self: *Runtime, primary: []const u8, secondary: []const u8) ?types.QuestRule {
        if (self.vm == null) return null;
        _ = self.arena.reset(.retain_capacity);
        self.active_id = "";
        self.info_json = "";
        self.hooks = .{};
        const a = self.arena.allocator();

        var tmp = std.heap.ArenaAllocator.init(self.allocator);
        defer tmp.deinit();
        const ta = tmp.allocator();
        var req_obj: std.json.ObjectMap = .empty;
        req_obj.put(ta, "op", .{ .string = "match" }) catch return self.matchFail("构建匹配请求失败", "");
        req_obj.put(ta, "primary", .{ .string = primary }) catch return self.matchFail("构建匹配请求失败", "");
        req_obj.put(ta, "secondary", .{ .string = secondary }) catch return self.matchFail("构建匹配请求失败", "");
        const req = std.json.Stringify.valueAlloc(ta, std.json.Value{ .object = req_obj }, .{}) catch return self.matchFail("序列化匹配请求失败", "");
        const out = ta.alloc(u8, match_out_bytes) catch return self.matchFail("分配匹配输出缓冲失败", "");
        const vm = &self.vm.?;
        vm.callJson(req, out) catch |err| {
            return self.matchFail("策略匹配调用失败", switch (err) {
                error.MissingDispatch => "MissingDispatch",
                error.ResultTooLarge => "ResultTooLarge",
                error.ScriptException => vm.lastError(),
                else => @errorName(err),
            });
        };
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, a, std.mem.sliceTo(out, 0), .{ .allocate = .alloc_always }) catch {
            return self.matchFail("策略匹配返回非法 JSON", "");
        };
        if (parsed != .object) return self.matchFail("策略匹配返回非对象", "");
        const obj = parsed.object;
        if (obj.get("ok")) |okv| {
            if (okv != .bool or !okv.bool) {
                const msg = if (obj.get("error")) |ev| (if (ev == .string) ev.string else "unknown") else "unknown";
                return self.matchFail("策略匹配失败", msg);
            }
        } else return self.matchFail("策略匹配返回缺少 ok", "");
        const matched_v = obj.get("matched") orelse return null;
        if (matched_v == .null) return null;
        var diag: types.Diag = .{};
        const parsed_rule = types.parseRule(a, matched_v, &diag) catch {
            return self.matchFail("策略匹配结果字段非法", diag.text());
        };
        self.active_id = parsed_rule.id;
        self.hooks = parsed_rule.hooks;

        var info_obj: std.json.ObjectMap = .empty;
        info_obj.put(a, "title", .{ .string = if (primary.len > 0) primary else secondary }) catch {};
        info_obj.put(a, "primary", .{ .string = primary }) catch {};
        info_obj.put(a, "secondary", .{ .string = secondary }) catch {};
        info_obj.put(a, "id", .{ .string = parsed_rule.id }) catch {};
        info_obj.put(a, "category", .{ .string = parsed_rule.rule.category }) catch {};
        info_obj.put(a, "name", .{ .string = parsed_rule.rule.name }) catch {};
        info_obj.put(a, "status", .{ .string = parsed_rule.rule.status }) catch {};
        self.info_json = std.json.Stringify.valueAlloc(a, std.json.Value{ .object = info_obj }, .{}) catch "";
        return parsed_rule.rule;
    }

    fn matchFail(self: *Runtime, what: []const u8, detail: []const u8) ?types.QuestRule {
        if (self.last_ctx) |c| {
            if (detail.len > 0) {
                c.techLogf("error", "[TS] {s}: {s}", .{ what, detail });
            } else {
                c.techLogf("error", "[TS] {s}", .{what});
            }
        }
        return null;
    }

    fn requestPatch(self: *Runtime, ctx: *context.Context, hook_name: []const u8, state_json: []const u8, patch_alloc: std.mem.Allocator) ?types.DirectivePatch {
        const vm = if (self.vm) |*v| v else return null;
        if (self.active_id.len == 0) return null;
        var tmp = std.heap.ArenaAllocator.init(self.allocator);
        defer tmp.deinit();
        const ta = tmp.allocator();
        const id_json = std.json.Stringify.valueAlloc(ta, std.json.Value{ .string = self.active_id }, .{}) catch {
            ctx.techLogf("error", "[TS] 策略 {s} {s} 请求序列化失败", .{ self.active_id, hook_name });
            return null;
        };
        const req = std.fmt.allocPrint(ta, "{{\"op\":\"hook\",\"id\":{s},\"hook\":\"{s}\",\"state\":{s}}}", .{ id_json, hook_name, state_json }) catch {
            ctx.techLogf("error", "[TS] 策略 {s} {s} 请求序列化失败", .{ self.active_id, hook_name });
            return null;
        };
        const out = ta.alloc(u8, hook_out_bytes) catch return null;
        vm.callJson(req, out) catch |err| {
            ctx.techLogf("error", "[TS] 策略 {s} {s} 调用失败: {s} {s}", .{ self.active_id, hook_name, @errorName(err), vm.lastError() });
            return null;
        };
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, ta, std.mem.sliceTo(out, 0), .{ .allocate = .alloc_always }) catch {
            ctx.techLogf("error", "[TS] 策略 {s} {s} 返回非法 JSON", .{ self.active_id, hook_name });
            return null;
        };
        if (parsed != .object) {
            ctx.techLogf("error", "[TS] 策略 {s} {s} 返回非对象", .{ self.active_id, hook_name });
            return null;
        }
        const obj = parsed.object;
        if (obj.get("ok")) |okv| {
            if (okv != .bool or !okv.bool) {
                const msg = if (obj.get("error")) |ev| (if (ev == .string) ev.string else "unknown") else "unknown";
                ctx.techLogf("error", "[TS] 策略 {s} {s} 执行失败: {s}", .{ self.active_id, hook_name, msg });
                return null;
            }
        } else {
            ctx.techLogf("error", "[TS] 策略 {s} {s} 返回缺少 ok", .{ self.active_id, hook_name });
            return null;
        }
        const patch_v = obj.get("patch") orelse return null;
        if (patch_v == .null) return null;
        var diag: types.Diag = .{};
        const patch = types.parsePatch(patch_alloc, patch_v, &diag) catch {
            ctx.techLogf("error", "[TS] 策略 {s} {s} patch 非法: {s}", .{ self.active_id, hook_name, diag.text() });
            return null;
        };
        return patch;
    }

    fn logPatch(self: *Runtime, ctx: *context.Context, hook_name: []const u8, directive: *const types.BattleDirective) void {
        ctx.techLogf("info", "[TS] 策略 {s} {s} 指令已更新: target_mode={s} force_safe={} prefer_arts_charge={} hold_np={d} card_combo='{s}' avoid_buff={} name_priority={d}", .{
            self.active_id,
            hook_name,
            @tagName(directive.target_mode),
            directive.force_safe,
            directive.prefer_arts_charge,
            directive.hold_np_turns,
            directive.card_combo,
            directive.avoid_buff_skills,
            directive.name_priority.len,
        });
    }

    /// 战斗开始 hook：一次性合并进 directive（之后作为 base_directive 生效）。
    pub fn applyBattleStart(self: *Runtime, ctx: *context.Context, directive: *types.BattleDirective) void {
        if (!self.hasOnBattleStart()) return;
        const patch = self.requestPatch(ctx, "onBattleStart", self.info_json, self.arena.allocator()) orelse return;
        if (types.applyPatch(directive, patch)) self.logPatch(ctx, "onBattleStart", directive);
    }

    /// 波次开始 hook：应用并返回 patch 供调用方在后续回合重放；返回 null 表示不改。
    pub fn invokeWaveStart(self: *Runtime, ctx: *context.Context, state_json: []const u8, directive: *types.BattleDirective) ?types.DirectivePatch {
        if (!self.hasOnWaveStart()) return null;
        const patch = self.requestPatch(ctx, "onWaveStart", state_json, self.arena.allocator()) orelse return null;
        if (types.applyPatch(directive, patch)) self.logPatch(ctx, "onWaveStart", directive);
        return patch;
    }

    /// 回合开始 hook：仅影响当前回合（下一回合由 applyStageDirective 从 base 重建后重新调用）。
    pub fn applyTurn(self: *Runtime, ctx: *context.Context, state_json: []const u8, directive: *types.BattleDirective) void {
        if (!self.hasOnTurn()) return;
        _ = self.turn_arena.reset(.retain_capacity);
        const patch = self.requestPatch(ctx, "onTurn", state_json, self.turn_arena.allocator()) orelse return;
        if (types.applyPatch(directive, patch)) self.logPatch(ctx, "onTurn", directive);
    }
};

/// 模块级便捷入口：独立加载并校验策略包（供 reload/查询工具使用）。
pub fn loadFresh(allocator: std.mem.Allocator, io: std.Io, custom_path: []const u8, templates_dir: []const u8) !Runtime {
    return Runtime.loadFresh(allocator, io, custom_path, templates_dir);
}

fn readFileText(allocator: std.mem.Allocator, io: std.Io, path: []const u8, max: usize) ![]u8 {
    if (std.Io.Dir.path.isAbsolute(path)) {
        var dir = try std.Io.Dir.openDirAbsolute(io, std.Io.Dir.path.dirname(path) orelse "/", .{});
        defer dir.close(io);
        return dir.readFileAlloc(io, std.Io.Dir.path.basename(path), allocator, .limited(max));
    }
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(max));
}

fn containsPathSep(s: []const u8) bool {
    for (s) |c| {
        if (c == '/' or c == '\\') return true;
    }
    return false;
}

fn hashUpdate(h: *u64, bytes: []const u8) void {
    for (bytes) |b| {
        h.* ^= b;
        h.* *%= 0x100000001b3;
    }
}

fn fnv1a2(a: []const u8, b: []const u8) u64 {
    var h: u64 = 14695981039346656037;
    hashUpdate(&h, a);
    hashUpdate(&h, b);
    return h;
}

const dispatch_prelude_js =
    \\(function () {
    \\  var DEFAULTS = {
    \\    category: "general",
    \\    name: "",
    \\    target_mode: "auto",
    \\    force_safe: true,
    \\    prefer_arts_charge: false,
    \\    no_wave_hold: false,
    \\    allow_support_np: false,
    \\    detect_immortal_boss: false,
    \\    focus_danger_np: false,
    \\    avoid_aoe_when_adds: false,
    \\    focus_immortal_for_guts: false,
    \\    prefer_same_color_chain: false,
    \\    protect_support: false,
    \\    max_skills_per_turn: 0,
    \\    hold_np_turns: 0,
    \\    avoid_buff_skills: false,
    \\    disable_master_skills: false,
    \\    buff_remove_on_boss: false,
    \\    sync_buff_with_np: false,
    \\    card_combo: "",
    \\    limited_mystic_code: "",
    \\    support_servant_id: 0,
    \\    support_template: "",
    \\    support_force_npc: false,
    \\    formation_skip: false,
    \\    status: "",
    \\    source: "",
    \\    notes: ""
    \\  };
    \\  function bundles() {
    \\    var b = globalThis.__fgoStrategyBundles;
    \\    return Array.isArray(b) ? b : [];
    \\  }
    \\  var cachedEntries = null;
    \\  var cachedById = null;
    \\  function list() {
    \\    if (cachedEntries) return cachedEntries;
    \\    var out = [];
    \\    var bs = bundles();
    \\    for (var i = 0; i < bs.length; i++) {
    \\      var arr = bs[i] && bs[i].strategies;
    \\      if (!Array.isArray(arr)) continue;
    \\      for (var j = 0; j < arr.length; j++) out.push({ strategy: arr[j], category: bs[i].category || "general" });
    \\    }
    \\    cachedEntries = out;
    \\    return out;
    \\  }
    \\  function cloneArray(v) { return Array.isArray(v) ? v.slice() : []; }
    \\  function normalize(s, bundleCategory) {
    \\    var o = {};
    \\    o.id = typeof s.id === "string" ? s.id : "";
    \\    for (var k in DEFAULTS) {
    \\      if (Object.prototype.hasOwnProperty.call(DEFAULTS, k)) {
    \\        o[k] = (s[k] === undefined) ? DEFAULTS[k] : s[k];
    \\      }
    \\    }
    \\    if (s.category === undefined && bundleCategory) o.category = bundleCategory;
    \\    o.keys = cloneArray(s.keys);
    \\    o.name_priority = cloneArray(s.name_priority);
    \\    o.variants = Array.isArray(s.variants) ? s.variants : [];
    \\    o.stage_overrides = Array.isArray(s.stage_overrides) ? s.stage_overrides : [];
    \\    o.formation = null;
    \\    if (s.formation && typeof s.formation === "object") {
    \\      o.formation = {
    \\        servants: cloneArray(s.formation.servants),
    \\        equips: cloneArray(s.formation.equips),
    \\        noSupport: !!s.formation.noSupport
    \\      };
    \\    }
    \\    o.hooks = {
    \\      onBattleStart: typeof s.onBattleStart === "function",
    \\      onWaveStart: typeof s.onWaveStart === "function",
    \\      onTurn: typeof s.onTurn === "function"
    \\    };
    \\    return o;
    \\  }
    \\  function longestKeyLen(hay, keys) {
    \\    if (!hay) return 0;
    \\    var best = 0;
    \\    for (var i = 0; i < keys.length; i++) {
    \\      var k = keys[i];
    \\      if (typeof k === "string" && k.length > best && hay.indexOf(k) !== -1) best = k.length;
    \\    }
    \\    return best;
    \\  }
    \\  function validate() {
    \\    var entries = list();
    \\    var ids = {};
    \\    var errors = [];
    \\    var modes = {auto:1,multi_class_sweep:1,adds_first:1,focus_boss_first:1,rush_break:1,stall_survive:1};
    \\    for (var i = 0; i < entries.length; i++) {
    \\      var s = entries[i].strategy;
    \\      var where = "bundle[" + i + "]";
    \\      if (!s || typeof s !== "object") { errors.push(where + " must be object"); continue; }
    \\      if (typeof s.id !== "string" || s.id.length === 0) { errors.push(where + " missing id"); continue; }
    \\      where = s.id;
    \\      if (ids[s.id]) { errors.push("duplicate id " + s.id); continue; }
    \\      ids[s.id] = 1;
    \\      var hasMatchFn = typeof s.match === "function";
    \\      if ((!Array.isArray(s.keys) || s.keys.length === 0) && !hasMatchFn) errors.push(where + " keys required");
    \\      if (typeof s.target_mode !== "undefined" && !modes[s.target_mode]) errors.push(where + " invalid target_mode");
    \\      if (s.formation != null) {
    \\        if (typeof s.formation !== "object" || !Array.isArray(s.formation.servants)) errors.push(where + " invalid formation");
    \\      }
    \\    }
    \\    return errors;
    \\  }
    \\  function findMatch(req) {
    \\    var entries = list();
    \\    var primary = typeof req.primary === "string" ? req.primary : "";
    \\    var secondary = typeof req.secondary === "string" ? req.secondary : "";
    \\    var info = { title: primary || secondary, primary: primary, secondary: secondary };
    \\    var passes = [secondary, primary];
    \\    for (var pass = 0; pass < 2; pass++) {
    \\      var hay = passes[pass];
    \\      if (!hay) continue;
    \\      var best = null;
    \\      var bestLen = 0;
    \\      for (var i = 0; i < entries.length; i++) {
    \\        var e = entries[i];
    \\        var s = e.strategy;
    \\        if (!s || typeof s !== "object") continue;
    \\        if (typeof s.match === "function") {
    \\          var ok = false;
    \\          try {
    \\            var matched = s.match(info);
    \\            if (matched && (typeof matched === "object" || typeof matched === "function") && typeof matched.then === "function") {
    \\              throw new Error("async strategy match is not supported");
    \\            }
    \\            ok = !!matched;
    \\          } catch (err) { throw new Error("strategy " + s.id + " match failed: " + (err && err.message ? err.message : String(err))); }
    \\          if (!ok) continue;
    \\        }
    \\        var hasKeys = Array.isArray(s.keys) && s.keys.length > 0;
    \\        var l = longestKeyLen(hay, hasKeys ? s.keys : []);
    \\        if (!hasKeys && l === 0 && typeof s.match === "function") l = 1;
    \\        if (l > bestLen) { bestLen = l; best = e; }
    \\      }
    \\      if (best) return best;
    \\    }
    \\    return null;
    \\  }
    \\  function findByStrategyId(id) {
    \\    if (!cachedById) {
    \\      var map = Object.create(null);
    \\      var entries = list();
    \\      for (var i = 0; i < entries.length; i++) {
    \\        var s = entries[i].strategy;
    \\        if (s && typeof s.id === "string" && s.id.length > 0 && !(s.id in map)) map[s.id] = s;
    \\      }
    \\      cachedById = map;
    \\    }
    \\    return cachedById[id] || null;
    \\  }
    \\  function handle(req) {
    \\    if (!req || typeof req !== "object") return { ok: false, error: "request must be an object" };
    \\    var op = req.op;
    \\    if (op === "meta") {
    \\      var errs = validate();
    \\      if (errs.length > 0) return { ok: false, error: errs.join("; ") };
    \\      var entries = list();
    \\      return { ok: true, count: entries.length };
    \\    }
    \\    if (op === "match") {
    \\      var found = findMatch(req);
    \\      if (!found) return { ok: true, matched: null };
    \\      return { ok: true, matched: normalize(found.strategy, found.category) };
    \\    }
    \\    if (op === "hook") {
    \\      var s = findByStrategyId(req.id);
    \\      if (!s) return { ok: false, error: "strategy not found: " + req.id };
    \\      var hook = req.hook;
    \\      if (hook !== "onBattleStart" && hook !== "onWaveStart" && hook !== "onTurn") return { ok: false, error: "unknown hook: " + hook };
    \\      var fn = s[hook];
    \\      if (typeof fn !== "function") return { ok: false, error: "hook not defined: " + hook };
    \\      try {
    \\        var patch = fn.call(s, req.state);
    \\        if (patch && (typeof patch === "object" || typeof patch === "function") && typeof patch.then === "function") {
    \\          return { ok: false, error: "async strategy hook is not supported: " + hook };
    \\        }
    \\        if (patch === undefined || patch === null) return { ok: true, patch: null };
    \\        return { ok: true, patch: patch };
    \\      } catch (err) {
    \\        return { ok: false, error: String(err && err.stack ? err.stack : (err && err.message ? err.message : String(err))) };
    \\      }
    \\    }
    \\    return { ok: false, error: "unknown op: " + String(op) };
    \\  }
    \\  globalThis.__flowHooks = {
    \\    __strategy: function (_ctx, req) { return handle(req); }
    \\  };
    \\})();
    \\
;

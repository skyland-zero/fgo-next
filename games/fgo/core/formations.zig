//! 编队配置存储与目录/库存辅助。
//!
//! 数据模型对应游戏编队：10 个栏位（1..9 用户指定编队，10 预留智能/自动编队），
//! 每栏 6 个卡位（先发 3 + 支援 3），其中 1 个为助战位（support=true，可保存期望的
//! 助战从者/礼装 ID 并在选助战阶段匹配；留空则自动择优），其余为己方从者及其礼装。
//!
//! 配置文件：<安装目录>\formations.json（由 framework/app_paths 解析，旧目录经清单 legacyDataDirs 迁移）。
//! 固定长度内部表示避免运行期切片生命周期问题；JSON 读写仅用临时 arena。

const std = @import("std");
const api = @import("fgo_next").api;
const app_paths = @import("fgo_next").app_paths;
const tables = @import("tables.zig");

pub const formation_count: usize = 10;
pub const smart_slot: u8 = 10;
pub const slot_count: usize = 6;
pub const max_id_len: usize = 24;
pub const max_name_len: usize = 64;
pub const max_preset_id_len: usize = 64;

pub const config_rel_name = "formations.json";
pub const inventory_servants_path = "servant_inventory.json";
pub const inventory_equips_path = "servant_inventory_equips.json";

pub const OwnedSlot = struct {
    servant_id: [max_id_len]u8 = @splat(0),
    servant_len: u8 = 0,
    equip_id: [max_id_len]u8 = @splat(0),
    equip_len: u8 = 0,
    support: bool = false,

    pub fn servant(self: *const OwnedSlot) []const u8 {
        return self.servant_id[0..self.servant_len];
    }
    pub fn equip(self: *const OwnedSlot) []const u8 {
        return self.equip_id[0..self.equip_len];
    }
    pub fn setServant(self: *OwnedSlot, s: []const u8) void {
        const n = @min(s.len, max_id_len);
        if (n > 0) @memcpy(self.servant_id[0..n], s[0..n]);
        self.servant_len = @intCast(n);
    }
    pub fn setEquip(self: *OwnedSlot, s: []const u8) void {
        const n = @min(s.len, max_id_len);
        if (n > 0) @memcpy(self.equip_id[0..n], s[0..n]);
        self.equip_len = @intCast(n);
    }
    pub fn clear(self: *OwnedSlot) void {
        self.servant_len = 0;
        self.equip_len = 0;
        self.support = false;
    }
};

pub const OwnedFormation = struct {
    slot: u8 = 1,
    name: [max_name_len]u8 = @splat(0),
    name_len: u8 = 0,
    preset_id: [max_preset_id_len]u8 = @splat(0),
    preset_id_len: u8 = 0,
    mystic_code_id: i32 = 0,
    slots: [slot_count]OwnedSlot = @splat(.{}),

    pub fn nameSlice(self: *const OwnedFormation) []const u8 {
        return self.name[0..self.name_len];
    }
    pub fn setName(self: *OwnedFormation, s: []const u8) void {
        // 截断到合法 UTF-8 边界
        var n = @min(s.len, max_name_len);
        while (n > 0 and !std.unicode.utf8ValidateSlice(s[0..n])) : (n -= 1) {}
        if (n > 0) @memcpy(self.name[0..n], s[0..n]);
        self.name_len = @intCast(n);
    }
    pub fn presetIdSlice(self: *const OwnedFormation) []const u8 {
        return self.preset_id[0..self.preset_id_len];
    }
    pub fn setPresetId(self: *OwnedFormation, s: []const u8) void {
        const n = @min(s.len, max_preset_id_len);
        if (n > 0) @memcpy(self.preset_id[0..n], s[0..n]);
        self.preset_id_len = @intCast(n);
    }
    pub fn supportIndex(self: *const OwnedFormation) ?usize {
        for (self.slots, 0..) |sl, i| {
            if (sl.support) return i;
        }
        return null;
    }
};

pub const Config = struct {
    version: u32 = 1,
    formations: [formation_count]OwnedFormation = undefined,

    pub fn initDefault() Config {
        var cfg = Config{};
        for (&cfg.formations, 0..) |*f, i| {
            f.* = .{};
            f.slot = @intCast(i + 1);
            if (i + 1 == smart_slot) {
                f.setName("智能编队");
            } else {
                var buf: [32]u8 = undefined;
                const title = std.fmt.bufPrint(&buf, "编队 {d}", .{i + 1}) catch "编队";
                f.setName(title);
            }
            // 默认助战位放第三格（先发右），与常见队伍确认布局一致。
            f.slots[2].support = true;
        }
        return cfg;
    }

    pub fn get(self: *Config, slot: u8) ?*OwnedFormation {
        if (slot < 1 or slot > formation_count) return null;
        return &self.formations[slot - 1];
    }
    pub fn getConst(self: *const Config, slot: u8) ?*const OwnedFormation {
        if (slot < 1 or slot > formation_count) return null;
        return &self.formations[slot - 1];
    }
};

pub fn configPathAlloc(io: std.Io, allocator: std.mem.Allocator) ![]u8 {
    return app_paths.dataPathAlloc(io, allocator, config_rel_name);
}

fn setFormationName(f: *OwnedFormation, raw: []const u8) void {
    if (raw.len > 0) f.setName(raw);
}

/// 从 JSON 文本解析配置到固定结构。只做格式校验；未知字段忽略。
pub fn parseConfig(allocator: std.mem.Allocator, raw: []const u8, out: *Config) !void {
    if (raw.len > (1 << 20)) return error.ConfigTooLarge;
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, raw, .{}) catch return error.InvalidJson;
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidJson;
    const root = parsed.value.object;

    var cfg = Config.initDefault();
    if (root.get("version")) |v| {
        if (v == .integer and v.integer > 0 and v.integer <= 1000) cfg.version = @intCast(v.integer);
    }
    var seen = [_]bool{ false, false, false, false, false, false, false, false, false, false };
    if (root.get("formations")) |arr| {
        if (arr != .array) return error.InvalidJson;
        for (arr.array.items) |item| {
            if (item != .object) return error.InvalidJson;
            const obj = item.object;
            const slot_v = obj.get("slot") orelse return error.MissingSlot;
            if (slot_v != .integer or slot_v.integer < 1 or slot_v.integer > formation_count) return error.InvalidSlot;
            const slot: u8 = @intCast(slot_v.integer);
            if (seen[slot - 1]) return error.DuplicateSlot;
            seen[slot - 1] = true;
            const f = &cfg.formations[slot - 1];
            f.* = .{};
            f.slot = slot;
            if (obj.get("name")) |nv| {
                if (nv == .string) setFormationName(f, nv.string);
            }
            if (obj.get("preset_id")) |pv| {
                if (pv == .string) {
                    try validatePresetId(pv.string);
                    f.setPresetId(pv.string);
                } else if (pv != .null) return error.InvalidPresetId;
            }
            if (obj.get("mystic_code_id")) |mv| {
                if (mv == .integer and mv.integer >= 0 and mv.integer <= 99999) {
                    f.mystic_code_id = @intCast(mv.integer);
                } else if (mv != .null) return error.InvalidMysticCodeId;
            }
            if (f.name_len == 0) {
                var buf: [32]u8 = undefined;
                const title = if (slot == smart_slot) "智能编队" else std.fmt.bufPrint(&buf, "编队 {d}", .{slot}) catch "编队";
                f.setName(title);
            }
            if (obj.get("slots")) |sv| {
                if (sv != .array) return error.InvalidJson;
                if (sv.array.items.len > slot_count) return error.TooManySlots;
                for (sv.array.items, 0..) |slot_item, idx| {
                    if (slot_item != .object) return error.InvalidJson;
                    const so = slot_item.object;
                    var sl = OwnedSlot{};
                    if (so.get("servant_id")) |idv| {
                        if (idv == .string) {
                            try validateId(idv.string);
                            sl.setServant(idv.string);
                        } else if (idv != .null) return error.InvalidId;
                    }
                    if (so.get("equip_id")) |idv| {
                        if (idv == .string) {
                            try validateId(idv.string);
                            sl.setEquip(idv.string);
                        } else if (idv != .null) return error.InvalidId;
                    }
                    if (so.get("support")) |supv| {
                        if (supv == .bool) sl.support = supv.bool;
                    }
                    f.slots[idx] = sl;
                }
            }
        }
    }
    try validateConfig(&cfg);
    out.* = cfg;
}

pub fn validateId(id: []const u8) !void {
    if (id.len > max_id_len) return error.InvalidId;
    for (id) |c| {
        if (!(c >= '0' and c <= '9')) return error.InvalidId;
    }
}

pub fn validatePresetId(id: []const u8) !void {
    if (id.len > max_preset_id_len) return error.InvalidPresetId;
    for (id) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '-' or c == '_';
        if (!ok) return error.InvalidPresetId;
    }
}

pub fn validateConfig(cfg: *const Config) !void {
    for (&cfg.formations) |*f| {
        var support_count: usize = 0;
        for (&f.slots, 0..) |*sl, i| {
            if (sl.support) {
                support_count += 1;
                continue;
            }
            if (sl.servant_len > 0) {
                for (f.slots[0..i]) |*prev| {
                    if (prev.support) continue;
                    if (prev.servant_len > 0 and std.mem.eql(u8, prev.servant(), sl.servant())) return error.DuplicateServant;
                }
            }
        }
        if (support_count > 1) return error.MultipleSupportSlots;
    }
}

pub const SupportSpec = struct {
    servant_id: i32 = 0,
    equip_id: [max_id_len]u8 = @splat(0),
    equip_len: u8 = 0,

    pub fn equip(self: *const SupportSpec) []const u8 {
        return self.equip_id[0..self.equip_len];
    }

    pub fn isEmpty(self: *const SupportSpec) bool {
        return self.servant_id <= 0 and self.equip_len == 0;
    }
};

fn parseTargetSlotId(cfg: *const Config, raw: []const u8) ?u8 {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len == 0) return null;
    if (std.fmt.parseInt(u8, t, 10)) |v| {
        if (v >= 1 and v <= smart_slot) return v;
        return null;
    } else |_| {}
    for (&cfg.formations) |*f| {
        if (f.nameSlice().len > 0 and std.mem.eql(u8, f.nameSlice(), t)) return f.slot;
    }
    return null;
}

/// 从指定编队槽位提取助战位期望的从者与礼装 ID；未指定时返回空 SupportSpec。
pub fn supportSpecForSlot(cfg: *const Config, slot: u8) SupportSpec {
    var out = SupportSpec{};
    const f = cfg.getConst(slot) orelse return out;
    const idx = f.supportIndex() orelse return out;
    const sl = &f.slots[idx];
    if (sl.servant_len > 0) {
        out.servant_id = std.fmt.parseInt(i32, sl.servant(), 10) catch 0;
    }
    if (sl.equip_len > 0) {
        @memcpy(out.equip_id[0..sl.equip_len], sl.equip());
        out.equip_len = sl.equip_len;
    }
    return out;
}

/// 按任务 formation_mode/formation_id 解析 formations.json 中的助战位指定。
pub fn resolveSupportSpecForOptions(
    allocator: std.mem.Allocator,
    io: std.Io,
    formation_mode: []const u8,
    formation_id: []const u8,
    path_override: ?[]const u8,
) SupportSpec {
    const mode = std.mem.trim(u8, formation_mode, " \t\r\n");
    if (mode.len == 0 or std.mem.eql(u8, mode, "builtin")) return .{};
    const cfg = loadConfig(allocator, io, path_override);
    if (std.mem.eql(u8, mode, "specified")) {
        const slot = parseTargetSlotId(&cfg, formation_id) orelse return .{};
        return supportSpecForSlot(&cfg, slot);
    }
    if (std.mem.eql(u8, mode, "smart") or std.mem.eql(u8, mode, "auto")) {
        const smart = supportSpecForSlot(&cfg, smart_slot);
        if (!smart.isEmpty()) return smart;
        if (parseTargetSlotId(&cfg, formation_id)) |slot| {
            return supportSpecForSlot(&cfg, slot);
        }
    }
    return .{};
}

pub fn loadConfig(allocator: std.mem.Allocator, io: std.Io, path_override: ?[]const u8) Config {
    var owned_path: ?[]u8 = null;
    defer if (owned_path) |p| allocator.free(p);
    const path = if (path_override) |p| p else blk: {
        owned_path = configPathAlloc(io, allocator) catch null;
        break :blk owned_path orelse config_rel_name;
    };
    const raw = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(1 << 20)) catch {
        return Config.initDefault();
    };
    defer allocator.free(raw);
    var cfg = Config.initDefault();
    parseConfig(allocator, raw, &cfg) catch |err| {
        // 损坏文件不静默丢弃：先尽力备份为 .corrupt，防止后续 saveConfig 覆盖原数据。
        if (std.fmt.allocPrint(allocator, "{s}.corrupt", .{path})) |bak_path| {
            defer allocator.free(bak_path);
            if (std.Io.Dir.cwd().createFile(io, bak_path, .{ .truncate = true })) |bak| {
                defer bak.close(io);
                bak.writeStreamingAll(io, raw) catch {};
            } else |_| {}
        } else |_| {}
        std.debug.print("[warn] 编队配置解析失败({s})，已备份为 {s}.corrupt 并回退默认值\n", .{ @errorName(err), path });
        return Config.initDefault();
    };
    return cfg;
}

pub fn writeConfigJson(allocator: std.mem.Allocator, cfg: *const Config) ![]u8 {
    var aw = std.Io.Writer.Allocating.init(allocator);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.print("{{\"version\":{d},\"formations\":[", .{cfg.version});
    for (&cfg.formations, 0..) |*f, fi| {
        if (fi > 0) try w.writeByte(',');
        try w.print("{{\"slot\":{d},\"name\":\"", .{f.slot});
        try api.writeJsonStringContent(w, f.nameSlice());
        try w.writeAll("\",\"preset_id\":\"");
        try api.writeJsonStringContent(w, f.presetIdSlice());
        try w.print("\",\"mystic_code_id\":{d},\"slots\":[", .{f.mystic_code_id});
        for (f.slots, 0..) |sl, si| {
            if (si > 0) try w.writeByte(',');
            try w.writeAll("{\"servant_id\":\"");
            try api.writeJsonStringContent(w, sl.servant());
            try w.writeAll("\",\"equip_id\":\"");
            try api.writeJsonStringContent(w, sl.equip());
            try w.print("\",\"support\":{s}}}", .{if (sl.support) "true" else "false"});
        }
        try w.writeAll("]}");
    }
    try w.writeAll("]}");
    return aw.toOwnedSlice();
}

pub fn saveConfig(allocator: std.mem.Allocator, io: std.Io, path_override: ?[]const u8, cfg: *const Config) !void {
    var owned_path: ?[]u8 = null;
    defer if (owned_path) |p| allocator.free(p);
    const path = if (path_override) |p| p else blk: {
        owned_path = configPathAlloc(io, allocator) catch null;
        break :blk owned_path orelse config_rel_name;
    };
    const bytes = try writeConfigJson(allocator, cfg);
    defer allocator.free(bytes);
    if (std.fs.path.dirname(path)) |dir_path| {
        std.Io.Dir.cwd().createDirPath(io, dir_path) catch {};
    }
    const tmp = try std.fmt.allocPrint(allocator, "{s}.tmp", .{path});
    defer allocator.free(tmp);
    var file = try std.Io.Dir.cwd().createFile(io, tmp, .{});
    file.writeStreamingAll(io, bytes) catch |err| {
        file.close(io);
        return err;
    };
    file.close(io);
    const cwd = std.Io.Dir.cwd();
    try cwd.rename(tmp, cwd, path, io);
}

pub fn saveConfigRaw(allocator: std.mem.Allocator, io: std.Io, path_override: ?[]const u8, raw: []const u8) !void {
    var cfg = Config.initDefault();
    try parseConfig(allocator, raw, &cfg);
    try saveConfig(allocator, io, path_override, &cfg);
}

// ------------------------------------------------------------ 库存

pub const Inventory = struct {
    allocator: std.mem.Allocator,
    servants_ready: bool = false,
    equips_ready: bool = false,
    servants_complete: bool = false,
    equips_complete: bool = false,
    servants_count: usize = 0,
    equips_count: usize = 0,
    servants: std.StringHashMap(void),
    equips: std.StringHashMap(void),

    pub fn init(allocator: std.mem.Allocator) Inventory {
        return .{
            .allocator = allocator,
            .servants = std.StringHashMap(void).init(allocator),
            .equips = std.StringHashMap(void).init(allocator),
        };
    }
    pub fn deinit(self: *Inventory) void {
        freeMapKeys(self.allocator, &self.servants);
        freeMapKeys(self.allocator, &self.equips);
        self.servants.deinit();
        self.equips.deinit();
    }
    pub fn hasServant(self: *const Inventory, id: []const u8) bool {
        return id.len == 0 or self.servants.contains(id);
    }
    pub fn hasEquip(self: *const Inventory, id: []const u8) bool {
        return id.len == 0 or self.equips.contains(id);
    }
};

fn freeMapKeys(allocator: std.mem.Allocator, map: *std.StringHashMap(void)) void {
    var it = map.keyIterator();
    while (it.next()) |k| allocator.free(k.*);
    map.clearRetainingCapacity();
}

fn loadInventoryFile(allocator: std.mem.Allocator, io: std.Io, name: []const u8, kind: []const u8, map: *std.StringHashMap(void), complete_out: *bool, count_out: *usize) bool {
    const path = app_paths.dataPathAlloc(io, allocator, name) catch return false;
    defer allocator.free(path);
    const raw = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(8 << 20)) catch return false;
    defer allocator.free(raw);
    var parsed = std.json.parseFromSlice(std.json.Value, allocator, raw, .{}) catch return false;
    defer parsed.deinit();
    if (parsed.value != .object) return false;
    const root = parsed.value.object;
    if (root.get("scan_complete")) |v| {
        if (v == .bool) complete_out.* = v.bool;
    }
    const key = if (std.mem.eql(u8, kind, "servants")) "servants" else "equips";
    const arr = root.get(key) orelse return false;
    if (arr != .array) return false;
    for (arr.array.items) |item| {
        if (item != .object) continue;
        const idv = item.object.get("id") orelse continue;
        if (idv != .string or idv.string.len == 0 or idv.string.len > max_id_len) continue;
        if (map.contains(idv.string)) continue;
        const dup = allocator.dupe(u8, idv.string) catch continue;
        map.put(dup, {}) catch {
            allocator.free(dup);
            continue;
        };
        count_out.* += 1;
    }
    return true;
}

pub fn loadInventory(allocator: std.mem.Allocator, io: std.Io) Inventory {
    var inv = Inventory.init(allocator);
    const s_ok = loadInventoryFile(allocator, io, inventory_servants_path, "servants", &inv.servants, &inv.servants_complete, &inv.servants_count);
    const e_ok = loadInventoryFile(allocator, io, inventory_equips_path, "equips", &inv.equips, &inv.equips_complete, &inv.equips_count);
    inv.servants_ready = s_ok and inv.servants_complete;
    inv.equips_ready = e_ok and inv.equips_complete;
    return inv;
}

// ------------------------------------------------------------ JSON 响应

fn writeInventoryStatus(w: *std.Io.Writer, inv: *const Inventory) !void {
    try w.print("{{\"servants_ready\":{s},\"equips_ready\":{s},\"servants_complete\":{s},\"equips_complete\":{s},\"servants_count\":{d},\"equips_count\":{d},\"servants_path\":\"", .{
        if (inv.servants_ready) "true" else "false",
        if (inv.equips_ready) "true" else "false",
        if (inv.servants_complete) "true" else "false",
        if (inv.equips_complete) "true" else "false",
        inv.servants_count,
        inv.equips_count,
    });
    try api.writeJsonStringContent(w, inventory_servants_path);
    try w.writeAll("\",\"equips_path\":\"");
    try api.writeJsonStringContent(w, inventory_equips_path);
    try w.writeAll("\"}");
}

/// GET /api/formations 响应体。
pub fn configResponseJson(allocator: std.mem.Allocator, io: std.Io, path_override: ?[]const u8) ![]u8 {
    const cfg = loadConfig(allocator, io, path_override);
    var inv = loadInventory(allocator, io);
    defer inv.deinit();
    const cfg_json = try writeConfigJson(allocator, &cfg);
    defer allocator.free(cfg_json);
    // cfg_json = {"version":...,"formations":[...]}；包成 {"ok":true,...,"inventory":{...}}
    var aw = std.Io.Writer.Allocating.init(allocator);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.writeAll("{\"ok\":true,");
    // cfg_json[1..] starts with "version"... keep its fields
    try w.writeAll(cfg_json[1 .. cfg_json.len - 1]);
    try w.writeAll(",\"inventory\":");
    try writeInventoryStatus(w, &inv);
    if (path_override) |p| {
        try w.writeAll(",\"path\":\"");
        try api.writeJsonStringContent(w, p);
        try w.writeAll("\"");
    }
    try w.writeAll("}\n");
    return aw.toOwnedSlice();
}

pub fn firstImageStem(images_raw: []const u8) []const u8 {
    var it = std.mem.splitScalar(u8, images_raw, ',');
    return it.next() orelse "";
}

/// GET /api/catalog/servants。
pub fn servantsCatalogJson(allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    var inv = loadInventory(allocator, io);
    defer inv.deinit();
    const rows = tables.getServantList();
    if (rows.len == 0) return allocator.dupe(u8, "[]\n");
    var aw = try std.Io.Writer.Allocating.initCapacity(allocator, rows.len * 140);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.writeByte('[');
    for (rows, 0..) |*row, i| {
        if (i > 0) try w.writeByte(',');
        try w.writeAll("{\"id\":\"");
        try api.writeJsonStringContent(w, row.id);
        try w.writeAll("\",\"name\":\"");
        try api.writeJsonStringContent(w, row.name);
        try w.writeAll("\",\"class\":\"");
        try api.writeJsonStringContent(w, row.class);
        try w.print("\",\"rarity\":{d},\"collection_no\":{d},\"image\":\"", .{ row.rarity, row.collection_no });
        try api.writeJsonStringContent(w, firstImageStem(row.images_raw));
        try w.print("\",\"owned\":{s}}}", .{if (inv.servants.contains(row.id)) "true" else "false"});
    }
    try w.writeAll("]\n");
    return aw.toOwnedSlice();
}

/// GET /api/catalog/equips。
pub fn equipsCatalogJson(allocator: std.mem.Allocator, io: std.Io) ![]u8 {
    var inv = loadInventory(allocator, io);
    defer inv.deinit();
    const rows = tables.getEquipList();
    if (rows.len == 0) return allocator.dupe(u8, "[]\n");
    var aw = try std.Io.Writer.Allocating.initCapacity(allocator, rows.len * 140);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.writeByte('[');
    for (rows, 0..) |*row, i| {
        if (i > 0) try w.writeByte(',');
        try w.writeAll("{\"id\":\"");
        try api.writeJsonStringContent(w, row.id);
        try w.writeAll("\",\"name\":\"");
        try api.writeJsonStringContent(w, row.name);
        try w.print("\",\"rarity\":{d},\"collection_no\":{d},\"filter_tag\":\"", .{ row.rarity, row.collection_no });
        try api.writeJsonStringContent(w, row.filter_tag);
        try w.writeAll("\",\"image\":\"");
        try api.writeJsonStringContent(w, firstImageStem(row.images_raw));
        try w.print("\",\"owned\":{s}}}", .{if (inv.equips.contains(row.id)) "true" else "false"});
    }
    try w.writeAll("]\n");
    return aw.toOwnedSlice();
}

/// 从者/礼装模板名（供缩略图接口回溯）。servant -> servant_face_cn/<img>；equip -> equipfaces_cn/<img>。
pub fn templateNameForCatalogId(allocator: std.mem.Allocator, kind: []const u8, id: []const u8) ?[]u8 {
    if (std.mem.eql(u8, kind, "servant")) {
        const row = tables.lookupServantListById(id) orelse return null;
        return std.fmt.allocPrint(allocator, "servant_face_cn/{s}", .{firstImageStem(row.images_raw)}) catch null;
    }
    if (std.mem.eql(u8, kind, "equip")) {
        const row = tables.lookupEquipListById(id) orelse return null;
        return std.fmt.allocPrint(allocator, "equipfaces_cn/{s}", .{firstImageStem(row.images_raw)}) catch null;
    }
    return null;
}

/// 从者立绘卡图本地资源：game 包内 cards/<id>.jpg（templates 目录同级；games/fgo/tools/download_cards.mjs 下载到 assets/cards-src 后由 convert_cards.ps1 转 JPG）。
/// id 必须在图鉴表中（防路径穿越）；文件缺失返回 error.FileNotFound，端点回 404 由前端回落脸图。
pub fn servantCardBytes(allocator: std.mem.Allocator, io: std.Io, templates_dir: []const u8, id: []const u8) ![]u8 {
    if (tables.lookupServantListById(id) == null) return error.FileNotFound;
    const path = try std.fmt.allocPrint(allocator, "{s}/../cards/{s}.jpg", .{ templates_dir, id });
    defer allocator.free(path);
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(4 << 20));
}

test "默认编队与 JSON 往返" {
    const testing = std.testing;
    const alloc = testing.allocator;
    var cfg = Config.initDefault();
    try validateConfig(&cfg);
    const json = try writeConfigJson(alloc, &cfg);
    defer alloc.free(json);
    var parsed = Config.initDefault();
    try parseConfig(alloc, json, &parsed);
    try testing.expectEqual(@as(u8, 1), parsed.formations[0].slot);
    try testing.expectEqualStrings("智能编队", parsed.formations[9].nameSlice());
    try testing.expect(parsed.formations[0].slots[2].support);
}

test "loadConfig 损坏配置会备份为 .corrupt" {
    const testing = std.testing;
    const alloc = testing.allocator;
    const io = testing.io;
    const p = "logs/formations-corrupt-test.json";
    const bak = "logs/formations-corrupt-test.json.corrupt";
    std.Io.Dir.cwd().createDirPath(io, "logs") catch {};
    defer {
        std.Io.Dir.cwd().deleteFile(io, p) catch {};
        std.Io.Dir.cwd().deleteFile(io, bak) catch {};
    }
    const f = try std.Io.Dir.cwd().createFile(io, p, .{ .truncate = true });
    try f.writeStreamingAll(io, "{broken json");
    f.close(io);

    const cfg = loadConfig(alloc, io, p);
    try testing.expectEqual(@as(u8, 1), cfg.formations[0].slot);
    const saved = try std.Io.Dir.cwd().readFileAlloc(io, bak, alloc, .limited(1024));
    defer alloc.free(saved);
    try testing.expectEqualStrings("{broken json", saved);
}

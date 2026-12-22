//! 编队配置存储与目录/库存辅助。
//!
//! 数据模型对应游戏编队：10 个栏位（1..9 用户指定编队，10 预留智能/自动编队），
//! 每栏 6 个卡位（先发 3 + 支援 3），其中 1 个为助战位（support=true，可保存期望的
//! 助战从者/礼装 ID 并在选助战阶段匹配；留空则自动择优），其余为己方从者及其礼装。
//!
//! 配置文件：<安装目录>\formations.json（由 framework/app_paths 解析，旧目录经清单 legacyDataDirs 迁移）。
//! 固定长度内部表示避免运行期切片生命周期问题；JSON 读写仅用临时 arena。

const std = @import("std");
const api = @import("neo_fgo").api;
const app_paths = @import("neo_fgo").app_paths;
const asset_pack = @import("asset_pack.zig");
const equip_packs = @import("equip_packs.zig");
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
pub fn servantsCatalogJson(allocator: std.mem.Allocator, io: std.Io, templates_dir: []const u8) ![]u8 {
    var inv = loadInventory(allocator, io);
    defer inv.deinit();
    const rows = tables.getServantList();
    if (rows.len == 0) return allocator.dupe(u8, "[]\n");
    var aw = try std.Io.Writer.Allocating.initCapacity(allocator, rows.len * 220);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.writeByte('[');
    var key_buf: [128]u8 = undefined;
    var default_stem_buf: [64]u8 = undefined;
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
        try w.print("\",\"owned\":{s},\"cards\":[", .{if (inv.servants.contains(row.id)) "true" else "false"});
        var named_count: usize = 0;
        if (templates_dir.len > 0) {
            const default_stem = std.fmt.bufPrint(&default_stem_buf, "f_{s}0", .{row.id}) catch "";
            var emitted: usize = 0;
            var it = std.mem.splitScalar(u8, row.images_raw, ',');
            while (it.next()) |stem| {
                if (stem.len == 0) continue;
                const in_extra = if (std.fmt.bufPrint(&key_buf, "card/{s}", .{stem})) |k|
                    asset_pack.hasKey(io, templates_dir, .servant_cards_extra, k)
                else |_|
                    false;
                const in_base = if (!in_extra and default_stem.len > 0 and std.mem.eql(u8, stem, default_stem))
                    (if (std.fmt.bufPrint(&key_buf, "servant_card/{s}", .{row.id})) |k|
                        asset_pack.hasKey(io, templates_dir, .catalog_images, k)
                    else |_|
                        false)
                else
                    false;
                if (!in_extra and !in_base) continue;
                if (emitted > 0) try w.writeByte(',');
                try w.writeByte('"');
                try api.writeJsonStringContent(w, stem);
                try w.writeByte('"');
                emitted += 1;
                if (tables.lookupCostumeByStem(stem) != null) named_count += 1;
            }
        }
        try w.writeByte(']');
        if (named_count > 0) {
            try w.writeAll(",\"costume_names\":{");
            var emitted_names: usize = 0;
            var it2 = std.mem.splitScalar(u8, row.images_raw, ',');
            while (it2.next()) |stem| {
                if (stem.len == 0) continue;
                const cos = tables.lookupCostumeByStem(stem) orelse continue;
                const in_extra = if (std.fmt.bufPrint(&key_buf, "card/{s}", .{stem})) |k|
                    asset_pack.hasKey(io, templates_dir, .servant_cards_extra, k)
                else |_|
                    false;
                if (!in_extra) continue;
                if (emitted_names > 0) try w.writeByte(',');
                try w.writeByte('"');
                try api.writeJsonStringContent(w, stem);
                try w.writeAll("\":\"");
                try api.writeJsonStringContent(w, cos.short_name);
                try w.writeByte('"');
                emitted_names += 1;
            }
            try w.writeByte('}');
        }
        try w.writeByte('}');
    }
    try w.writeAll("]\n");
    return aw.toOwnedSlice();
}

/// GET /api/catalog/equips（include_extra=true 时合并已安装礼装卡面扩展包的 __meta__，覆盖全量 CN 3/4/5★）。
pub fn equipsCatalogJson(allocator: std.mem.Allocator, io: std.Io, templates_dir: []const u8, include_extra: bool) ![]u8 {
    var inv = loadInventory(allocator, io);
    defer inv.deinit();
    const rows = tables.getEquipList();

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const aa = arena.allocator();

    const Entry = struct {
        id: []const u8,
        name: []const u8,
        rarity: i32,
        collection_no: i32,
        filter_tag: []const u8,
        image: []const u8,
        owned: bool,
        has_card: bool,
    };

    var map = std.StringHashMap(Entry).init(aa);
    for (rows) |*row| {
        const rar_u8: u8 = if (row.rarity >= 0 and row.rarity <= 255) @intCast(row.rarity) else 0;
        const has_card = if (templates_dir.len > 0)
            equip_packs.hasEquipCard(io, templates_dir, row.id, rar_u8)
        else
            false;
        try map.put(row.id, .{
            .id = row.id,
            .name = row.name,
            .rarity = row.rarity,
            .collection_no = row.collection_no,
            .filter_tag = row.filter_tag,
            .image = firstImageStem(row.images_raw),
            .owned = inv.equips.contains(row.id),
            .has_card = has_card,
        });
    }

    if (include_extra and templates_dir.len > 0) {
        var key_buf: [128]u8 = undefined;
        for (equip_packs.specs) |spec| {
            const meta_bytes = equip_packs.loadPackMetaOwned(aa, io, templates_dir, spec.id) orelse continue;
            const parsed = std.json.parseFromSlice(std.json.Value, aa, meta_bytes, .{}) catch continue;
            if (parsed.value != .array) continue;
            for (parsed.value.array.items) |item| {
                if (item != .object) continue;
                const obj = item.object;
                const id_v = obj.get("id") orelse continue;
                if (id_v != .string or id_v.string.len == 0) continue;
                const id = id_v.string;
                const rarity: i32 = if (obj.get("rarity")) |rv| switch (rv) {
                    .integer => |n| @intCast(n),
                    else => spec.rarity,
                } else spec.rarity;
                const no: i32 = if (obj.get("no")) |nv| switch (nv) {
                    .integer => |n| @intCast(n),
                    else => 0,
                } else 0;
                const name: []const u8 = if (obj.get("name")) |nm| switch (nm) {
                    .string => |s| s,
                    else => id,
                } else id;
                const tag: []const u8 = if (obj.get("tag")) |tv| switch (tv) {
                    .string => |s| if (s.len > 0) s else "-",
                    else => "-",
                } else "-";

                if (map.getPtr(id)) |existing| {
                    existing.has_card = true;
                    if (existing.collection_no == 0 and no > 0) existing.collection_no = no;
                } else {
                    const icon_exists = if (std.fmt.bufPrint(&key_buf, "equip/{s}", .{id})) |k|
                        asset_pack.hasKey(io, templates_dir, .catalog_images, k)
                    else |_|
                        false;
                    try map.put(id, .{
                        .id = id,
                        .name = name,
                        .rarity = rarity,
                        .collection_no = no,
                        .filter_tag = tag,
                        .image = if (icon_exists) id else "",
                        .owned = inv.equips.contains(id),
                        .has_card = true,
                    });
                }
            }
        }
    }

    var list: std.ArrayList(Entry) = .empty;
    var it = map.valueIterator();
    while (it.next()) |e| try list.append(aa, e.*);
    if (list.items.len == 0) return allocator.dupe(u8, "[]\n");

    if (include_extra) {
        std.mem.sort(Entry, list.items, {}, struct {
            fn less(_: void, a: Entry, b: Entry) bool {
                if (a.rarity != b.rarity) return a.rarity > b.rarity;
                if (a.collection_no != b.collection_no) return a.collection_no > b.collection_no;
                return std.mem.order(u8, a.id, b.id) == .gt;
            }
        }.less);
    }

    var aw = try std.Io.Writer.Allocating.initCapacity(allocator, list.items.len * 160);
    errdefer aw.deinit();
    const w = &aw.writer;
    try w.writeByte('[');
    for (list.items, 0..) |e, i| {
        if (i > 0) try w.writeByte(',');
        try w.writeAll("{\"id\":\"");
        try api.writeJsonStringContent(w, e.id);
        try w.writeAll("\",\"name\":\"");
        try api.writeJsonStringContent(w, e.name);
        try w.print("\",\"rarity\":{d},\"collection_no\":{d},\"filter_tag\":\"", .{ e.rarity, e.collection_no });
        try api.writeJsonStringContent(w, e.filter_tag);
        try w.writeAll("\",\"image\":\"");
        try api.writeJsonStringContent(w, e.image);
        try w.print("\",\"owned\":{s},\"has_card\":{s}}}", .{
            if (e.owned) "true" else "false",
            if (e.has_card) "true" else "false",
        });
    }
    try w.writeAll("]\n");
    return aw.toOwnedSlice();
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

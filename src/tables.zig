//! 生成表（TSV 数据文件 + `@embedFile`，启动时解析 —— 见 PLAN.md 定版决策）。
//!
//! 当前只有 servantdata（FGO-py 元数据 servantData 的格式转换产物，
//! 由 `dev/gen_servantdata.ps1` 生成 `tables/servantdata.tsv`）：
//! 每行一个从者——id、职阶(class)、原始字段 x2..x4、宝具字段 np0/np1、
//! 三个技能的 (类型, 参数)。Turn 的技能分派只用 class 与技能二元组。
//! places/servantlist 等表在后续切片按同法生成（见 tables/README.md）。

const std = @import("std");

// 经 build.zig 的 addAnonymousImport("servantdata_tsv") 引入（tables/ 在 src/ 包外）。
const servantdata_tsv = @embedFile("servantdata_tsv");

pub const ServantRow = struct {
    id: i32,
    class: i32,
    /// 宝具原始二元组（源 (e,f)；语义随 Turn 评分需要再收敛）。
    np: [2]i32,
    /// 三个技能的 (类型, 参数)（源 servantData 第 6 元组）。
    skills: [3][2]i32,
};

/// 解析内嵌 servantdata.tsv（首行表头跳过）。返回值归调用方释放。
pub fn loadServantData(allocator: std.mem.Allocator) ![]ServantRow {
    var rows: std.ArrayList(ServantRow) = .empty;
    errdefer rows.deinit(allocator);
    var lines = std.mem.splitScalar(u8, servantdata_tsv, '\n');
    _ = lines.next(); // 表头
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, "\r");
        if (trimmed.len == 0) continue;
        var cols: [13]i32 = undefined;
        var col_count: usize = 0;
        var fields = std.mem.splitScalar(u8, trimmed, '\t');
        while (fields.next()) |f| {
            if (col_count >= cols.len) break;
            cols[col_count] = std.fmt.parseInt(i32, f, 10) catch return error.InvalidData;
            col_count += 1;
        }
        if (col_count != 13) return error.InvalidData;
        try rows.append(allocator, .{
            .id = cols[0],
            .class = cols[1],
            .np = .{ cols[5], cols[6] },
            .skills = .{
                .{ cols[7], cols[8] },
                .{ cols[9], cols[10] },
                .{ cols[11], cols[12] },
            },
        });
    }
    return rows.toOwnedSlice(allocator);
}

/// 按 id 查行（线性扫描；表仅数百行，调用频率低，可接受）。
pub fn findServant(rows: []const ServantRow, id: i32) ?*const ServantRow {
    for (rows) |*r| {
        if (r.id == id) return r;
    }
    return null;
}

/// 把某职阶的全部从者 id 写入 out（返回写入条数，供头像身份识别缩小候选集）。
pub fn classServantIds(rows: []const ServantRow, class: i32, out: []i32) usize {
    var n: usize = 0;
    for (rows) |r| {
        if (r.class == class and n < out.len) {
            out[n] = r.id;
            n += 1;
        }
    }
    return n;
}

test "servantdata 解析与查找" {
    const alloc = std.testing.allocator;
    const rows = try loadServantData(alloc);
    defer alloc.free(rows);
    try std.testing.expect(rows.len > 400);
    const s1 = findServant(rows, 1).?;
    try std.testing.expectEqual(@as(i32, 0), s1.class);
    try std.testing.expectEqual([_]i32{ 8, 5 }, s1.skills[2]);
    const s2 = findServant(rows, 2).?;
    try std.testing.expectEqual([_]i32{ 2, 5 }, s2.skills[0]);
    try std.testing.expectEqual([_]i32{ 3, 5 }, s2.skills[1]);
    try std.testing.expect(findServant(rows, -999) == null);
    var buf: [600]i32 = undefined;
    const n = classServantIds(rows, 1, &buf);
    try std.testing.expect(n > 10);
}

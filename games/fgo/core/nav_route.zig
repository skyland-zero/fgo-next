//! 选关导航纯决策层（2026-12-13）：章节列表逐屏搜索 + 地图相机平移。
//!
//! 设计来源：达芬奇工房（MIT，只读参考）`cn_chapter/routing.rs` 的
//! `ChapterRoute`/`PanPlanner` 纪律（有界滚动、重复状态判定、停驻重试、
//! fail-closed），以及 FGO-py `fgoReishift` 的相机坐标平移公式。
//! 本文件零 Context 依赖，便于表驱动测试；IO 都在 `navigate.zig`。

const std = @import("std");

pub const ScreenPoint = struct {
    x: f64,
    y: f64,
};

/// FGO-py `Map.poly`（1280×720 屏幕坐标，避开左下御主栏与右下菜单）。
const map_poly = [_]ScreenPoint{
    .{ .x = 230, .y = 40 },
    .{ .x = 230, .y = 200 },
    .{ .x = 40, .y = 200 },
    .{ .x = 40, .y = 450 },
    .{ .x = 150, .y = 450 },
    .{ .x = 220, .y = 520 },
    .{ .x = 630, .y = 520 },
    .{ .x = 630, .y = 680 },
    .{ .x = 980, .y = 680 },
    .{ .x = 980, .y = 570 },
    .{ .x = 1240, .y = 570 },
    .{ .x = 1240, .y = 40 },
};

/// 射线法（与 FGO-py `pointPolygonTest` 的边界语义在整数网格上足够接近）。
pub fn inMapPolygon(p: ScreenPoint) bool {
    var inside = false;
    var j: usize = map_poly.len - 1;
    var i: usize = 0;
    while (i < map_poly.len) : (i += 1) {
        const pi = map_poly[i];
        const pj = map_poly[j];
        if ((pi.y > p.y) != (pj.y > p.y)) {
            const x_cross = (pj.x - pi.x) * (p.y - pi.y) / (pj.y - pi.y) + pi.x;
            if (p.x < x_cross) inside = !inside;
        }
        j = i;
    }
    return inside;
}

pub const ListAction = union(enum) {
    /// 模板命中：点击命中中心（由调用方转换为归一化坐标）。
    tap,
    scroll_down,
    wait,
    /// 已扫到底/连续两屏不变，仍未见目标。
    exhausted,
    /// 画面读不清（OCR/模板都无有效信号）。
    uncertain,
};

/// 章节列表搜索：每次喂入“目标入口模板是否命中”和“当前屏 OCR 签名”。
/// 调用方负责先把列表滚回顶部；本状态机只向下扫。
pub const ListSearch = struct {
    last_sig: ?u64 = null,
    repeats: u8 = 0,
    empty_frames: u8 = 0,
    scrolls: u8 = 0,

    pub const max_scrolls: u8 = 24;

    pub fn next(self: *ListSearch, found: bool, sig: ?u64) ListAction {
        if (found) return .tap;
        if (sig == null) {
            self.empty_frames += 1;
            if (self.empty_frames >= 4) return .uncertain;
            return .wait;
        }
        self.empty_frames = 0;
        if (self.last_sig != null and self.last_sig.? == sig.?) {
            self.repeats += 1;
            if (self.repeats >= 2) return .exhausted;
        } else {
            self.last_sig = sig;
            self.repeats = 0;
        }
        if (self.scrolls >= max_scrolls) return .exhausted;
        self.scrolls += 1;
        return .scroll_down;
    }
};

pub const Drag = struct {
    from: ScreenPoint,
    to: ScreenPoint,
    boosted: bool = false,
};

pub const PanAction = union(enum) {
    /// 目标点已进入可点击多边形：点击该屏幕点。
    tap: ScreenPoint,
    drag: Drag,
    /// 相机定位失败/画面不稳，调用方重试。
    wait,
    /// 达到平移上限或停驻重试仍无进展；调用方 fail-closed 停机。
    failed,
};

/// 地图相机平移：`cam`/`target` 都是 atlas 像素坐标。
/// 公式逐字平移 FGO-py `Map.__call__`（`v * min(590/|vx|, 310/|vy|, .5)`）。
pub const PanPlanner = struct {
    max_pans: u32,
    pans: u32 = 0,
    last_cam: ?ScreenPoint = null,
    last_drag: ?Drag = null,
    boosted: bool = false,

    pub fn init(atlas_w: u32, atlas_h: u32) PanPlanner {
        const max_dim: u32 = @max(atlas_w, atlas_h);
        var max_pans: u32 = 16;
        if (max_dim > 0) {
            max_pans = @min(@max(max_dim / 110, 16), 30);
        }
        return .{ .max_pans = max_pans };
    }

    fn computeDrag(cam: ScreenPoint, target: ScreenPoint) Drag {
        var vx = target.x - cam.x;
        var vy = target.y - cam.y;
        var scale: f64 = 0.5;
        if (vx != 0) scale = @min(scale, 590.0 / @abs(vx));
        if (vy != 0) scale = @min(scale, 310.0 / @abs(vy));
        vx *= scale;
        vy *= scale;
        return .{
            .from = .{ .x = 640.0 + vx, .y = 360.0 + vy },
            .to = .{ .x = 640.0 - vx, .y = 360.0 - vy },
        };
    }

    fn boost(drag: Drag) Drag {
        // from-to = 2v；boost 后 v' = 1.35v，故半程 = (from-to) * 0.675。
        const dcx = (drag.from.x - drag.to.x) * 0.675;
        const dcy = (drag.from.y - drag.to.y) * 0.675;
        const half_x = std.math.clamp(dcx, -0.30 * 1280.0, 0.30 * 1280.0);
        const half_y = std.math.clamp(dcy, -0.34 * 720.0, 0.34 * 720.0);
        return .{
            .from = .{ .x = 640.0 + half_x, .y = 360.0 + half_y },
            .to = .{ .x = 640.0 - half_x, .y = 360.0 - half_y },
            .boosted = true,
        };
    }

    pub fn next(self: *PanPlanner, cam: ScreenPoint, target: ScreenPoint) PanAction {
        const screen = ScreenPoint{
            .x = 640.0 + (target.x - cam.x),
            .y = 360.0 + (target.y - cam.y),
        };
        if (inMapPolygon(screen)) return .{ .tap = screen };

        // 上一次拖动后相机几乎没动：先做一次 1.35x 定向重试，再失败。
        if (self.last_cam) |prev| {
            const moved = @sqrt(
                (cam.x - prev.x) * (cam.x - prev.x) +
                    (cam.y - prev.y) * (cam.y - prev.y),
            );
            if (moved < 4.0) {
                if (!self.boosted) {
                    self.boosted = true;
                    self.pans += 1;
                    const drag = boost(self.last_drag orelse computeDrag(cam, target));
                    self.last_drag = drag;
                    self.last_cam = cam;
                    return .{ .drag = drag };
                }
                return .failed;
            }
        }
        self.boosted = false;
        if (self.pans >= self.max_pans) return .failed;

        self.pans += 1;
        const drag = computeDrag(cam, target);
        self.last_drag = drag;
        self.last_cam = cam;
        return .{ .drag = drag };
    }
};

test "地图多边形避开左右下角 HUD" {
    try std.testing.expect(inMapPolygon(.{ .x = 640, .y = 360 }));
    try std.testing.expect(!inMapPolygon(.{ .x = 100, .y = 650 })); // 左下御主栏
    try std.testing.expect(!inMapPolygon(.{ .x = 1200, .y = 650 })); // 右下菜单
}

test "平移到目标进入可点区域" {
    var planner = PanPlanner.init(2048, 2048);
    const action = planner.next(.{ .x = 100, .y = 100 }, .{ .x = 1000, .y = 1000 });
    switch (action) {
        .drag => |d| {
            try std.testing.expect(d.from.y > d.to.y);
            try std.testing.expect(d.from.x > d.to.x);
        },
        else => return error.TestExpectedDrag,
    }
}

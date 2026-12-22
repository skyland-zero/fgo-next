//! Shared Fluent 2 Light styling helpers for NEO · FGO native Win32 tools
//! (installer and updater). Colors match `ui/nsh.json` light theme tokens.

const std = @import("std");
const win = @import("win32.zig");

pub const IDI_APP_ICON: usize = 1;

// GDI COLORREF (0x00BBGGRR)
pub const col_bg: u32 = 0x00F9F6F4; // #F4F6F9
pub const col_card: u32 = 0x00FFFFFF; // #FFFFFF
pub const col_fg: u32 = 0x0028231F; // #1F2328
pub const col_muted: u32 = 0x006A6057; // #57606A
pub const col_subtle: u32 = 0x0081776E; // #6E7781
pub const col_primary: u32 = 0x00C06700; // #0067C0
pub const col_primary_text: u32 = 0x00FFFFFF;
pub const col_disabled_text: u32 = 0x00B2A49A; // #9AA4B2
pub const col_border: u32 = 0x00EEE8E5; // #E5E8EE

// GDI+ ARGB (0xAARRGGBB)
pub const argb_bg: u32 = 0xFFF4F6F9;
pub const argb_card: u32 = 0xFFFFFFFF;
pub const argb_border: u32 = 0xFFE5E8EE;
pub const argb_input_border: u32 = 0xFFDCE1E8;
pub const argb_input_focus: u32 = 0xFF0067C0;
pub const argb_primary: u32 = 0xFF0067C0;
pub const argb_primary_hover: u32 = 0xFF005A9E;
pub const argb_primary_press: u32 = 0xFF004E8C;
pub const argb_primary_disabled: u32 = 0xFFA5CBEB;
pub const argb_secondary_hover: u32 = 0xFFF1F4F8;
pub const argb_secondary_press: u32 = 0xFFE6EBF1;
pub const argb_accent_bg: u32 = 0xFFEBF3FC;
pub const argb_accent_fg: u32 = 0x009E5A00; // COLORREF #005A9E
pub const argb_track: u32 = 0xFFE2E8F0;
pub const argb_ok: u32 = 0xFF15803D;
pub const argb_err: u32 = 0xFFC42B1C;
pub const argb_check_border: u32 = 0xFF8B949E;
pub const argb_check_hover: u32 = 0xFF0067C0;

pub const font_family = std.unicode.utf8ToUtf16LeStringLiteral("Microsoft YaHei UI");

var gdip_token: usize = 0;

pub fn initDpiAndGdiplus() void {
    // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = (HANDLE)(-4)
    _ = win.SetProcessDpiAwarenessContext(@ptrFromInt(@as(usize, @bitCast(@as(isize, -4)))));
    if (gdip_token == 0) {
        var input = win.GdiplusStartupInput{};
        _ = win.GdiplusStartup(&gdip_token, &input, null);
    }
}

pub fn systemDpi() u32 {
    const d = win.GetDpiForSystem();
    return if (d > 0) d else 96;
}

pub fn windowDpi(hwnd: ?win.HWND) u32 {
    if (hwnd) |h| {
        const d = win.GetDpiForWindow(h);
        if (d > 0) return d;
    }
    return systemDpi();
}

pub fn px(logical: i32, dpi: u32) i32 {
    return @intCast(@divTrunc(@as(i64, logical) * @as(i64, dpi) + 48, 96));
}

pub fn pxf(logical: f32, dpi: u32) f32 {
    return logical * @as(f32, @floatFromInt(dpi)) / 96.0;
}

pub fn makeFont(logical_px: i32, dpi: u32, weight: i32) ?win.HFONT {
    return win.CreateFontW(
        -px(logical_px, dpi),
        0,
        0,
        0,
        weight,
        0,
        0,
        0,
        win.DEFAULT_CHARSET,
        0,
        0,
        win.CLEARTYPE_QUALITY,
        0,
        font_family,
    );
}

pub fn applyWin11Chrome(hwnd: ?win.HWND) void {
    if (hwnd == null) return;
    var corner: u32 = win.DWMWCP_ROUND;
    _ = win.DwmSetWindowAttribute(hwnd, win.DWMWA_WINDOW_CORNER_PREFERENCE, &corner, @sizeOf(u32));
    var caption_col: u32 = col_bg;
    _ = win.DwmSetWindowAttribute(hwnd, win.DWMWA_CAPTION_COLOR, &caption_col, @sizeOf(u32));
    var text_col: u32 = col_fg;
    _ = win.DwmSetWindowAttribute(hwnd, win.DWMWA_TEXT_COLOR, &text_col, @sizeOf(u32));
}

pub fn setWindowIcons(hwnd: ?win.HWND, hinst: ?win.HINSTANCE, dpi: u32) void {
    if (hwnd == null) return;
    const sm_sz = px(16, dpi);
    const big_sz = px(48, dpi);
    if (win.LoadImageW(hinst, @ptrFromInt(IDI_APP_ICON), win.IMAGE_ICON, sm_sz, sm_sz, win.LR_DEFAULTCOLOR)) |sm| {
        _ = win.SendMessageW(hwnd, win.WM_SETICON, win.ICON_SMALL, @bitCast(@intFromPtr(sm)));
    }
    if (win.LoadImageW(hinst, @ptrFromInt(IDI_APP_ICON), win.IMAGE_ICON, big_sz, big_sz, win.LR_DEFAULTCOLOR)) |big| {
        _ = win.SendMessageW(hwnd, win.WM_SETICON, win.ICON_BIG, @bitCast(@intFromPtr(big)));
    }
}

pub fn loadAppIcon(hinst: ?win.HINSTANCE, size_px: i32) ?win.HICON {
    const h = win.LoadImageW(hinst, @ptrFromInt(IDI_APP_ICON), win.IMAGE_ICON, size_px, size_px, win.LR_DEFAULTCOLOR) orelse return null;
    return @ptrCast(h);
}

/// Centers a top-level window on the work area of the monitor containing the cursor.
pub fn centerWindow(hwnd: ?win.HWND, client_w: i32, client_h: i32, style: u32, ex_style: u32, dpi: u32) void {
    if (hwnd == null) return;
    var wr = win.RECT{ .left = 0, .top = 0, .right = client_w, .bottom = client_h };
    _ = win.AdjustWindowRectExForDpi(&wr, style, 0, ex_style, dpi);
    const ww = wr.right - wr.left;
    const wh = wr.bottom - wr.top;

    var pt = win.POINT{ .x = 0, .y = 0 };
    _ = win.GetCursorPos(&pt);
    var work = win.RECT{ .left = 0, .top = 0, .right = 1280, .bottom = 720 };
    if (win.MonitorFromPoint(pt, win.MONITOR_DEFAULTTONEAREST)) |mon| {
        var mi = win.MONITORINFO{
            .cbSize = @sizeOf(win.MONITORINFO),
            .rcMonitor = work,
            .rcWork = work,
            .dwFlags = 0,
        };
        if (win.GetMonitorInfoW(mon, &mi) != 0) work = mi.rcWork;
    }
    const x = work.left + @divTrunc((work.right - work.left) - ww, 2);
    const y = work.top + @divTrunc((work.bottom - work.top) - wh, 2);
    _ = win.SetWindowPos(hwnd, null, x, y, ww, wh, win.SWP_NOZORDER | win.SWP_NOACTIVATE);
}

pub const Graphics = struct {
    ptr: *anyopaque,

    pub fn fromHdc(hdc: ?win.HDC) ?Graphics {
        var g: ?*anyopaque = null;
        if (win.GdipCreateFromHDC(hdc, &g) != 0 or g == null) return null;
        // SmoothingModeAntiAlias = 4
        _ = win.GdipSetSmoothingMode(g, 4);
        return .{ .ptr = g.? };
    }

    pub fn deinit(self: Graphics) void {
        _ = win.GdipDeleteGraphics(self.ptr);
    }

    fn makeRoundPath(x: f32, y: f32, w: f32, h: f32, radius: f32) ?*anyopaque {
        if (w <= 0 or h <= 0) return null;
        const r = @min(radius, @min(w, h) * 0.5);
        const d = r * 2.0;
        var path: ?*anyopaque = null;
        if (win.GdipCreatePath(0, &path) != 0 or path == null) return null;
        if (d <= 0.1) {
            _ = win.GdipAddPathArc(path, x, y, 0.1, 0.1, 180, 90);
            _ = win.GdipAddPathArc(path, x + w - 0.1, y, 0.1, 0.1, 270, 90);
            _ = win.GdipAddPathArc(path, x + w - 0.1, y + h - 0.1, 0.1, 0.1, 0, 90);
            _ = win.GdipAddPathArc(path, x, y + h - 0.1, 0.1, 0.1, 90, 90);
        } else {
            _ = win.GdipAddPathArc(path, x, y, d, d, 180, 90);
            _ = win.GdipAddPathArc(path, x + w - d, y, d, d, 270, 90);
            _ = win.GdipAddPathArc(path, x + w - d, y + h - d, d, d, 0, 90);
            _ = win.GdipAddPathArc(path, x, y + h - d, d, d, 90, 90);
        }
        _ = win.GdipClosePathFigure(path);
        return path;
    }

    pub fn fillRoundRect(self: Graphics, x: f32, y: f32, w: f32, h: f32, radius: f32, argb: u32) void {
        const path = makeRoundPath(x, y, w, h, radius) orelse return;
        defer _ = win.GdipDeletePath(path);
        var brush: ?*anyopaque = null;
        if (win.GdipCreateSolidFill(argb, &brush) != 0 or brush == null) return;
        defer _ = win.GdipDeleteBrush(brush);
        _ = win.GdipFillPath(self.ptr, brush, path);
    }

    pub fn strokeRoundRect(self: Graphics, x: f32, y: f32, w: f32, h: f32, radius: f32, argb: u32, stroke_w: f32) void {
        const path = makeRoundPath(x, y, w, h, radius) orelse return;
        defer _ = win.GdipDeletePath(path);
        var pen: ?*anyopaque = null;
        // UnitPixel = 2
        if (win.GdipCreatePen1(argb, stroke_w, 2, &pen) != 0 or pen == null) return;
        defer _ = win.GdipDeletePen(pen);
        _ = win.GdipDrawPath(self.ptr, pen, path);
    }

    pub fn fillAndStrokeRoundRect(self: Graphics, x: f32, y: f32, w: f32, h: f32, radius: f32, fill_argb: u32, border_argb: u32, stroke_w: f32) void {
        const half = stroke_w * 0.5;
        self.fillRoundRect(x + half, y + half, w - stroke_w, h - stroke_w, radius, fill_argb);
        self.strokeRoundRect(x + half, y + half, w - stroke_w, h - stroke_w, radius, border_argb, stroke_w);
    }

    pub fn drawLine(self: Graphics, x1: f32, y1: f32, x2: f32, y2: f32, argb: u32, stroke_w: f32) void {
        var pen: ?*anyopaque = null;
        if (win.GdipCreatePen1(argb, stroke_w, 2, &pen) != 0 or pen == null) return;
        defer _ = win.GdipDeletePen(pen);
        _ = win.GdipDrawLine(self.ptr, pen, x1, y1, x2, y2);
    }

    pub fn drawCheckmark(self: Graphics, x: f32, y: f32, size: f32, argb: u32, stroke_w: f32) void {
        var pen: ?*anyopaque = null;
        if (win.GdipCreatePen1(argb, stroke_w, 2, &pen) != 0 or pen == null) return;
        defer _ = win.GdipDeletePen(pen);
        const p1x = x + size * 0.24;
        const p1y = y + size * 0.52;
        const p2x = x + size * 0.43;
        const p2y = y + size * 0.72;
        const p3x = x + size * 0.77;
        const p3y = y + size * 0.30;
        _ = win.GdipDrawLine(self.ptr, pen, p1x, p1y, p2x, p2y);
        _ = win.GdipDrawLine(self.ptr, pen, p2x, p2y, p3x, p3y);
    }
};

pub fn drawText(hdc: ?win.HDC, text: [*:0]const u16, rect: win.RECT, font: ?win.HFONT, color: u32, flags: u32) void {
    var r = rect;
    const old_font = if (font) |f| win.SelectObject(hdc, f) else null;
    defer if (old_font) |of| {
        _ = win.SelectObject(hdc, of);
    };
    _ = win.SetBkMode(hdc, win.TRANSPARENT);
    _ = win.SetTextColor(hdc, color);
    _ = win.DrawTextW(hdc, text, -1, &r, flags | win.DT_NOPREFIX);
}

pub fn drawUtf8(alloc: std.mem.Allocator, hdc: ?win.HDC, text: []const u8, rect: win.RECT, font: ?win.HFONT, color: u32, flags: u32) void {
    const wz = win.wideZ(alloc, text) catch return;
    defer alloc.free(wz);
    drawText(hdc, wz.ptr, rect, font, color, flags);
}

pub fn drawButton(
    hdc: ?win.HDC,
    rc: win.RECT,
    text: [*:0]const u16,
    font: ?win.HFONT,
    dpi: u32,
    bg_col: u32,
    primary: bool,
    hovered: bool,
    pressed: bool,
    disabled: bool,
    focused: bool,
) void {
    const bg_brush = win.CreateSolidBrush(bg_col) orelse return;
    defer _ = win.DeleteObject(bg_brush);
    _ = win.FillRect(hdc, &rc, bg_brush);

    const btn_w: f32 = @floatFromInt(rc.right - rc.left);
    const btn_h: f32 = @floatFromInt(rc.bottom - rc.top);
    const btn_x: f32 = @floatFromInt(rc.left);
    const btn_y: f32 = @floatFromInt(rc.top);
    const corner_r = pxf(6.0, dpi);
    const border_w = @max(1.0, pxf(1.0, dpi));

    if (Graphics.fromHdc(hdc)) |g| {
        defer g.deinit();
        if (primary) {
            const fill = if (disabled)
                argb_primary_disabled
            else if (pressed)
                argb_primary_press
            else if (hovered)
                argb_primary_hover
            else
                argb_primary;
            g.fillRoundRect(btn_x + 0.5, btn_y + 0.5, btn_w - 1.0, btn_h - 1.0, corner_r, fill);
            if (focused and !disabled) {
                g.strokeRoundRect(btn_x + 0.5, btn_y + 0.5, btn_w - 1.0, btn_h - 1.0, corner_r, 0x80004E8C, border_w);
            }
        } else {
            const fill = if (disabled)
                0xFFF8FAFC
            else if (pressed)
                argb_secondary_press
            else if (hovered)
                argb_secondary_hover
            else
                argb_card;
            const border = if (focused and !disabled) argb_input_focus else argb_input_border;
            g.fillAndStrokeRoundRect(btn_x, btn_y, btn_w, btn_h, corner_r, fill, border, border_w);
        }
    }

    const txt_color = if (primary)
        col_primary_text
    else if (disabled)
        col_disabled_text
    else
        col_fg;
    drawText(hdc, text, rc, font, txt_color, win.DT_CENTER | win.DT_VCENTER | win.DT_SINGLELINE);
}

pub fn drawProgressBar(hdc: ?win.HDC, x: f32, y: f32, w: f32, h: f32, pct: u32, fill_argb: u32) void {
    const g = Graphics.fromHdc(hdc) orelse return;
    defer g.deinit();
    const r = h * 0.5;
    g.fillRoundRect(x, y, w, h, r, argb_track);
    const clamped = @min(pct, 100);
    if (clamped > 0) {
        const fw = @max(h, w * (@as(f32, @floatFromInt(clamped)) / 100.0));
        g.fillRoundRect(x, y, @min(w, fw), h, r, fill_argb);
    }
}

pub fn drawCheckbox(
    hdc: ?win.HDC,
    box_x: f32,
    box_y: f32,
    box_sz: f32,
    dpi: u32,
    checked: bool,
    hovered: bool,
    disabled: bool,
) void {
    const g = Graphics.fromHdc(hdc) orelse return;
    defer g.deinit();
    const r = pxf(4.0, dpi);
    const sw = @max(1.0, pxf(1.2, dpi));
    if (checked) {
        const fill = if (disabled) argb_primary_disabled else if (hovered) argb_primary_hover else argb_primary;
        g.fillRoundRect(box_x, box_y, box_sz, box_sz, r, fill);
        g.drawCheckmark(box_x, box_y, box_sz, 0xFFFFFFFF, @max(1.6, pxf(1.8, dpi)));
    } else {
        const border = if (disabled) argb_input_border else if (hovered) argb_check_hover else argb_check_border;
        const fill: u32 = if (hovered and !disabled) 0xFFF7FAFD else 0xFFFFFFFF;
        g.fillAndStrokeRoundRect(box_x, box_y, box_sz, box_sz, r, fill, border, sw);
    }
}

/// Registers a sleek owner-painted rounded button window class (`NeoFgoFluentBtn`).
/// Set `GDI` text via window title and style flags via `SetWindowLongPtrW(GWLP_USERDATA)`:
/// bit 0 = primary, bit 1 = on card background (`col_card`, else `col_bg`), bit 2 = disabled.
pub const fluent_btn_class = std.unicode.utf8ToUtf16LeStringLiteral("NeoFgoFluentBtn");
pub const BTN_PRIMARY: isize = 1;
pub const BTN_ON_CARD: isize = 2;
pub const BTN_DISABLED: isize = 4;
const BTN_HOVER: isize = 8;
const BTN_PRESS: isize = 16;
const GWLP_USERDATA: i32 = -21;
const GWL_ID: i32 = -12;

fn btnWndProc(hwnd: ?win.HWND, msg: u32, wp: win.WPARAM, lp: win.LPARAM) callconv(.winapi) win.LRESULT {
    switch (msg) {
        win.WM_SETCURSOR => {
            const flags = win.GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            const cur_id: usize = if ((flags & BTN_DISABLED) != 0) win.IDC_ARROW else win.IDC_HAND;
            _ = win.SetCursor(win.LoadCursorW(null, @ptrFromInt(cur_id)));
            return 1;
        },
        win.WM_MOUSEMOVE => {
            var flags = win.GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            if ((flags & BTN_DISABLED) == 0 and (flags & BTN_HOVER) == 0) {
                flags |= BTN_HOVER;
                _ = win.SetWindowLongPtrW(hwnd, GWLP_USERDATA, flags);
                var tme = win.TRACKMOUSEEVENT{
                    .cbSize = @sizeOf(win.TRACKMOUSEEVENT),
                    .dwFlags = win.TME_LEAVE,
                    .hwndTrack = hwnd,
                    .dwHoverTime = 0,
                };
                _ = win.TrackMouseEvent(&tme);
                _ = win.InvalidateRect(hwnd, null, 0);
            }
            return 0;
        },
        win.WM_MOUSELEAVE => {
            var flags = win.GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            if ((flags & (BTN_HOVER | BTN_PRESS)) != 0) {
                flags &= ~(BTN_HOVER | BTN_PRESS);
                _ = win.SetWindowLongPtrW(hwnd, GWLP_USERDATA, flags);
                _ = win.InvalidateRect(hwnd, null, 0);
            }
            return 0;
        },
        win.WM_LBUTTONDOWN => {
            var flags = win.GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            if ((flags & BTN_DISABLED) == 0) {
                flags |= BTN_PRESS;
                _ = win.SetWindowLongPtrW(hwnd, GWLP_USERDATA, flags);
                _ = win.InvalidateRect(hwnd, null, 0);
            }
            return 0;
        },
        win.WM_LBUTTONUP => {
            var flags = win.GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            const was_press = (flags & BTN_PRESS) != 0;
            flags &= ~BTN_PRESS;
            _ = win.SetWindowLongPtrW(hwnd, GWLP_USERDATA, flags);
            _ = win.InvalidateRect(hwnd, null, 0);
            if (was_press and (flags & BTN_DISABLED) == 0) {
                const parent = getParent(hwnd);
                const id: usize = @intCast(win.GetWindowLongPtrW(hwnd, GWL_ID) & 0xffff);
                if (parent) |p| _ = win.PostMessageW(p, win.WM_COMMAND, id, @bitCast(@intFromPtr(hwnd)));
            }
            return 0;
        },
        0x0100 => { // WM_KEYDOWN
            const flags = win.GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            if ((flags & BTN_DISABLED) == 0 and (wp == 0x20 or wp == 0x0D)) {
                const parent = getParent(hwnd);
                const id: usize = @intCast(win.GetWindowLongPtrW(hwnd, GWL_ID) & 0xffff);
                if (parent) |p| _ = win.PostMessageW(p, win.WM_COMMAND, id, @bitCast(@intFromPtr(hwnd)));
                return 0;
            }
            return win.DefWindowProcW(hwnd, msg, wp, lp);
        },
        0x0007, 0x0008 => { // WM_SETFOCUS / WM_KILLFOCUS
            _ = win.InvalidateRect(hwnd, null, 0);
            return 0;
        },
        win.WM_ERASEBKGND => return 1,
        win.WM_PAINT => {
            var ps: win.PAINTSTRUCT = undefined;
            const hdc = win.BeginPaint(hwnd, &ps) orelse return 0;
            defer _ = win.EndPaint(hwnd, &ps);
            var rc: win.RECT = undefined;
            _ = win.GetClientRect(hwnd, &rc);
            const bw = rc.right - rc.left;
            const bh = rc.bottom - rc.top;
            if (bw <= 0 or bh <= 0) return 0;

            const flags = win.GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            const dpi = windowDpi(hwnd);
            const bg_col = if ((flags & BTN_ON_CARD) != 0) col_card else col_bg;
            var text_buf: [128]u16 = undefined;
            const tlen = win.GetWindowTextW(hwnd, &text_buf, @intCast(text_buf.len));
            text_buf[if (tlen >= 0 and tlen < text_buf.len) @intCast(tlen) else 0] = 0;

            const font = makeFont(13, dpi, if ((flags & BTN_PRIMARY) != 0) win.FW_SEMIBOLD else win.FW_NORMAL);
            defer if (font) |f| {
                _ = win.DeleteObject(f);
            };

            const mem = win.CreateCompatibleDC(hdc) orelse {
                drawButton(hdc, rc, @ptrCast(&text_buf), font, dpi, bg_col, (flags & BTN_PRIMARY) != 0, (flags & BTN_HOVER) != 0, (flags & BTN_PRESS) != 0, (flags & BTN_DISABLED) != 0, win.GetFocus() == hwnd);
                return 0;
            };
            defer _ = win.DeleteDC(mem);
            const bmp = win.CreateCompatibleBitmap(hdc, bw, bh) orelse return 0;
            defer _ = win.DeleteObject(bmp);
            const old_bmp = win.SelectObject(mem, bmp);
            defer _ = win.SelectObject(mem, old_bmp);

            drawButton(mem, rc, @ptrCast(&text_buf), font, dpi, bg_col, (flags & BTN_PRIMARY) != 0, (flags & BTN_HOVER) != 0, (flags & BTN_PRESS) != 0, (flags & BTN_DISABLED) != 0, win.GetFocus() == hwnd);
            _ = win.BitBlt(hdc, 0, 0, bw, bh, mem, 0, 0, win.SRCCOPY);
            return 0;
        },
        else => return win.DefWindowProcW(hwnd, msg, wp, lp),
    }
}

extern "user32" fn GetParent(hwnd: ?win.HWND) ?win.HWND;
fn getParent(hwnd: ?win.HWND) ?win.HWND {
    return GetParent(hwnd);
}

pub fn registerFluentButton(hinst: ?win.HINSTANCE) void {
    const wc = win.WNDCLASSEXW{
        .cbSize = @sizeOf(win.WNDCLASSEXW),
        .style = 0,
        .lpfnWndProc = btnWndProc,
        .cbClsExtra = 0,
        .cbWndExtra = 0,
        .hInstance = hinst,
        .hIcon = null,
        .hCursor = win.LoadCursorW(null, @ptrFromInt(win.IDC_HAND)),
        .hbrBackground = null,
        .lpszMenuName = null,
        .lpszClassName = fluent_btn_class,
        .hIconSm = null,
    };
    _ = win.RegisterClassExW(&wc);
}

pub fn createFluentButton(
    hwnd: ?win.HWND,
    hinst: ?win.HINSTANCE,
    text: [*:0]const u16,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    id: usize,
    flags: isize,
) ?win.HWND {
    const bh = win.CreateWindowExW(0, fluent_btn_class, text, win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP, x, y, w, h, hwnd, @ptrFromInt(id), hinst, null);
    if (bh) |b| {
        _ = win.SetWindowLongPtrW(b, GWLP_USERDATA, flags);
    }
    return bh;
}

pub fn setButtonDisabled(hwnd: ?win.HWND, id: i32, disabled: bool) void {
    const bh = win.GetDlgItem(hwnd, id) orelse return;
    var flags = win.GetWindowLongPtrW(bh, GWLP_USERDATA);
    if (disabled) {
        flags |= BTN_DISABLED;
        flags &= ~(BTN_HOVER | BTN_PRESS);
    } else {
        flags &= ~BTN_DISABLED;
    }
    _ = win.SetWindowLongPtrW(bh, GWLP_USERDATA, flags);
    _ = win.EnableWindow(bh, if (disabled) 0 else 1);
    _ = win.InvalidateRect(bh, null, 0);
}

pub fn drawRoundedCard(hdc: ?win.HDC, x: f32, y: f32, w: f32, h: f32, dpi: u32) void {
    const g = Graphics.fromHdc(hdc) orelse return;
    defer g.deinit();
    g.fillAndStrokeRoundRect(x, y, w, h, pxf(10.0, dpi), argb_card, argb_border, @max(1.0, pxf(1.0, dpi)));
}

pub fn drawInputFrame(hdc: ?win.HDC, x: f32, y: f32, w: f32, h: f32, dpi: u32, focused: bool) void {
    const g = Graphics.fromHdc(hdc) orelse return;
    defer g.deinit();
    const border = if (focused) argb_input_focus else argb_input_border;
    const sw: f32 = if (focused) @max(1.5, pxf(1.5, dpi)) else @max(1.0, pxf(1.0, dpi));
    g.fillAndStrokeRoundRect(x, y, w, h, pxf(6.0, dpi), argb_card, border, sw);
}

pub fn drawBadge(hdc: ?win.HDC, alloc: std.mem.Allocator, text: []const u8, x: f32, y: f32, w: f32, h: f32, dpi: u32) void {
    if (Graphics.fromHdc(hdc)) |g| {
        defer g.deinit();
        g.fillRoundRect(x, y, w, h, h * 0.5, argb_accent_bg);
    }
    const font = makeFont(11, dpi, win.FW_MEDIUM);
    defer if (font) |f| {
        _ = win.DeleteObject(f);
    };
    const rc = win.RECT{
        .left = @intFromFloat(x),
        .top = @intFromFloat(y),
        .right = @intFromFloat(x + w),
        .bottom = @intFromFloat(y + h),
    };
    drawUtf8(alloc, hdc, text, rc, font, argb_accent_fg, win.DT_CENTER | win.DT_VCENTER | win.DT_SINGLELINE);
}

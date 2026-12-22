//! Minimal direct Win32 bindings shared by the installer and updater tools.
//! Targets x64 Windows; links user32/gdi32/comctl32/shell32/ole32/advapi32.

const std = @import("std");
const builtin = @import("builtin");

pub const HANDLE = *anyopaque;
pub const HWND = *anyopaque;
pub const HINSTANCE = *anyopaque;
pub const HICON = *anyopaque;
pub const HCURSOR = *anyopaque;
pub const HBRUSH = *anyopaque;
pub const HFONT = *anyopaque;
pub const HMENU = *anyopaque;
pub const HDC = *anyopaque;
pub const HGDIOBJ = *anyopaque;
pub const HBITMAP = *anyopaque;
pub const HPEN = *anyopaque;
pub const HMONITOR = *anyopaque;
pub const HKEY = *anyopaque;
pub const HRESULT = i32;
pub const LPARAM = isize;
pub const WPARAM = usize;
pub const LRESULT = isize;
pub const DWORD = u32;
pub const UINT = u32;
pub const BOOL = i32;
pub const LONG = i32;
pub const WORD = u16;
pub const WCHAR = u16;

pub const WM_DESTROY: u32 = 0x0002;
pub const WM_PAINT: u32 = 0x000F;
pub const WM_ERASEBKGND: u32 = 0x0014;
pub const WM_CLOSE: u32 = 0x0010;
pub const WM_SETCURSOR: u32 = 0x0020;
pub const WM_SETFONT: u32 = 0x0030;
pub const WM_DRAWITEM: u32 = 0x002B;
pub const WM_CTLCOLOREDIT: u32 = 0x0133;
pub const WM_CTLCOLORSTATIC: u32 = 0x0138;
pub const WM_MOUSEMOVE: u32 = 0x0200;
pub const WM_LBUTTONDOWN: u32 = 0x0201;
pub const WM_LBUTTONUP: u32 = 0x0202;
pub const WM_MOUSELEAVE: u32 = 0x02A3;
pub const WM_COMMAND: u32 = 0x0111;
pub const WM_DPICHANGED: u32 = 0x02E0;
pub const WM_APP: u32 = 0x8000;
pub const WM_SETICON: u32 = 0x0080;
pub const ICON_SMALL: WPARAM = 0;
pub const ICON_BIG: WPARAM = 1;
pub const IMAGE_ICON: u32 = 1;
pub const LR_DEFAULTCOLOR: u32 = 0x0000;
pub const LR_SHARED: u32 = 0x8000;
pub const DI_NORMAL: u32 = 0x0003;
pub const SWP_NOSIZE: u32 = 0x0001;
pub const SWP_NOMOVE: u32 = 0x0002;
pub const SWP_NOZORDER: u32 = 0x0004;
pub const SWP_NOACTIVATE: u32 = 0x0010;
pub const MONITOR_DEFAULTTONEAREST: u32 = 2;
pub const DT_LEFT: u32 = 0x0000;
pub const DT_CENTER: u32 = 0x0001;
pub const DT_RIGHT: u32 = 0x0002;
pub const DT_VCENTER: u32 = 0x0004;
pub const DT_WORDBREAK: u32 = 0x0010;
pub const DT_SINGLELINE: u32 = 0x0020;
pub const DT_NOPREFIX: u32 = 0x0800;
pub const DT_END_ELLIPSIS: u32 = 0x8000;
pub const TRANSPARENT: i32 = 1;
pub const CLEARTYPE_QUALITY: u32 = 5;
pub const DEFAULT_CHARSET: u32 = 1;
pub const FW_NORMAL: i32 = 400;
pub const FW_MEDIUM: i32 = 500;
pub const FW_SEMIBOLD: i32 = 600;
pub const FW_BOLD: i32 = 700;
pub const BS_OWNERDRAW: u32 = 0x000B;
pub const EN_SETFOCUS: i32 = 0x0100;
pub const EN_KILLFOCUS: i32 = 0x0200;
pub const TME_LEAVE: u32 = 0x0002;
pub const ODS_SELECTED: u32 = 0x0001;
pub const ODS_DISABLED: u32 = 0x0004;
pub const ODS_FOCUS: u32 = 0x0010;
pub const EM_SETMARGINS: u32 = 0x00D3;
pub const EC_LEFTMARGIN: WPARAM = 1;
pub const EC_RIGHTMARGIN: WPARAM = 2;
pub const COLOR_WINDOW: i32 = 5;
pub const DWMWA_WINDOW_CORNER_PREFERENCE: u32 = 33;
pub const DWMWA_BORDER_COLOR: u32 = 34;
pub const DWMWA_CAPTION_COLOR: u32 = 35;
pub const DWMWA_TEXT_COLOR: u32 = 36;
pub const DWMWCP_ROUND: u32 = 2;
pub const IDC_HAND: usize = 32649;
pub const IDC_ARROW: usize = 32512;

pub const WS_OVERLAPPED: u32 = 0x0000_0000;
pub const WS_CAPTION: u32 = 0x00C0_0000;
pub const WS_SYSMENU: u32 = 0x0008_0000;
pub const WS_MINIMIZEBOX: u32 = 0x0002_0000;
pub const WS_VISIBLE: u32 = 0x1000_0000;
pub const WS_CHILD: u32 = 0x4000_0000;
pub const WS_CLIPCHILDREN: u32 = 0x0200_0000;
pub const SRCCOPY: u32 = 0x00CC_0020;
pub const WS_TABSTOP: u32 = 0x0001_0000;
pub const WS_BORDER: u32 = 0x0080_0000;
pub const WS_EX_CLIENTEDGE: u32 = 0x0000_0200;
pub const WS_EX_DLGMODALFRAME: u32 = 0x0000_0001;
pub const CBS_DROPDOWNLIST: u32 = 0x0003;
pub const BS_AUTOCHECKBOX: u32 = 0x0003;
pub const BS_DEFPUSHBUTTON: u32 = 0x0001;
pub const BS_PUSHBUTTON: u32 = 0x0000;
pub const ES_AUTOHSCROLL: u32 = 0x0080;
pub const ES_READONLY: u32 = 0x0800;
pub const SS_LEFT: u32 = 0x0000;
pub const SS_CENTER: u32 = 0x0001;
pub const SS_ETCHEDHORZ: u32 = 0x0010;
pub const PBS_SMOOTH: u32 = 0x01;
pub const PBS_MARQUEE: u32 = 0x08;
pub const PBS_MARQUEE_ACTIVE: u32 = 0x40;
pub const SW_SHOW: i32 = 5;
pub const SW_SHOWNORMAL: i32 = 1;
pub const SW_HIDE: i32 = 0;
pub const MB_OK: u32 = 0x0000_0000;
pub const MB_YESNO: u32 = 0x0000_0004;
pub const MB_ICONERROR: u32 = 0x0000_0010;
pub const MB_ICONINFORMATION: u32 = 0x0000_0040;
pub const MB_ICONWARNING: u32 = 0x0000_0030;
pub const MB_ICONQUESTION: u32 = 0x0000_0020;
pub const MB_DEFBUTTON2: u32 = 0x0000_0100;
pub const IDOK: i32 = 1;
pub const IDCANCEL: i32 = 2;
pub const IDYES: i32 = 6;
pub const IDNO: i32 = 7;
pub const ICC_PROGRESS_CLASS: u32 = 0x0000_0020;
pub const ICC_STANDARD_CLASSES: u32 = 0x0000_4000;

pub const CSIDL_PROGRAMS: u32 = 0x0002;
pub const CSIDL_DESKTOPDIRECTORY: u32 = 0x0010;
pub const CSIDL_LOCAL_APPDATA: u32 = 0x001c;
pub const CSIDL_APPDATA: u32 = 0x001a;
pub const BIF_RETURNONLYFSDIRS: u32 = 0x0001;
pub const BIF_NEWDIALOGSTYLE: u32 = 0x0040;
pub const SHGFP_TYPE_CURRENT: u32 = 0;

pub const HKEY_CURRENT_USER: HKEY = @ptrFromInt(0x8000_0001);
pub const KEY_WRITE: u32 = 0x20006;
pub const REG_SZ: u32 = 1;
pub const REG_DWORD: u32 = 4;

pub const TH32CS_SNAPPROCESS: u32 = 0x0000_0002;
pub const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;
pub const PROCESS_TERMINATE: u32 = 0x0001;
pub const SYNCHRONIZE: u32 = 0x0010_0000;
pub const WAIT_OBJECT_0: u32 = 0;

pub const INVALID_HANDLE_VALUE: HANDLE = @ptrFromInt(std.math.maxInt(usize));

pub const POINT = extern struct { x: i32, y: i32 };
pub const RECT = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
pub const PAINTSTRUCT = extern struct {
    hdc: ?HDC,
    fErase: BOOL,
    rcPaint: RECT,
    fRestore: BOOL,
    fIncUpdate: BOOL,
    rgbReserved: [32]u8,
};
pub const MONITORINFO = extern struct {
    cbSize: u32,
    rcMonitor: RECT,
    rcWork: RECT,
    dwFlags: u32,
};
pub const DRAWITEMSTRUCT = extern struct {
    CtlType: u32,
    CtlID: u32,
    itemID: u32,
    itemAction: u32,
    itemState: u32,
    hwndItem: ?HWND,
    hDC: ?HDC,
    rcItem: RECT,
    itemData: usize,
};
pub const TRACKMOUSEEVENT = extern struct {
    cbSize: u32,
    dwFlags: u32,
    hwndTrack: ?HWND,
    dwHoverTime: u32,
};
pub const MSG = extern struct {
    hwnd: ?HWND,
    message: u32,
    wParam: WPARAM,
    lParam: LPARAM,
    time: u32,
    pt: POINT,
};
pub const WNDCLASSEXW = extern struct {
    cbSize: u32,
    style: u32,
    lpfnWndProc: *const fn (?HWND, u32, WPARAM, LPARAM) callconv(.winapi) LRESULT,
    cbClsExtra: i32,
    cbWndExtra: i32,
    hInstance: ?HINSTANCE,
    hIcon: ?HICON,
    hCursor: ?HCURSOR,
    hbrBackground: ?HBRUSH,
    lpszMenuName: ?[*:0]const u16,
    lpszClassName: [*:0]const u16,
    hIconSm: ?HICON,
};
pub const INITCOMMONCONTROLSEX = extern struct {
    dwSize: u32,
    dwICC: u32,
};
pub const PROCESSENTRY32W = extern struct {
    dwSize: u32,
    cntUsage: u32,
    th32ProcessID: u32,
    th32DefaultHeapID: usize,
    th32ModuleID: u32,
    cntThreads: u32,
    th32ParentProcessID: u32,
    pcPriClassBase: i32,
    dwFlags: u32,
    szExeFile: [260]u16,
};
pub const BROWSEINFOW = extern struct {
    hwndOwner: ?HWND,
    pidlRoot: ?*anyopaque,
    pszDisplayName: [*]u16,
    lpszTitle: ?[*:0]const u16,
    ulFlags: u32,
    lpfn: ?*const anyopaque,
    lParam: LPARAM,
    iImage: i32,
};
pub const GUID = extern struct {
    d1: u32,
    d2: u16,
    d3: u16,
    d4: [8]u8,
};
pub const CLSID_ShellLink = GUID{ .d1 = 0x0002_1401, .d2 = 0, .d3 = 0, .d4 = .{ 0xc0, 0, 0, 0, 0, 0, 0, 0x46 } };
pub const IID_IShellLinkW = GUID{ .d1 = 0x0002_14f9, .d2 = 0, .d3 = 0, .d4 = .{ 0xc0, 0, 0, 0, 0, 0, 0, 0x46 } };
pub const IID_IPersistFile = GUID{ .d1 = 0x0000_010b, .d2 = 0, .d3 = 0, .d4 = .{ 0xc0, 0, 0, 0, 0, 0, 0, 0x46 } };

// user32
pub extern "user32" fn MessageBoxW(hwnd: ?HWND, text: [*:0]const u16, caption: [*:0]const u16, flags: u32) i32;
pub extern "user32" fn CreateWindowExW(exstyle: u32, class_name: [*:0]const u16, window_name: ?[*:0]const u16, style: u32, x: i32, y: i32, w: i32, h: i32, parent: ?HWND, menu: ?HMENU, instance: ?HINSTANCE, param: ?*anyopaque) ?HWND;
pub extern "user32" fn DefWindowProcW(hwnd: ?HWND, msg: u32, wp: WPARAM, lp: LPARAM) LRESULT;
pub extern "user32" fn RegisterClassExW(wc: *const WNDCLASSEXW) u16;
pub extern "user32" fn ShowWindow(hwnd: ?HWND, cmd: i32) i32;
pub extern "user32" fn UpdateWindow(hwnd: ?HWND) i32;
pub extern "user32" fn GetMessageW(msg: *MSG, hwnd: ?HWND, min: u32, max: u32) i32;
pub extern "user32" fn TranslateMessage(msg: *const MSG) i32;
pub extern "user32" fn DispatchMessageW(msg: *const MSG) LRESULT;
pub extern "user32" fn PostQuitMessage(code: i32) void;
pub extern "user32" fn DestroyWindow(hwnd: ?HWND) i32;
pub extern "user32" fn PostMessageW(hwnd: ?HWND, msg: u32, wp: WPARAM, lp: LPARAM) i32;
pub extern "user32" fn SendMessageW(hwnd: ?HWND, msg: u32, wp: WPARAM, lp: LPARAM) LRESULT;
pub extern "user32" fn SetWindowTextW(hwnd: ?HWND, text: [*:0]const u16) i32;
pub extern "user32" fn GetWindowTextW(hwnd: ?HWND, buf: [*]u16, max: i32) i32;
pub extern "user32" fn GetWindowTextLengthW(hwnd: ?HWND) i32;
pub extern "user32" fn SetDlgItemTextW(hwnd: ?HWND, id: i32, text: [*:0]const u16) i32;
pub extern "user32" fn GetDlgItem(hwnd: ?HWND, id: i32) ?HWND;
pub extern "user32" fn EnableWindow(hwnd: ?HWND, enable: BOOL) i32;
pub extern "user32" fn SetFocus(hwnd: ?HWND) ?HWND;
pub extern "user32" fn GetSystemMetrics(index: i32) i32;
pub extern "user32" fn IsDialogMessageW(hwnd: ?HWND, msg: *MSG) BOOL;
pub extern "user32" fn GetDlgItemTextW(hwnd: ?HWND, id: i32, buf: [*]u16, max: i32) u32;
pub extern "user32" fn LoadIconW(instance: ?HINSTANCE, name: ?*const anyopaque) ?HICON;
pub extern "user32" fn LoadCursorW(instance: ?HINSTANCE, name: ?*const anyopaque) ?HCURSOR;
pub extern "user32" fn EnumChildWindows(hwnd: ?HWND, cb: *const fn (?HWND, LPARAM) callconv(.winapi) BOOL, lp: LPARAM) BOOL;
pub extern "user32" fn SetWindowLongPtrW(hwnd: ?HWND, index: i32, value: isize) isize;
pub extern "user32" fn GetWindowLongPtrW(hwnd: ?HWND, index: i32) isize;
pub extern "user32" fn GetMonitorInfoW(monitor: ?*anyopaque, info: *anyopaque) BOOL;
pub extern "user32" fn MonitorFromWindow(hwnd: ?HWND, flags: u32) ?*anyopaque;
pub extern "user32" fn GetWindowRect(hwnd: ?HWND, rect: *RECT) BOOL;
pub extern "user32" fn SetWindowPos(hwnd: ?HWND, after: ?HWND, x: i32, y: i32, cx: i32, cy: i32, flags: u32) BOOL;
pub extern "user32" fn SetForegroundWindow(hwnd: ?HWND) BOOL;
pub extern "user32" fn MessageBeep(kind: u32) BOOL;
pub extern "user32" fn BeginPaint(hwnd: ?HWND, ps: *PAINTSTRUCT) ?HDC;
pub extern "user32" fn EndPaint(hwnd: ?HWND, ps: *const PAINTSTRUCT) BOOL;
pub extern "user32" fn GetClientRect(hwnd: ?HWND, rect: *RECT) BOOL;
pub extern "user32" fn InvalidateRect(hwnd: ?HWND, rect: ?*const RECT, erase: BOOL) BOOL;
pub extern "user32" fn FillRect(hdc: ?HDC, rect: *const RECT, brush: ?HBRUSH) i32;
pub extern "user32" fn DrawTextW(hdc: ?HDC, text: [*:0]const u16, count: i32, rect: *RECT, format: u32) i32;
pub extern "user32" fn LoadImageW(instance: ?HINSTANCE, name: ?*const anyopaque, img_type: u32, cx: i32, cy: i32, load: u32) ?HANDLE;
pub extern "user32" fn DestroyIcon(icon: ?HICON) BOOL;
pub extern "user32" fn DrawIconEx(hdc: ?HDC, x: i32, y: i32, icon: ?HICON, cx: i32, cy: i32, step: u32, flicker: ?HBRUSH, flags: u32) BOOL;
pub extern "user32" fn MonitorFromPoint(pt: POINT, flags: u32) ?HMONITOR;
pub extern "user32" fn GetCursorPos(pt: *POINT) BOOL;
pub extern "user32" fn GetDpiForWindow(hwnd: ?HWND) u32;
pub extern "user32" fn GetDpiForSystem() u32;
pub extern "user32" fn AdjustWindowRectExForDpi(rect: *RECT, style: u32, menu: BOOL, ex_style: u32, dpi: u32) BOOL;
pub extern "user32" fn SetProcessDpiAwarenessContext(value: ?*anyopaque) BOOL;
pub extern "user32" fn TrackMouseEvent(tme: *TRACKMOUSEEVENT) BOOL;
pub extern "user32" fn SetCursor(cursor: ?HCURSOR) ?HCURSOR;
pub extern "user32" fn GetFocus() ?HWND;
pub extern "user32" fn ReleaseCapture() BOOL;
pub extern "dwmapi" fn DwmSetWindowAttribute(hwnd: ?HWND, attr: u32, value: *const anyopaque, size: u32) HRESULT;

// gdi32
pub extern "gdi32" fn CreateFontW(height: i32, width: i32, escapement: i32, orientation: i32, weight: i32, italic: u32, underline: u32, strikeout: u32, charset: u32, out_precision: u32, clip_precision: u32, quality: u32, pitch: u32, face: [*:0]const u16) ?HFONT;
pub extern "gdi32" fn DeleteObject(obj: ?*anyopaque) BOOL;
pub extern "gdi32" fn CreateSolidBrush(color: u32) ?HBRUSH;
pub extern "gdi32" fn SetBkColor(hdc: ?*anyopaque, color: u32) u32;
pub extern "gdi32" fn SetTextColor(hdc: ?*anyopaque, color: u32) u32;
pub extern "gdi32" fn SetBkMode(hdc: ?HDC, mode: i32) i32;
pub extern "gdi32" fn SelectObject(hdc: ?HDC, obj: ?HGDIOBJ) ?HGDIOBJ;
pub extern "gdi32" fn CreateCompatibleDC(hdc: ?HDC) ?HDC;
pub extern "gdi32" fn DeleteDC(hdc: ?HDC) BOOL;
pub extern "gdi32" fn CreateCompatibleBitmap(hdc: ?HDC, w: i32, h: i32) ?HBITMAP;
pub extern "gdi32" fn BitBlt(dst: ?HDC, dx: i32, dy: i32, w: i32, h: i32, src: ?HDC, sx: i32, sy: i32, rop: u32) BOOL;
pub extern "gdi32" fn CreatePen(style: i32, width: i32, color: u32) ?HPEN;
pub extern "gdi32" fn RoundRect(hdc: ?HDC, l: i32, t: i32, r: i32, b: i32, rw: i32, rh: i32) BOOL;

// gdiplus (antialiased rounded shapes)
pub const GdiplusStartupInput = extern struct {
    GdiplusVersion: u32 = 1,
    DebugEventCallback: ?*anyopaque = null,
    SuppressBackgroundThread: BOOL = 0,
    SuppressExternalCodecs: BOOL = 0,
};
pub extern "gdiplus" fn GdiplusStartup(token: *usize, input: *const GdiplusStartupInput, output: ?*anyopaque) i32;
pub extern "gdiplus" fn GdiplusShutdown(token: usize) void;
pub extern "gdiplus" fn GdipCreateFromHDC(hdc: ?HDC, graphics: *?*anyopaque) i32;
pub extern "gdiplus" fn GdipDeleteGraphics(graphics: ?*anyopaque) i32;
pub extern "gdiplus" fn GdipSetSmoothingMode(graphics: ?*anyopaque, mode: i32) i32;
pub extern "gdiplus" fn GdipCreatePath(fill_mode: i32, path: *?*anyopaque) i32;
pub extern "gdiplus" fn GdipDeletePath(path: ?*anyopaque) i32;
pub extern "gdiplus" fn GdipAddPathArc(path: ?*anyopaque, x: f32, y: f32, w: f32, h: f32, start_angle: f32, sweep_angle: f32) i32;
pub extern "gdiplus" fn GdipClosePathFigure(path: ?*anyopaque) i32;
pub extern "gdiplus" fn GdipCreateSolidFill(color: u32, brush: *?*anyopaque) i32;
pub extern "gdiplus" fn GdipDeleteBrush(brush: ?*anyopaque) i32;
pub extern "gdiplus" fn GdipFillPath(graphics: ?*anyopaque, brush: ?*anyopaque, path: ?*anyopaque) i32;
pub extern "gdiplus" fn GdipCreatePen1(color: u32, width: f32, unit: i32, pen: *?*anyopaque) i32;
pub extern "gdiplus" fn GdipDeletePen(pen: ?*anyopaque) i32;
pub extern "gdiplus" fn GdipDrawPath(graphics: ?*anyopaque, pen: ?*anyopaque, path: ?*anyopaque) i32;
pub extern "gdiplus" fn GdipDrawLine(graphics: ?*anyopaque, pen: ?*anyopaque, x1: f32, y1: f32, x2: f32, y2: f32) i32;

// comctl32 / shell32 / ole32 / advapi32
pub extern "comctl32" fn InitCommonControlsEx(icc: *const INITCOMMONCONTROLSEX) BOOL;
pub extern "shell32" fn SHGetFolderPathW(hwnd: ?HWND, csidl: i32, token: ?HANDLE, flags: u32, path: [*]u16) HRESULT;
pub extern "shell32" fn SHBrowseForFolderW(bi: *BROWSEINFOW) ?*anyopaque;
pub extern "shell32" fn SHGetPathFromIDListW(pidl: *const anyopaque, path: [*]u16) BOOL;
pub extern "ole32" fn CoTaskMemFree(ptr: ?*anyopaque) void;
pub extern "ole32" fn CoInitializeEx(reserved: ?*anyopaque, coinit: u32) HRESULT;
pub extern "ole32" fn CoUninitialize() void;
pub extern "ole32" fn CoCreateInstance(rclsid: *const GUID, outer: ?*anyopaque, clsctx: u32, riid: *const GUID, ppv: *?*anyopaque) HRESULT;
pub extern "shell32" fn ShellExecuteW(hwnd: ?HWND, op: [*:0]const u16, file: [*:0]const u16, params: ?[*:0]const u16, dir: ?[*:0]const u16, show_cmd: i32) HINSTANCE;
pub extern "advapi32" fn RegCreateKeyExW(hkey: HKEY, subkey: [*:0]const u16, reserved: u32, class: ?[*:0]const u16, options: u32, sam: u32, attrs: ?*anyopaque, result: *HKEY, disposition: ?*u32) i32;
pub extern "advapi32" fn RegSetValueExW(hkey: HKEY, name: [*:0]const u16, reserved: u32, typ: u32, data: ?[*]const u8, size: u32) i32;
pub extern "advapi32" fn RegDeleteTreeW(hkey: HKEY, subkey: [*:0]const u16) i32;
pub extern "advapi32" fn RegCloseKey(hkey: HKEY) i32;

// kernel32
pub extern "kernel32" fn GetModuleFileNameW(module: ?HANDLE, buf: [*]u16, size: u32) u32;
pub extern "kernel32" fn GetCurrentProcessId() u32;
pub extern "kernel32" fn CloseHandle(h: HANDLE) BOOL;
pub extern "kernel32" fn CreateToolhelp32Snapshot(flags: u32, pid: u32) HANDLE;
pub extern "kernel32" fn Process32FirstW(snap: HANDLE, entry: *PROCESSENTRY32W) BOOL;
pub extern "kernel32" fn Process32NextW(snap: HANDLE, entry: *PROCESSENTRY32W) BOOL;
pub extern "kernel32" fn OpenProcess(access: u32, inherit: BOOL, pid: u32) ?HANDLE;
pub extern "kernel32" fn QueryFullProcessImageNameW(process: HANDLE, flags: u32, buf: [*]u16, size: *u32) BOOL;
pub extern "kernel32" fn TerminateProcess(process: HANDLE, exit_code: u32) BOOL;
pub extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: u32) u32;
pub extern "kernel32" fn Sleep(ms: u32) void;
pub extern "kernel32" fn GetLastError() u32;
pub extern "kernel32" fn GetTempPathW(size: u32, buf: [*]u16) u32;
pub extern "kernel32" fn GetModuleHandleW(name: ?[*:0]const u16) ?HINSTANCE;

pub fn wideZ(alloc: std.mem.Allocator, s: []const u8) ![:0]u16 {
    return std.unicode.utf8ToUtf16LeAllocZ(alloc, s);
}

pub fn wideAlloc(alloc: std.mem.Allocator, s: []const u8) ![]u16 {
    return std.unicode.utf8ToUtf16LeAlloc(alloc, s);
}

pub fn wideToUtf8(alloc: std.mem.Allocator, w: []const u16) ![]u8 {
    return std.unicode.utf16LeToUtf8Alloc(alloc, w);
}

pub fn messageBox(alloc: std.mem.Allocator, hwnd: ?HWND, flags: u32, caption: []const u8, text: []const u8) void {
    const cap = wideZ(alloc, caption) catch return;
    defer alloc.free(cap);
    const body = wideZ(alloc, text) catch return;
    defer alloc.free(body);
    _ = MessageBoxW(hwnd, body.ptr, cap.ptr, flags);
}

pub fn selfExePath(alloc: std.mem.Allocator) ![]u8 {
    var buf: [32768]u16 = undefined;
    const n = GetModuleFileNameW(null, &buf, buf.len);
    if (n == 0 or n >= buf.len) return error.PathTooLong;
    return std.unicode.utf16LeToUtf8Alloc(alloc, buf[0..n]);
}

pub fn initCommonControls() void {
    var icc = INITCOMMONCONTROLSEX{ .dwSize = @sizeOf(INITCOMMONCONTROLSEX), .dwICC = ICC_PROGRESS_CLASS | ICC_STANDARD_CLASSES };
    _ = InitCommonControlsEx(&icc);
}

pub fn getFolderPath(alloc: std.mem.Allocator, csidl: u32) ![]u8 {
    var buf: [260]u16 = undefined;
    const hr = SHGetFolderPathW(null, @intCast(csidl), null, SHGFP_TYPE_CURRENT, &buf);
    if (hr < 0) return error.FolderNotFound;
    const len = std.mem.indexOfScalar(u16, &buf, 0) orelse buf.len;
    return std.unicode.utf16LeToUtf8Alloc(alloc, buf[0..len]);
}

pub fn browseForFolder(alloc: std.mem.Allocator, owner: ?HWND, title: []const u8, initial: []const u8) !?[]u8 {
    var display: [260]u16 = undefined;
    const title_z = try wideZ(alloc, title);
    defer alloc.free(title_z);
    var bi = BROWSEINFOW{
        .hwndOwner = owner,
        .pidlRoot = null,
        .pszDisplayName = &display,
        .lpszTitle = title_z.ptr,
        .ulFlags = BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE,
        .lpfn = null,
        .lParam = 0,
        .iImage = 0,
    };
    _ = initial;
    const pidl = SHBrowseForFolderW(&bi) orelse return null;
    defer CoTaskMemFree(pidl);
    var path_buf: [32768]u16 = undefined;
    if (SHGetPathFromIDListW(pidl, &path_buf) == 0) return null;
    const len = std.mem.indexOfScalar(u16, &path_buf, 0) orelse path_buf.len;
    return try std.unicode.utf16LeToUtf8Alloc(alloc, path_buf[0..len]);
}

fn eqlIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (std.ascii.toLower(x) != std.ascii.toLower(y)) return false;
    return true;
}

fn pathUnderRoot(path: []const u8, root: []const u8) bool {
    if (path.len <= root.len) return false;
    if (!eqlIgnoreCase(path[0..root.len], root)) return false;
    const c = path[root.len];
    return c == '\\' or c == '/';
}

pub const ProcessAction = enum { wait, terminate };

/// Scans processes whose image path lies under `root` (excluding self). With .wait returns
/// true once none remain; with .terminate kills all matching processes (best effort).
pub fn sweepProcessesUnderRoot(alloc: std.mem.Allocator, root: []const u8, action: ProcessAction) bool {
    const snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return action == .wait;
    defer _ = CloseHandle(snap);
    const my_pid = GetCurrentProcessId();
    var entry: PROCESSENTRY32W = undefined;
    entry.dwSize = @sizeOf(PROCESSENTRY32W);
    if (Process32FirstW(snap, &entry) == 0) return action == .wait;
    var remaining: usize = 0;
    while (true) {
        const pid = entry.th32ProcessID;
        if (pid != 0 and pid != my_pid) {
            if (processImagePath(alloc, pid)) |maybe_path| {
                defer if (maybe_path) |p| alloc.free(p);
                if (maybe_path) |p| {
                    if (pathUnderRoot(p, root)) {
                        if (action == .terminate) {
                            if (OpenProcess(PROCESS_TERMINATE, 0, pid)) |h| {
                                _ = TerminateProcess(h, 1);
                                _ = CloseHandle(h);
                            }
                        } else remaining += 1;
                    }
                }
            } else |_| {}
        }
        if (Process32NextW(snap, &entry) == 0) break;
    }
    return remaining == 0;
}

pub fn processImagePath(alloc: std.mem.Allocator, pid: u32) !?[]u8 {
    const h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) orelse return null;
    defer _ = CloseHandle(h);
    var buf: [1024]u16 = undefined;
    var size: u32 = buf.len;
    if (QueryFullProcessImageNameW(h, 0, &buf, &size) == 0) return null;
    return try std.unicode.utf16LeToUtf8Alloc(alloc, buf[0..size]);
}

pub fn waitProcessesGone(alloc: std.mem.Allocator, root: []const u8, timeout_ms: u32) bool {
    var waited: u32 = 0;
    while (waited <= timeout_ms) : (waited += 150) {
        if (sweepProcessesUnderRoot(alloc, root, .wait)) return true;
        Sleep(150);
    }
    return false;
}

pub fn terminateProcessesUnderRoot(alloc: std.mem.Allocator, root: []const u8) void {
    _ = sweepProcessesUnderRoot(alloc, root, .terminate);
    var i: usize = 0;
    while (i < 25) : (i += 1) {
        Sleep(100);
        if (sweepProcessesUnderRoot(alloc, root, .wait)) break;
        _ = sweepProcessesUnderRoot(alloc, root, .terminate);
    }
}

pub fn shellExecute(alloc: std.mem.Allocator, path: []const u8, params: ?[]const u8, cwd: ?[]const u8) bool {
    const p = wideZ(alloc, path) catch return false;
    defer alloc.free(p);
    const op = wideZ(alloc, "open") catch return false;
    defer alloc.free(op);
    const par = if (params) |s| (wideZ(alloc, s) catch return false) else null;
    defer if (par) |s| alloc.free(s);
    const c = if (cwd) |s| (wideZ(alloc, s) catch return false) else null;
    defer if (c) |s| alloc.free(s);
    const r = ShellExecuteW(null, op.ptr, p.ptr, if (par) |s| s.ptr else null, if (c) |s| s.ptr else null, SW_SHOWNORMAL);
    return @intFromPtr(r) > 32;
}

fn comVtable(obj: *anyopaque) [*]const *const anyopaque {
    const vt_ptr: *const *const anyopaque = @ptrCast(@alignCast(obj));
    return @ptrCast(@alignCast(vt_ptr.*));
}

/// Creates a .lnk file using COM (IShellLinkW + IPersistFile). Returns error on COM failure.
pub fn createShortcut(alloc: std.mem.Allocator, lnk_path: []const u8, target_path: []const u8, description: []const u8, working_dir: []const u8) !void {
    _ = CoInitializeEx(null, 0x2); // COINIT_APARTMENTTHREADED
    defer CoUninitialize();
    var link_obj: ?*anyopaque = null;
    const hr = CoCreateInstance(&CLSID_ShellLink, null, 1, &IID_IShellLinkW, &link_obj);
    if (hr < 0 or link_obj == null) return error.ComCreateFailed;
    const obj = link_obj.?;
    var released = false;
    defer if (!released) {
        const vt = comVtable(obj);
        const release = @as(*const fn (*anyopaque) callconv(.winapi) u32, @ptrCast(vt[2]));
        _ = release(obj);
    };
    const vt = comVtable(obj);
    const target_z = try wideZ(alloc, target_path);
    defer alloc.free(target_z);
    const desc_z = try wideZ(alloc, description);
    defer alloc.free(desc_z);
    const cwd_z = try wideZ(alloc, working_dir);
    defer alloc.free(cwd_z);
    // IShellLinkW: 3 IUnknown + GetPath..SetPath(20) etc.
    const set_path = @as(*const fn (*anyopaque, [*:0]const u16) callconv(.winapi) HRESULT, @ptrCast(vt[20]));
    if (set_path(obj, target_z.ptr) < 0) return error.ComCallFailed;
    const set_desc = @as(*const fn (*anyopaque, [*:0]const u16) callconv(.winapi) HRESULT, @ptrCast(vt[8]));
    if (set_desc(obj, desc_z.ptr) < 0) return error.ComCallFailed;
    const set_cwd = @as(*const fn (*anyopaque, [*:0]const u16) callconv(.winapi) HRESULT, @ptrCast(vt[10]));
    if (set_cwd(obj, cwd_z.ptr) < 0) return error.ComCallFailed;
    const set_icon = @as(*const fn (*anyopaque, [*:0]const u16, i32) callconv(.winapi) HRESULT, @ptrCast(vt[17]));
    _ = set_icon(obj, target_z.ptr, 0);

    var persist_obj: ?*anyopaque = null;
    const query_iface = @as(*const fn (*anyopaque, *const GUID, *?*anyopaque) callconv(.winapi) HRESULT, @ptrCast(vt[0]));
    if (query_iface(obj, &IID_IPersistFile, &persist_obj) < 0 or persist_obj == null) return error.ComQueryFailed;
    const pobj = persist_obj.?;
    var persist_released = false;
    defer if (!persist_released) {
        const pvt = comVtable(pobj);
        const release = @as(*const fn (*anyopaque) callconv(.winapi) u32, @ptrCast(pvt[2]));
        _ = release(pobj);
    };
    const pvt = comVtable(pobj);
    const lnk_z = try wideZ(alloc, lnk_path);
    defer alloc.free(lnk_z);
    const save = @as(*const fn (*anyopaque, [*:0]const u16, BOOL) callconv(.winapi) HRESULT, @ptrCast(pvt[6]));
    if (save(pobj, lnk_z.ptr, 1) < 0) return error.ShortcutSaveFailed;
    const prel = @as(*const fn (*anyopaque) callconv(.winapi) u32, @ptrCast(pvt[2]));
    _ = prel(pobj);
    persist_released = true;
    const rel = @as(*const fn (*anyopaque) callconv(.winapi) u32, @ptrCast(vt[2]));
    _ = rel(obj);
    released = true;
}

fn regSetString(hkey: HKEY, name: []const u8, value: []const u8, alloc: std.mem.Allocator) !void {
    const nz = try wideZ(alloc, name);
    defer alloc.free(nz);
    const wz = try wideAlloc(alloc, value);
    defer alloc.free(wz);
    // include terminating NUL in bytes
    var data = try alloc.alloc(u8, (wz.len + 1) * 2);
    defer alloc.free(data);
    @memcpy(data[0 .. wz.len * 2], std.mem.sliceAsBytes(wz));
    @memset(data[wz.len * 2 ..], 0);
    const rc = RegSetValueExW(hkey, nz.ptr, 0, REG_SZ, data.ptr, @intCast(data.len));
    if (rc != 0) return error.RegistryWriteFailed;
}

fn regSetDword(hkey: HKEY, name: []const u8, value: u32, alloc: std.mem.Allocator) !void {
    const nz = try wideZ(alloc, name);
    defer alloc.free(nz);
    var v: u32 = value;
    const rc = RegSetValueExW(hkey, nz.ptr, 0, REG_DWORD, @ptrCast(&v), 4);
    if (rc != 0) return error.RegistryWriteFailed;
}

pub fn registerUninstall(alloc: std.mem.Allocator, install_root: []const u8, version: []const u8, estimated_kb: u32, uninstall_cmd: []const u8, quiet_uninstall_cmd: []const u8, icon_path: []const u8) !void {
    const sub = try wideZ(alloc, "Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\NEO-FGO");
    defer alloc.free(sub);
    var hkey: HKEY = undefined;
    const rc = RegCreateKeyExW(HKEY_CURRENT_USER, sub.ptr, 0, null, 0, KEY_WRITE, null, &hkey, null);
    if (rc != 0) return error.RegistryOpenFailed;
    defer _ = RegCloseKey(hkey);
    try regSetString(hkey, "DisplayName", "NEO · FGO", alloc);
    try regSetString(hkey, "DisplayVersion", version, alloc);
    try regSetString(hkey, "Publisher", "NEO FGO", alloc);
    try regSetString(hkey, "InstallLocation", install_root, alloc);
    try regSetString(hkey, "DisplayIcon", icon_path, alloc);
    try regSetString(hkey, "UninstallString", uninstall_cmd, alloc);
    try regSetString(hkey, "QuietUninstallString", quiet_uninstall_cmd, alloc);
    try regSetDword(hkey, "NoModify", 1, alloc);
    try regSetDword(hkey, "NoRepair", 1, alloc);
    try regSetDword(hkey, "EstimatedSize", estimated_kb, alloc);
    try regSetString(hkey, "URLInfoAbout", "https://github.com/skyland-zero/neo-fgo", alloc);
}

pub fn unregisterUninstall(alloc: std.mem.Allocator) void {
    const sub = wideZ(alloc, "Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\NEO-FGO") catch return;
    defer alloc.free(sub);
    _ = RegDeleteTreeW(HKEY_CURRENT_USER, sub.ptr);
}

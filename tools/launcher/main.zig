//! NEO · FGO launcher (installed as <root>\NEO · FGO.exe).
//! Starts the bundled backend server if 127.0.0.1:60715 is not accepting connections,
//! then launches the NSH UI executable ("NEO · FGO UI.exe") in <root>.

const std = @import("std");
const tool_common = @import("tool_common");
const win = tool_common.win32;

const WSADATA = extern struct { data: [408]u8 };
const sockaddr_in = extern struct {
    family: u16,
    port: u16,
    addr: u32,
    zero: [8]u8,
};
extern "ws2_32" fn WSAStartup(version: u16, data: *WSADATA) i32;
extern "ws2_32" fn socket(af: i32, typ: i32, protocol: i32) usize;
extern "ws2_32" fn connect(s: usize, name: *const sockaddr_in, namelen: i32) i32;
extern "ws2_32" fn closesocket(s: usize) i32;

fn backendReachable() bool {
    const s = socket(2, 1, 6); // AF_INET, SOCK_STREAM, IPPROTO_TCP
    if (s == std.math.maxInt(usize)) return false;
    defer _ = closesocket(s);
    const addr = sockaddr_in{
        .family = 2,
        .port = @byteSwap(@as(u16, 60715)),
        .addr = 0x0100007f, // 127.0.0.1 in network byte order
        .zero = @splat(0),
    };
    return connect(s, &addr, @intCast(@sizeOf(sockaddr_in))) == 0;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var wsa: WSADATA = undefined;
    _ = WSAStartup(0x0202, &wsa);

    const self_path = try win.selfExePath(arena);
    const root = std.fs.path.dirname(self_path) orelse return error.InvalidPath;

    const ui_exe = try std.fs.path.join(arena, &.{ root, "NEO · FGO UI.exe" });
    const server_exe = try std.fs.path.join(arena, &.{ root, "bin", "automation-server.exe" });
    const game_dir = try std.fs.path.join(arena, &.{ root, "games", "fgo" });

    if (!backendReachable()) {
        if (std.Io.Dir.cwd().access(init.io, server_exe, .{})) |_| {
            _ = std.process.spawn(init.io, .{
                .argv = &.{ server_exe, "-addr", "127.0.0.1:60715", "-game", game_dir },
                .stdin = .ignore,
                .stdout = .ignore,
                .stderr = .ignore,
                .create_no_window = true,
            }) catch null;
            var waited: usize = 0;
            while (waited < 80) : (waited += 1) {
                if (backendReachable()) break;
                win.Sleep(100);
            }
        } else |_| {}
    }

    if (std.Io.Dir.cwd().access(init.io, ui_exe, .{})) |_| {
        _ = win.shellExecute(arena, ui_exe, null, root);
    } else |_| {
        win.messageBox(arena, null, win.MB_OK | win.MB_ICONERROR, "NEO · FGO", "找不到 NEO · FGO UI.exe，请重新安装。");
    }
}

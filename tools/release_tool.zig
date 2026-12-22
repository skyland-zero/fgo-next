//! Release helper: keygen / sign / pack / make-installer.
//! Built as `automation-release-tool` (build target `release-tool`).

const std = @import("std");
const core = @import("updater_core");
const pkg = core.package;

const usage =
    \\usage:
    \\  automation-release-tool keygen <dir>                        write update.secret (seed) + update.pub (raw 32B) + print pub hex
    \\  automation-release-tool sign <manifest.json> <secret> <sig.out>
    \\  automation-release-tool pack <src_dir> <out.nfpkg> [--sevenzip <7z.exe>]
    \\  automation-release-tool make-installer <stub.exe> <payload> <out-setup.exe>
    \\  automation-release-tool version <dst> <version> <build>
    \\
;

fn copyStream(io: std.Io, src: std.Io.File, dst: std.Io.File, hasher: ?*std.crypto.hash.sha2.Sha256, progress_bytes: ?*u64) !u64 {
    var rbuf: [64 * 1024]u8 = undefined;
    var fr = src.reader(io, &rbuf);
    var total: u64 = 0;
    while (true) {
        const n = fr.interface.readSliceShort(rbuf[0..]) catch return error.ReadFailed;
        if (n == 0) break;
        try dst.writeStreamingAll(io, rbuf[0..n]);
        if (hasher) |h| h.update(rbuf[0..n]);
        total += n;
        if (progress_bytes) |pb| pb.* += n;
    }
    return total;
}

fn collectDir(alloc: std.mem.Allocator, io: std.Io, root_dir: *std.Io.Dir, rel_prefix: []const u8, list: *std.ArrayList([]u8)) !void {
    var dir = try root_dir.openDir(io, if (rel_prefix.len == 0) "." else rel_prefix, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        const rel = if (rel_prefix.len == 0)
            try alloc.dupe(u8, entry.name)
        else
            try std.fmt.allocPrint(alloc, "{s}/{s}", .{ rel_prefix, entry.name });
        // Do not rely on `entry.kind` (may be .unknown on Windows); probe as directory first, then stat as file.
        if (root_dir.openDir(io, rel, .{ .iterate = true })) |sub0| {
            var sub_dir = sub0;
            sub_dir.close(io);
            defer alloc.free(rel);
            try collectDir(alloc, io, root_dir, rel, list);
        } else |_| {
            const st = dir.statFile(io, entry.name, .{ .follow_symlinks = false }) catch {
                alloc.free(rel);
                continue;
            };
            if (st.kind == .file) {
                try list.append(alloc, rel);
            } else {
                alloc.free(rel);
            }
        }
    }
}

fn pathLess(_: void, a: []u8, b: []u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

const PackEntry = struct {
    path: []u8,
    size: u64,
    sha256: [32]u8,
};

fn cmdPack(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !void {
    if (args.len < 3) return error.InvalidArgs;
    const src_dir = args[1];
    const out_path = args[2];
    var sevenzip: []const u8 = "C:\\Program Files\\7-Zip\\7z.exe";
    var i: usize = 3;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--sevenzip") and i + 1 < args.len) {
            i += 1;
            sevenzip = args[i];
        } else return error.InvalidArgs;
    }

    var root_dir = try std.Io.Dir.cwd().openDir(io, src_dir, .{ .iterate = true });
    defer root_dir.close(io);

    var list: std.ArrayList([]u8) = .empty;
    defer {
        for (list.items) |p| alloc.free(p);
        list.deinit(alloc);
    }
    try collectDir(alloc, io, &root_dir, "", &list);
    std.mem.sort([]u8, list.items, {}, pathLess);
    if (list.items.len == 0) return error.EmptySourceDir;

    const tmp_raw = try std.fmt.allocPrint(alloc, "{s}.raw.tmp", .{out_path});
    defer alloc.free(tmp_raw);
    const tmp_xz = try std.fmt.allocPrint(alloc, "{s}.xz.tmp", .{out_path});
    defer alloc.free(tmp_xz);
    defer std.Io.Dir.cwd().deleteFile(io, tmp_raw) catch {};
    defer std.Io.Dir.cwd().deleteFile(io, tmp_xz) catch {};

    var entries: std.ArrayList(PackEntry) = .empty;
    defer {
        for (entries.items) |e| alloc.free(e.path);
        entries.deinit(alloc);
    }
    var uncompressed_total: u64 = 0;
    {
        const raw_file = try std.Io.Dir.cwd().createFile(io, tmp_raw, .{});
        defer raw_file.close(io);
        for (list.items) |rel| {
            const native = try pkg.allocatorToNativePath(alloc, rel);
            defer alloc.free(native);
            const full = try std.fs.path.join(alloc, &.{ src_dir, native });
            defer alloc.free(full);
            const sf = try std.Io.Dir.cwd().openFile(io, full, .{});
            defer sf.close(io);
            var hasher = std.crypto.hash.sha2.Sha256.init(.{});
            const n = try copyStream(io, sf, raw_file, &hasher, null);
            var digest: [32]u8 = undefined;
            hasher.final(&digest);
            try entries.append(alloc, .{ .path = try alloc.dupe(u8, rel), .size = n, .sha256 = digest });
            uncompressed_total += n;
        }
    }

    // xz compress via 7-Zip (solid stream over the concatenated file bytes).
    const run = std.process.run(alloc, io, .{
        .argv = &.{ sevenzip, "a", "-txz", "-mx=7", "-mmt=off", "-y", tmp_xz, tmp_raw },
        .stdout_limit = .limited(1024 * 1024),
        .stderr_limit = .limited(1024 * 1024),
    }) catch |err| {
        std.debug.print("failed to run 7-Zip ({s}): {s}\n", .{ sevenzip, @errorName(err) });
        return err;
    };
    defer alloc.free(run.stdout);
    defer alloc.free(run.stderr);
    switch (run.term) {
        .exited => |code| if (code != 0) {
            std.debug.print("7-Zip failed ({d}): {s}\n", .{ code, run.stderr });
            return error.SevenZipFailed;
        },
        else => return error.SevenZipFailed,
    }

    // Build index blob.
    var index: std.ArrayList(u8) = .empty;
    defer index.deinit(alloc);
    for (entries.items) |e| {
        if (e.path.len > std.math.maxInt(u16)) return error.PathTooLong;
        var len_buf: [2]u8 = undefined;
        std.mem.writeInt(u16, &len_buf, @intCast(e.path.len), .little);
        try index.appendSlice(alloc, &len_buf);
        try index.appendSlice(alloc, e.path);
        var size_buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &size_buf, e.size, .little);
        try index.appendSlice(alloc, &size_buf);
        try index.appendSlice(alloc, &e.sha256);
    }

    const out_file = try std.Io.Dir.cwd().createFile(io, out_path, .{});
    defer out_file.close(io);
    var hdr: [pkg.fixed_header_len]u8 = @splat(0);
    @memcpy(hdr[0..8], pkg.magic);
    std.mem.writeInt(u32, hdr[8..12], pkg.version, .little);
    std.mem.writeInt(u32, hdr[12..16], @intCast(entries.items.len), .little);
    std.mem.writeInt(u64, hdr[16..24], index.items.len, .little);
    std.mem.writeInt(u64, hdr[24..32], uncompressed_total, .little);
    try out_file.writeStreamingAll(io, &hdr);
    try out_file.writeStreamingAll(io, index.items);

    const xf = try std.Io.Dir.cwd().openFile(io, tmp_xz, .{});
    defer xf.close(io);
    const xz_len = try copyStream(io, xf, out_file, null, null);
    std.debug.print("[pack] {s}: entries={d} raw={d} index={d} xz={d} file={d}\n", .{
        out_path, entries.items.len, uncompressed_total, index.items.len, xz_len, pkg.fixed_header_len + index.items.len + xz_len,
    });
}

fn cmdKeygen(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !void {
    if (args.len < 2) return error.InvalidArgs;
    const dir = args[1];
    try std.Io.Dir.cwd().createDirPath(io, dir);
    const kp = std.crypto.sign.Ed25519.KeyPair.generate(io);
    const seed = kp.secret_key.seed();
    const pub_raw = kp.public_key.toBytes();
    const secret_path = try std.fs.path.join(alloc, &.{ dir, "update.secret" });
    defer alloc.free(secret_path);
    const pub_path = try std.fs.path.join(alloc, &.{ dir, "update.pub" });
    defer alloc.free(pub_path);
    {
        const f = try std.Io.Dir.cwd().createFile(io, secret_path, .{ .exclusive = false });
        defer f.close(io);
        try f.writeStreamingAll(io, &seed);
    }
    {
        const f = try std.Io.Dir.cwd().createFile(io, pub_path, .{ .exclusive = false });
        defer f.close(io);
        try f.writeStreamingAll(io, &pub_raw);
    }
    const hex = std.fmt.bytesToHex(pub_raw, .lower);
    std.debug.print("wrote {s} and {s}\npubkey_hex={s}\n", .{ secret_path, pub_path, hex });
}

fn cmdSign(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !void {
    _ = alloc;
    if (args.len < 4) return error.InvalidArgs;
    const manifest_bytes = std.Io.Dir.cwd().readFileAlloc(io, args[1], std.heap.page_allocator, .limited(16 * 1024 * 1024)) catch |err| {
        std.debug.print("read manifest {s}: {s}\n", .{ args[1], @errorName(err) });
        return err;
    };
    defer std.heap.page_allocator.free(manifest_bytes);
    var seed: [32]u8 = undefined;
    {
        const sf = try std.Io.Dir.cwd().openFile(io, args[2], .{});
        defer sf.close(io);
        const got = try sf.readPositionalAll(io, &seed, 0);
        if (got != 32) return error.InvalidSecretKey;
    }
    const kp = try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(seed);
    const sig = try kp.sign(manifest_bytes, null);
    const sig_bytes = sig.toBytes();
    {
        const of = try std.Io.Dir.cwd().createFile(io, args[3], .{});
        defer of.close(io);
        try of.writeStreamingAll(io, &sig_bytes);
    }
    std.debug.print("[sign] {s} -> {s} (pub {x})\n", .{ args[1], args[3], kp.public_key.toBytes() });
}

fn cmdMakeInstaller(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !void {
    if (args.len < 4) return error.InvalidArgs;
    const stub_path = args[1];
    const payload_path = args[2];
    const out_path = args[3];
    {
        const sf = try std.Io.Dir.cwd().openFile(io, stub_path, .{});
        defer sf.close(io);
        const of = try std.Io.Dir.cwd().createFile(io, out_path, .{});
        defer of.close(io);
        _ = try copyStream(io, sf, of, null, null);
    }
    const stub_size = (try std.Io.Dir.cwd().statFile(io, stub_path, .{})).size;
    const pf = try std.Io.Dir.cwd().openFile(io, payload_path, .{});
    defer pf.close(io);
    const payload_size = (try pf.stat(io)).size;
    const of = try std.Io.Dir.cwd().openFile(io, out_path, .{ .mode = .read_write });
    defer of.close(io);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var rbuf: [64 * 1024]u8 = undefined;
    var off: u64 = stub_size;
    while (true) {
        const n = try pf.readPositionalAll(io, &rbuf, off - stub_size);
        if (n == 0) break;
        try of.writePositionalAll(io, hasher_peek(&hasher, rbuf[0..n]), off);
        off += n;
    }
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    var footer: [56]u8 = undefined;
    @memcpy(footer[0..8], "NEOFPKG1");
    std.mem.writeInt(u64, footer[8..16], stub_size, .little);
    std.mem.writeInt(u64, footer[16..24], payload_size, .little);
    @memcpy(footer[24..56], &digest);
    try of.writePositionalAll(io, &footer, stub_size + payload_size);
    std.debug.print("[setup] {s} = stub {d} + payload {d} + footer\n", .{ out_path, stub_size, payload_size });
    _ = alloc;
}

fn hasher_peek(h: *std.crypto.hash.sha2.Sha256, data: []const u8) []const u8 {
    h.update(data);
    return data;
}

fn cmdUnpack(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !void {
    if (args.len < 3) return error.InvalidArgs;
    var a = try pkg.open(alloc, io, args[1], .{});
    defer a.deinit();
    _ = try pkg.extract(&a, io, args[2], null);
    std.debug.print("[unpack] {s} -> {s}: {d} entries\n", .{ args[1], args[2], a.entries.len });
}

fn cmdVersion(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !void {
    if (args.len < 4) return error.InvalidArgs;
    const build = try std.fmt.parseInt(u64, args[3], 10);
    const body = try std.fmt.allocPrint(alloc, "{{\"version\":\"{s}\",\"build\":{d}}}\n", .{ args[2], build });
    defer alloc.free(body);
    const f = try std.Io.Dir.cwd().createFile(io, args[1], .{});
    defer f.close(io);
    try f.writeStreamingAll(io, body);
}

pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);
    if (args.len < 2) {
        std.debug.print("{s}", .{usage});
        return error.InvalidArgs;
    }
    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "keygen")) {
        try cmdKeygen(alloc, io, args[1..]);
    } else if (std.mem.eql(u8, cmd, "sign")) {
        try cmdSign(alloc, io, args[1..]);
    } else if (std.mem.eql(u8, cmd, "pack")) {
        try cmdPack(alloc, io, args[1..]);
    } else if (std.mem.eql(u8, cmd, "make-installer")) {
        try cmdMakeInstaller(alloc, io, args[1..]);
    } else if (std.mem.eql(u8, cmd, "unpack")) {
        try cmdUnpack(alloc, io, args[1..]);
    } else if (std.mem.eql(u8, cmd, "version")) {
        try cmdVersion(alloc, io, args[1..]);
    } else {
        std.debug.print("{s}", .{usage});
        return error.InvalidArgs;
    }
}

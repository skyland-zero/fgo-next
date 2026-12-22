//! NFPKG01 archive: file index + solid XZ stream of concatenated file bytes.
//! Used by the self-extracting installer, the updater staging pipeline and tests.

const std = @import("std");

pub const magic = "NFPKG01\x00";
pub const version: u32 = 1;
pub const fixed_header_len: usize = 32;
pub const max_index_len: usize = 64 * 1024 * 1024;

pub const Entry = struct {
    path: []u8,
    size: u64,
    sha256: [32]u8,
};

pub const Archive = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    file: std.Io.File,
    entries: []Entry,
    data_offset: u64,
    uncompressed_total: u64,

    pub fn deinit(self: *Archive) void {
        self.file.close(self.io);
        for (self.entries) |e| self.allocator.free(e.path);
        self.allocator.free(self.entries);
        self.* = undefined;
    }
};

pub const OpenOptions = struct {
    /// Offset of the archive within the file (installer payloads are appended to the stub exe).
    offset: u64 = 0,
    /// If nonzero, only this many bytes may be read for the archive.
    max_len: ?u64 = null,
};

pub fn open(allocator: std.mem.Allocator, io: std.Io, path: []const u8, options: OpenOptions) !Archive {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    errdefer file.close(io);
    const st = try file.stat(io);
    if (st.size < options.offset + fixed_header_len) return error.InvalidArchive;
    if (options.max_len) |m| {
        if (st.size < options.offset + m) return error.InvalidArchive;
    }

    var hdr: [fixed_header_len]u8 = undefined;
    const got = try file.readPositionalAll(io, &hdr, options.offset);
    if (got != fixed_header_len) return error.InvalidArchive;
    if (!std.mem.eql(u8, hdr[0..8], magic)) return error.InvalidArchive;
    const ver = std.mem.readInt(u32, hdr[8..12], .little);
    if (ver != version) return error.UnsupportedArchiveVersion;
    const count = std.mem.readInt(u32, hdr[12..16], .little);
    const index_len_u64 = std.mem.readInt(u64, hdr[16..24], .little);
    const uncompressed_total = std.mem.readInt(u64, hdr[24..32], .little);
    if (index_len_u64 > max_index_len) return error.InvalidArchive;
    const index_len: usize = @intCast(index_len_u64);
    const data_offset = options.offset + fixed_header_len + index_len_u64;
    const file_end = if (options.max_len) |m| options.offset + m else st.size;
    if (data_offset > file_end) return error.InvalidArchive;

    const index_buf = try allocator.alloc(u8, index_len);
    defer allocator.free(index_buf);
    if (index_len > 0) {
        const igot = try file.readPositionalAll(io, index_buf, options.offset + fixed_header_len);
        if (igot != index_len) return error.InvalidArchive;
    }

    const entries = try allocator.alloc(Entry, count);
    var parsed: usize = 0;
    errdefer {
        for (entries[0..parsed]) |e| allocator.free(e.path);
        allocator.free(entries);
    }
    var pos: usize = 0;
    while (parsed < count) : (parsed += 1) {
        if (pos + 2 > index_buf.len) return error.InvalidArchive;
        const plen = std.mem.readInt(u16, index_buf[pos..][0..2], .little);
        pos += 2;
        if (plen == 0 or pos + plen + 8 + 32 > index_buf.len) return error.InvalidArchive;
        const entry_path = try allocator.dupe(u8, index_buf[pos .. pos + plen]);
        pos += plen;
        validateEntryPath(entry_path) catch {
            allocator.free(entry_path);
            return error.InvalidArchive;
        };
        const size = std.mem.readInt(u64, index_buf[pos..][0..8], .little);
        pos += 8;
        var sha: [32]u8 = undefined;
        @memcpy(&sha, index_buf[pos .. pos + 32]);
        pos += 32;
        entries[parsed] = .{ .path = entry_path, .size = size, .sha256 = sha };
    }
    if (pos != index_buf.len) return error.InvalidArchive;
    // Strictly increasing paths (sorted, unique).
    for (entries[1..], 1..) |e, i| {
        if (std.mem.order(u8, entries[i - 1].path, e.path) != .lt) return error.InvalidArchive;
    }

    return .{
        .allocator = allocator,
        .io = io,
        .file = file,
        .entries = entries,
        .data_offset = data_offset,
        .uncompressed_total = uncompressed_total,
    };
}

pub fn validateEntryPath(path: []const u8) !void {
    if (path.len == 0 or path.len > 240) return error.InvalidEntryPath;
    if (path[0] == '/' or path[0] == '\\') return error.InvalidEntryPath;
    if (std.mem.indexOfScalar(u8, path, '\\') != null) return error.InvalidEntryPath;
    if (std.mem.indexOfScalar(u8, path, ':') != null) return error.InvalidEntryPath;
    var it = std.mem.splitScalar(u8, path, '/');
    while (it.next()) |seg| {
        if (seg.len == 0 or std.mem.eql(u8, seg, ".") or std.mem.eql(u8, seg, "..")) return error.InvalidEntryPath;
    }
}

pub const ExtractProgress = struct {
    ctx: *anyopaque,
    cb: *const fn (ctx: *anyopaque, entries_done: usize, entries_total: usize, bytes_done: u64, bytes_total: u64) void,
};

/// Extracts all entries under dest_dir. Existing files are overwritten atomically (temp + rename).
/// Returns total number of extracted bytes.
pub fn extract(self: *Archive, io: std.Io, dest_dir: []const u8, progress: ?ExtractProgress) !u64 {
    try std.Io.Dir.cwd().createDirPath(io, dest_dir);

    var rbuf: [64 * 1024]u8 = undefined;
    var fr = self.file.reader(io, &rbuf);
    fr.pos = self.data_offset;
    var decomp = try std.compress.xz.Decompress.init(&fr.interface, self.allocator, &.{});
    defer decomp.deinit();

    var out_buf: [64 * 1024]u8 = undefined;
    var bytes_done: u64 = 0;
    const bytes_total = self.uncompressed_total;
    if (progress) |p| p.cb(p.ctx, 0, self.entries.len, 0, bytes_total);

    for (self.entries, 0..) |e, idx| {
        const rel = try allocatorToNativePath(self.allocator, e.path);
        defer self.allocator.free(rel);
        const full = try std.fs.path.join(self.allocator, &.{ dest_dir, rel });
        defer self.allocator.free(full);
        if (std.fs.path.dirname(full)) |parent| {
            try std.Io.Dir.cwd().createDirPath(io, parent);
        }
        const tmp = try std.fmt.allocPrint(self.allocator, "{s}.nftmp-{d}", .{ full, idx });
        defer self.allocator.free(tmp);
        var tmp_created = false;
        errdefer if (tmp_created) std.Io.Dir.cwd().deleteFile(io, tmp) catch {};
        {
            const tmp_file = try std.Io.Dir.cwd().createFile(io, tmp, .{ .truncate = true, .read = false });
            tmp_created = true;
            var closed = false;
            defer if (!closed) tmp_file.close(io);
            var hasher = std.crypto.hash.sha2.Sha256.init(.{});
            var left = e.size;
            while (left > 0) {
                const want: usize = @intCast(@min(left, out_buf.len));
                const n = decomp.reader.readSliceShort(out_buf[0..want]) catch return error.CorruptArchive;
                if (n == 0) return error.TruncatedArchive;
                try tmp_file.writeStreamingAll(io, out_buf[0..n]);
                hasher.update(out_buf[0..n]);
                left -= n;
            }
            var digest: [32]u8 = undefined;
            hasher.final(&digest);
            if (!std.mem.eql(u8, &digest, &e.sha256)) return error.ChecksumMismatch;
            tmp_file.close(io);
            closed = true;
        }
        // Replace destination (rename overwrites on Windows when destination exists? use delete + rename).
        std.Io.Dir.cwd().deleteFile(io, full) catch {};
        try std.Io.Dir.cwd().rename(tmp, std.Io.Dir.cwd(), full, io);
        tmp_created = false;
        bytes_done += e.size;
        if (progress) |p| p.cb(p.ctx, idx + 1, self.entries.len, bytes_done, bytes_total);
    }
    return bytes_done;
}

/// Converts a validated package path ('/' separated UTF-8) to the native separator path.
pub fn allocatorToNativePath(allocator: std.mem.Allocator, rel: []const u8) ![]u8 {
    const out = try allocator.dupe(u8, rel);
    if (std.fs.path.sep != '/') {
        for (out) |*ch| {
            if (ch.* == '/') ch.* = std.fs.path.sep;
        }
    }
    return out;
}

/// Incremental SHA-256 of a file.
pub fn hashFile(io: std.Io, path: []const u8) ![32]u8 {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var buf: [64 * 1024]u8 = undefined;
    var fr = file.reader(io, &buf);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    while (true) {
        const n = fr.interface.readSliceShort(buf[0..]) catch return error.ReadFailed;
        if (n == 0) break;
        hasher.update(buf[0..n]);
    }
    var out: [32]u8 = undefined;
    hasher.final(&out);
    return out;
}

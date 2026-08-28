//! Low-level libc externs and thin wrappers that aren't in std.posix in Zig 0.16.

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;

pub const c = std.c;
pub const fd_t = c.fd_t;

/// libc write(2). Returns bytes written or an error.
pub fn write(fd: fd_t, buf: []const u8) !usize {
    if (buf.len == 0) return 0;
    while (true) {
        const rc = c.write(fd, buf.ptr, buf.len);
        const e = posix.errno(rc);
        switch (e) {
            .SUCCESS => return @intCast(rc),
            .INTR => continue,
            else => return posix.unexpectedErrno(e),
        }
    }
}

/// Write the entire buffer, retrying on short writes.
pub fn writeAll(fd: fd_t, buf: []const u8) !void {
    var off: usize = 0;
    while (off < buf.len) {
        const n = try write(fd, buf[off..]);
        if (n == 0) return error.UnexpectedWriteZero;
        off += n;
    }
}

/// libc close(2).
extern "c" fn close(fd: fd_t) c_int;

pub fn closeFd(fd: fd_t) void {
    _ = close(fd);
}

/// libc getenv(2).
pub fn getenv(name: [:0]const u8) ?[:0]u8 {
    const ptr = c.getenv(name.ptr);
    if (ptr) |p| return std.mem.sliceTo(p, 0);
    return null;
}

// --- Clipboard via popen -------------------------------------------------

pub const FILE = opaque {};

extern "c" fn popen(command: [*:0]const u8, mode: [*:0]const u8) ?*FILE;
extern "c" fn pclose(stream: *FILE) c_int;
extern "c" fn fputs(s: [*:0]const u8, stream: *FILE) c_int;

/// Pipe `text` into a shell command (e.g. "pbcopy"). Returns success/failure.
pub fn pipeIntoCommand(allocator: std.mem.Allocator, command: []const u8, text: []const u8) bool {
    // Build a null-terminated command string.
    const cmd_z = allocator.dupeZ(u8, command) catch return false;
    defer allocator.free(cmd_z);

    const f = popen(cmd_z.ptr, "w") orelse return false;
    defer _ = pclose(f);

    // fputs needs a null-terminated string; build one for text.
    const text_z = allocator.dupeZ(u8, text) catch return false;
    defer allocator.free(text_z);
    _ = fputs(text_z.ptr, f);
    return true;
}

/// Open a pipe to a shell command in read mode. Returns the FILE* or null.
pub fn popenRead(allocator: std.mem.Allocator, command: []const u8) ?*FILE {
    const cmd_z = allocator.dupeZ(u8, command) catch return null;
    defer allocator.free(cmd_z);
    return popen(cmd_z.ptr, "r");
}

/// Close a pipe opened by popenRead.
pub fn pcloseFile(f: *FILE) void {
    _ = pclose(f);
}

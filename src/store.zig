//! JSON persistence for saved URL patterns.
//!
//! Mirrors linksy.sh's localStorage (key "url-designer.routes") which stores
//! an array of { id, pattern } objects. We persist to a JSON file under the
//! user's config directory (~/.config/linksy/routes.json).

const std = @import("std");
const sys = @import("sys.zig");

pub const Route = struct {
    id: []const u8,
    pattern: []const u8,
};

/// Resolve the config directory path: ~/.config/linksy (honoring $HOME).
pub fn configDir(allocator: std.mem.Allocator) ![]u8 {
    const home = sys.getenv("HOME") orelse return error.NoHome;
    return std.fmt.allocPrint(allocator, "{s}/.config/linksy", .{home});
}

/// Resolve the full path to the routes JSON file.
pub fn routesPath(allocator: std.mem.Allocator) ![]u8 {
    const dir = try configDir(allocator);
    defer allocator.free(dir);
    return std.fmt.allocPrint(allocator, "{s}/routes.json", .{dir});
}

/// Ensure the config directory exists (mkdir -p ~/.config/linksy).
pub fn ensureDir(allocator: std.mem.Allocator) !void {
    const dir = try configDir(allocator);
    defer allocator.free(dir);
    const dir_z = try allocator.dupeZ(u8, dir);
    defer allocator.free(dir_z);
    // mkdir returns -1 if it already exists; ignore EEXIST.
    _ = std.c.mkdir(dir_z.ptr, 0o755);
}

/// Load routes from the JSON file. Returns an owned slice of Route whose
/// id/pattern strings are owned by the arena allocator (live until arena
/// is deinitialized). The caller must keep the arena alive.
pub fn load(arena: std.mem.Allocator) ![]Route {
    const allocator = arena;
    const path = try routesPath(allocator);
    const fd = std.posix.openat(
        std.posix.AT.FDCWD,
        path,
        .{ .ACCMODE = .RDONLY },
        0,
    ) catch return &[_]Route{}; // no file = empty list
    defer sys.closeFd(fd);

    // Buffer lives in the arena — parsed strings may point into it.
    var buf: std.ArrayList(u8) = .empty;
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = std.posix.read(fd, &chunk) catch break;
        if (n == 0) break;
        try buf.appendSlice(allocator, chunk[0..n]);
    }

    if (buf.items.len == 0) return &[_]Route{};

    const routes = std.json.parseFromSliceLeaky([]Route, allocator, buf.items, .{
        .ignore_unknown_fields = true,
    }) catch return &[_]Route{};
    return routes;
}

/// Save routes to the JSON file as an array of {id, pattern} objects.
pub fn save(allocator: std.mem.Allocator, routes: []const Route) !void {
    try ensureDir(allocator);
    const path = try routesPath(allocator);
    defer allocator.free(path);

    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(allocator);
    try buf.appendSlice(allocator, "[");
    for (routes, 0..) |r, i| {
        if (i > 0) try buf.appendSlice(allocator, ",");
        try buf.appendSlice(allocator, "{\"id\":");
        try writeJsonString(&buf, allocator, r.id);
        try buf.appendSlice(allocator, ",\"pattern\":");
        try writeJsonString(&buf, allocator, r.pattern);
        try buf.appendSlice(allocator, "}");
    }
    try buf.appendSlice(allocator, "]");

    // Write atomically: write to temp file, then rename.
    const tmp_path = try std.fmt.allocPrint(allocator, "{s}.tmp", .{path});
    defer allocator.free(tmp_path);
    const fd = try std.posix.openat(
        std.posix.AT.FDCWD,
        tmp_path,
        .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true },
        0o644,
    );
    defer sys.closeFd(fd);
    try sys.writeAll(fd, buf.items);

    const path_z = try allocator.dupeZ(u8, path);
    defer allocator.free(path_z);
    const tmp_z = try allocator.dupeZ(u8, tmp_path);
    defer allocator.free(tmp_z);
    _ = std.c.rename(tmp_z.ptr, path_z.ptr);
}

/// Write a JSON-escaped string with surrounding quotes into buf.
fn writeJsonString(buf: *std.ArrayList(u8), allocator: std.mem.Allocator, s: []const u8) !void {
    try buf.append(allocator, '"');
    for (s) |ch| {
        switch (ch) {
            '"' => try buf.appendSlice(allocator, "\\\""),
            '\\' => try buf.appendSlice(allocator, "\\\\"),
            '\n' => try buf.appendSlice(allocator, "\\n"),
            '\r' => try buf.appendSlice(allocator, "\\r"),
            '\t' => try buf.appendSlice(allocator, "\\t"),
            0x00...0x08, 0x0b, 0x0c, 0x0e...0x1f => {
                try buf.print(allocator, "\\u{x:0>4}", .{ch});
            },
            else => try buf.append(allocator, ch),
        }
    }
    try buf.append(allocator, '"');
}

/// Generate a unique ID, similar to crypto.randomUUID() in the web app.
pub fn genId(allocator: std.mem.Allocator) ![]u8 {
    const pid = std.c.getpid();
    next_counter += 1;
    return std.fmt.allocPrint(allocator, "rt-{x}-{x}", .{ pid, next_counter });
}

var next_counter: u64 = 0;

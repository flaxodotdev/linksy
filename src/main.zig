//! linksy — a CLI clone of linksy.sh (URL pattern designer), in Zig.
//!
//! Usage:
//!   linksy              interactive TUI (the main experience)
//!   linksy add <pat>    save a URL pattern non-interactively
//!   linksy list         list saved URL patterns (colorized)
//!   linksy copy         copy all routes as a prompt to the clipboard
//!   linksy clear        remove all saved routes
//!   linksy help         show usage
//!
//! Patterns are stored in ~/.config/linksy/routes.json as [{id, pattern}].

const std = @import("std");
const tok = @import("tokenizer.zig");
const theme = @import("theme.zig");
const term = @import("term.zig");
const store = @import("store.zig");
const clipboard = @import("clipboard.zig");
const sys = @import("sys.zig");
const tui = @import("tui.zig");

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;

    const args = try std.process.Args.toSlice(init.minimal.args, init.arena.allocator());

    if (args.len < 2) {
        try tui.run(allocator);
        return;
    }

    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "help") or std.mem.eql(u8, cmd, "--help") or std.mem.eql(u8, cmd, "-h")) {
        try printUsage();
        return;
    }
    if (std.mem.eql(u8, cmd, "add")) {
        if (args.len < 3) {
            try sys.writeAll(std.posix.STDERR_FILENO, "usage: linksy add <pattern>\n");
            std.process.exit(1);
        }
        try cmdAdd(allocator, args[2]);
        return;
    }
    if (std.mem.eql(u8, cmd, "list") or std.mem.eql(u8, cmd, "ls")) {
        try cmdList(allocator);
        return;
    }
    if (std.mem.eql(u8, cmd, "copy")) {
        try cmdCopy(allocator);
        return;
    }
    if (std.mem.eql(u8, cmd, "clear") or std.mem.eql(u8, cmd, "rm")) {
        try cmdClear(allocator);
        return;
    }
    try sys.writeAll(std.posix.STDERR_FILENO, "unknown command. try: linksy help\n");
    std.process.exit(1);
}

fn printUsage() !void {
    const usage =
        \\linksy — URL pattern designer (CLI clone of linksy.sh)
        \\
        \\USAGE
        \\  linksy                  interactive TUI (default)
        \\  linksy add <pattern>    save a URL pattern
        \\  linksy list             list saved patterns (colorized)
        \\  linksy copy             copy all routes as a prompt to clipboard
        \\  linksy clear            remove all saved routes
        \\  linksy help             show this help
        \\
        \\PATTERN SYNTAX (live syntax highlighting in the TUI)
        \\  /api/users              static segments       (normal)
        \\  /u/:id                  named param           (magenta)
        \\  /u/[id]                 bracket param         (magenta)
        \\  /u/[...slug]            catch-all             (blue)
        \\  /u/*rest                wildcard catch-all    (blue)
        \\  /s?q=hi&lang=en         query params          (amber)
        \\  /x#section              fragment              (dim)
        \\
        \\Routes are stored in ~/.config/linksy/routes.json
        \\
    ;
    try sys.writeAll(std.posix.STDOUT_FILENO, usage);
}

fn cmdAdd(allocator: std.mem.Allocator, raw: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const trimmed = std.mem.trim(u8, raw, &std.ascii.whitespace);
    if (trimmed.len == 0) {
        try sys.writeAll(std.posix.STDERR_FILENO, "empty pattern\n");
        std.process.exit(1);
    }

    // Ensure leading slash.
    var pattern: []const u8 = trimmed;
    if (pattern[0] != '/') {
        pattern = try std.fmt.allocPrint(arena.allocator(), "/{s}", .{pattern});
    } else {
        pattern = try arena.allocator().dupe(u8, pattern);
    }

    // Load existing routes to check for duplicates.
    const existing = try store.load(arena.allocator());
    for (existing) |r| {
        if (std.mem.eql(u8, r.pattern, pattern)) {
            try sys.writeAll(std.posix.STDOUT_FILENO, "already added\n");
            return;
        }
    }

    // Build the new routes list and save.
    var routes: std.ArrayList(store.Route) = .empty;
    defer {
        for (routes.items) |r| {
            allocator.free(r.id);
            allocator.free(r.pattern);
        }
        routes.deinit(allocator);
    }
    for (existing) |r| {
        try routes.append(allocator, .{
            .id = try allocator.dupe(u8, r.id),
            .pattern = try allocator.dupe(u8, r.pattern),
        });
    }
    const id = try store.genId(allocator);
    try routes.append(allocator, .{
        .id = id,
        .pattern = try allocator.dupe(u8, pattern),
    });
    try store.save(allocator, routes.items);

    try sys.writeAll(std.posix.STDOUT_FILENO, "saved: ");
    try sys.writeAll(std.posix.STDOUT_FILENO, pattern);
    try sys.writeAll(std.posix.STDOUT_FILENO, "\n");
}

fn cmdList(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const routes = try store.load(arena.allocator());
    const th = theme.detect();
    var out = term.Out.init(allocator);
    defer out.deinit();

    if (routes.len == 0) {
        try out.write("no saved routes. try: linksy add /api/users/:id\n");
        try out.flush();
        return;
    }
    for (routes, 0..) |r, i| {
        if (i > 0) try out.write("\n");
        try renderTokens(&out, th, r.pattern);
    }
    try out.write("\n");
    try out.flush();
}

fn cmdCopy(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const routes = try store.load(arena.allocator());
    if (routes.len == 0) {
        try sys.writeAll(std.posix.STDERR_FILENO, "no saved routes\n");
        std.process.exit(1);
    }
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(allocator);
    for (routes, 0..) |r, i| {
        if (i > 0) try buf.append(allocator, '\n');
        try buf.appendSlice(allocator, r.pattern);
    }
    try buf.appendSlice(allocator, clipboard.prompt_suffix);

    if (clipboard.copy(allocator, buf.items)) {
        try sys.writeAll(std.posix.STDOUT_FILENO, "copied prompt to clipboard\n");
    } else {
        try sys.writeAll(std.posix.STDOUT_FILENO, buf.items);
        try sys.writeAll(std.posix.STDOUT_FILENO, "\n(copied to stdout — no clipboard tool found)\n");
    }
}

fn cmdClear(allocator: std.mem.Allocator) !void {
    const path = try store.routesPath(allocator);
    defer allocator.free(path);
    const path_z = try allocator.dupeZ(u8, path);
    defer allocator.free(path_z);
    _ = std.c.unlink(path_z.ptr);
    try sys.writeAll(std.posix.STDOUT_FILENO, "cleared all routes\n");
}

fn renderTokens(out: *term.Out, th: theme.Theme, text: []const u8) !void {
    var tmp = std.heap.ArenaAllocator.init(out.allocator);
    defer tmp.deinit();
    const tokens = tok.tokenize(tmp.allocator(), text) catch return;
    for (tokens) |t| {
        const col = theme.colorFor(th, t.type);
        try out.print("\x1b[38;2;{d};{d};{d}m", .{ col.r, col.g, col.b });
        try out.write(t.text);
        try out.write(term.RESET);
    }
}

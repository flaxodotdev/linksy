//! Interactive TUI editor — a faithful CLI clone of linksy.sh's URL designer.
//!
//! Layout (top to bottom):
//!   header:   linksy/url/designer
//!   input:    live syntax-highlighted URL pattern being typed
//!   status:   hint or error message
//!   list:     saved routes (highlighted when browsing), [x] to delete
//!   footer:   copy prompt / quit hint
//!
//! Keys:
//!   Enter       save current input as a new route (matches web app)
//!   ↑ / ↓       browse saved routes (loads pattern into input)
//!   Shift+↑/↓   reorder the highlighted route up or down
//!   Escape      cancel browsing, restore original input
//!   x / Delete  delete the highlighted route
//!   c           copy all routes as a prompt to the clipboard
//!   q / Ctrl-C  quit

const std = @import("std");
const tok = @import("tokenizer.zig");
const theme = @import("theme.zig");
const term = @import("term.zig");
const store = @import("store.zig");
const clipboard = @import("clipboard.zig");
const sys = @import("sys.zig");

const Route = store.Route;

pub fn run(allocator: std.mem.Allocator) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const arena_alloc = arena.allocator();

    var routes: std.ArrayList(Route) = .empty;
    defer {
        for (routes.items) |r| {
            allocator.free(r.id);
            allocator.free(r.pattern);
        }
        routes.deinit(allocator);
    }

    const loaded = try store.load(arena_alloc);
    for (loaded) |r| {
        try routes.append(allocator, .{
            .id = try allocator.dupe(u8, r.id),
            .pattern = try allocator.dupe(u8, r.pattern),
        });
    }

    // Input line state.
    var input: std.ArrayList(u8) = .empty;
    defer input.deinit(allocator);
    // The "browse" index: null = not browsing, N = highlighting routes[N].
    var browse_idx: ?usize = null;
    // Saved input text before browsing started (for Escape restore).
    var saved_input: std.ArrayList(u8) = .empty;
    defer saved_input.deinit(allocator);

    var status: ?[]const u8 = null;
    var status_is_error = false;

    // Enter raw mode + alt screen.
    const raw = try term.RawMode.init();
    defer raw.deinit();

    const th = theme.detect();
    var out = term.Out.init(allocator);
    defer out.deinit();

    try out.write(term.ALT_SCREEN);
    try out.write(term.HIDE_CURSOR);
    try out.flush();

    var running = true;
    var read_buf: [256]u8 = undefined;

    while (running) {
        try render(&out, th, input.items, routes.items, browse_idx, status, status_is_error);
        try out.flush();

        const n = try term.readInput(&read_buf);
        if (n == 0) continue;

        // Reset transient status on any input.
        status = null;
        status_is_error = false;

        try handleInput(
            read_buf[0..n],
            &input,
            &saved_input,
            &routes,
            &browse_idx,
            &status,
            &status_is_error,
            &running,
            allocator,
        );
    }

    try out.write(term.SHOW_CURSOR);
    try out.write(term.NORMAL_SCREEN);
    try out.flush();
}

fn render(
    out: *term.Out,
    th: theme.Theme,
    input_text: []const u8,
    routes: []const Route,
    browse_idx: ?usize,
    status: ?[]const u8,
    status_is_error: bool,
) !void {
    try out.write(term.CLEAR_SCREEN);

    // Header: linksy/url/designer
    try out.write("\x1b[1;1H");
    try fg(out, th.foreground);
    try out.write("linksy");
    try fg(out, th.query);
    try out.write("/");
    try fg(out, th.foreground);
    try out.write("url");
    try fg(out, th.query);
    try out.write("/");
    try fg(out, th.foreground);
    try out.write("designer");
    try out.write(term.RESET);

    // Input line with live syntax highlighting.
    try out.write("\x1b[3;1H");
    if (input_text.len == 0) {
        // Placeholder: /type-your-path (dim, like the web app).
        try fg(out, th.foreground_faint);
        try out.write(term.DIM);
        try out.write("/type-your-path");
        try out.write(term.RESET);
    } else {
        try renderTokens(out, th, input_text);
    }

    // Status line.
    try out.write("\x1b[4;1H");
    if (status) |s| {
        if (status_is_error) {
            try fg(out, th.destructive);
        } else {
            try fg(out, th.query);
        }
        try out.write(s);
        try out.write(term.RESET);
    } else if (input_text.len > 0 and std.mem.trim(u8, input_text, &std.ascii.whitespace).len > 0) {
        try fg(out, th.foreground_faint);
        try out.write("press enter");
        try out.write(term.RESET);
    }

    // Saved routes list.
    var row: usize = 6;
    for (routes, 0..) |r, i| {
        try out.print("\x1b[{d};1H", .{row});
        const highlighted = (browse_idx != null and browse_idx.? == i);
        if (highlighted) {
            try bg(out, th.muted);
            try out.write(" ");
            try renderTokens(out, th, r.pattern);
            try out.write(" ");
            try fg(out, th.destructive);
            try out.write("[x]");
            try out.write(term.RESET);
        } else {
            try out.write("  ");
            try renderTokens(out, th, r.pattern);
            try out.write(" ");
            try fg(out, th.foreground_faint);
            try out.write(term.DIM);
            try out.write("[x]");
            try out.write(term.RESET);
        }
        row += 1;
    }

    // Footer: copy prompt / quit hint.
    try out.print("\x1b[{d};1H", .{row + 1});
    try fg(out, th.foreground_faint);
    if (routes.len > 0) {
        try out.write("c copy prompt   x delete   ↑↓ browse   shift+↑↓ reorder   q quit");
    } else {
        try out.write("type a URL pattern and press enter   q quit");
    }
    try out.write(term.RESET);
}

fn renderTokens(out: *term.Out, th: theme.Theme, text: []const u8) !void {
    var tmp = std.heap.ArenaAllocator.init(out.allocator);
    defer tmp.deinit();
    const tokens = tok.tokenize(tmp.allocator(), text) catch return;
    for (tokens) |t| {
        const col = theme.colorFor(th, t.type);
        try fg(out, col);
        try out.write(t.text);
        try out.write(term.RESET);
    }
}

fn fg(out: *term.Out, c: theme.Color) !void {
    try out.print("\x1b[38;2;{d};{d};{d}m", .{ c.r, c.g, c.b });
}

fn bg(out: *term.Out, c: theme.Color) !void {
    try out.print("\x1b[48;2;{d};{d};{d}m", .{ c.r, c.g, c.b });
}

fn handleInput(
    data: []const u8,
    input: *std.ArrayList(u8),
    saved_input: *std.ArrayList(u8),
    routes: *std.ArrayList(Route),
    browse_idx: *?usize,
    status: *?[]const u8,
    status_is_error: *bool,
    running: *bool,
    allocator: std.mem.Allocator,
) !void {
    if (data.len == 0) return;

    // Escape sequence: \x1b[...
    if (data[0] == 0x1b) {
        if (data.len >= 3 and data[1] == '[') {
            // Shift+Up / Shift+Down: \x1b[1;2A / \x1b[1;2B — reorder route.
            if (data.len >= 5 and data[2] == '1' and data[3] == ';' and data[4] == '2') {
                switch (data[5]) {
                    'A' => { // Shift+Up
                        try moveRoute(routes, browse_idx, -1, allocator);
                        return;
                    },
                    'B' => { // Shift+Down
                        try moveRoute(routes, browse_idx, 1, allocator);
                        return;
                    },
                    else => return,
                }
            }
            switch (data[2]) {
                'A' => { // Up
                    try moveBrowse(routes.items, browse_idx, -1, input, saved_input, allocator);
                    return;
                },
                'B' => { // Down
                    try moveBrowse(routes.items, browse_idx, 1, input, saved_input, allocator);
                    return;
                },
                'C', 'D' => return, // Right/Left: ignore
                else => return,
            }
        }
        // Plain Escape: cancel browsing.
        if (browse_idx.* != null) {
            input.clearRetainingCapacity();
            try input.appendSlice(allocator, saved_input.items);
            browse_idx.* = null;
        }
        return;
    }

    // Ctrl-C (0x03): quit.
    if (data[0] == 0x03) {
        running.* = false;
        return;
    }

    // Control characters we handle specially when browsing.
    if (browse_idx.* != null) {
        switch (data[0]) {
            'x', 'X' => {
                const idx = browse_idx.*.?;
                const removed = routes.orderedRemove(idx);
                allocator.free(removed.id);
                allocator.free(removed.pattern);
                try store.save(allocator, routes.items);
                if (routes.items.len == 0) {
                    browse_idx.* = null;
                } else if (browse_idx.*.? >= routes.items.len) {
                    browse_idx.* = routes.items.len - 1;
                }
                if (browse_idx.*) |bi| {
                    input.clearRetainingCapacity();
                    try input.appendSlice(allocator, routes.items[bi].pattern);
                }
                return;
            },
            'c', 'C' => {
                try copyPrompt(allocator, routes.items, status);
                return;
            },
            'q', 'Q' => {
                running.* = false;
                return;
            },
            else => {
                // Any other key: exit browse mode and treat as input.
                browse_idx.* = null;
            },
        }
    }

    // Enter: save the pattern.
    if (data[0] == '\r' or data[0] == '\n') {
        try savePattern(input, routes, status, status_is_error, allocator);
        return;
    }

    // Printable ASCII (0x20-0x7e): append to input.
    if (data[0] >= 0x20 and data[0] <= 0x7e) {
        try input.appendSlice(allocator, data);
        return;
    }

    // Backspace (0x7f or 0x08): remove last byte.
    if (data[0] == 0x7f or data[0] == 0x08) {
        if (input.items.len > 0) {
            _ = input.pop();
        }
        return;
    }

    // Ctrl-U (0x15): clear entire input line.
    if (data[0] == 0x15) {
        input.clearRetainingCapacity();
        browse_idx.* = null;
        return;
    }
}

fn moveBrowse(
    routes: []const Route,
    browse_idx: *?usize,
    dir: i32,
    input: *std.ArrayList(u8),
    saved_input: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
) !void {
    if (routes.len == 0) return;
    if (browse_idx.* == null) {
        saved_input.clearRetainingCapacity();
        try saved_input.appendSlice(allocator, input.items);
        browse_idx.* = if (dir > 0) 0 else routes.len - 1;
    } else {
        const cur = browse_idx.*.?;
        var next_i: i64 = @as(i64, @intCast(cur)) + dir;
        if (next_i < 0) {
            input.clearRetainingCapacity();
            try input.appendSlice(allocator, saved_input.items);
            browse_idx.* = null;
            return;
        }
        if (next_i >= @as(i64, @intCast(routes.len))) next_i = @intCast(routes.len - 1);
        browse_idx.* = @intCast(next_i);
    }
    if (browse_idx.*) |bi| {
        input.clearRetainingCapacity();
        try input.appendSlice(allocator, routes[bi].pattern);
    }
}

fn moveRoute(
    routes: *std.ArrayList(Route),
    browse_idx: *?usize,
    dir: i32,
    allocator: std.mem.Allocator,
) !void {
    if (routes.items.len < 2) return;
    if (browse_idx.* == null) return;
    const cur = browse_idx.*.?;
    const next_i: i64 = @as(i64, @intCast(cur)) + dir;
    if (next_i < 0 or next_i >= @as(i64, @intCast(routes.items.len))) return;
    const ni: usize = @intCast(next_i);
    // Swap the two routes.
    const tmp = routes.items[cur];
    routes.items[cur] = routes.items[ni];
    routes.items[ni] = tmp;
    // Follow the moved route.
    browse_idx.* = ni;
    try store.save(allocator, routes.items);
}

fn savePattern(
    input: *std.ArrayList(u8),
    routes: *std.ArrayList(Route),
    status: *?[]const u8,
    status_is_error: *bool,
    allocator: std.mem.Allocator,
) !void {
    const trimmed = std.mem.trim(u8, input.items, &std.ascii.whitespace);
    if (trimmed.len == 0) return;

    // Ensure leading slash (like the web app).
    var pattern: []const u8 = trimmed;
    if (pattern[0] != '/') {
        pattern = try std.fmt.allocPrint(allocator, "/{s}", .{pattern});
    } else {
        pattern = try allocator.dupe(u8, pattern);
    }
    defer allocator.free(pattern);

    // Check for duplicates.
    for (routes.items) |r| {
        if (std.mem.eql(u8, r.pattern, pattern)) {
            status.* = "already added";
            status_is_error.* = true;
            return;
        }
    }

    // Generate ID and save.
    const id = try store.genId(allocator);
    try routes.append(allocator, .{
        .id = id,
        .pattern = try allocator.dupe(u8, pattern),
    });
    try store.save(allocator, routes.items);

    input.clearRetainingCapacity();
}

fn copyPrompt(
    allocator: std.mem.Allocator,
    routes: []const Route,
    status: *?[]const u8,
) !void {
    if (routes.len == 0) return;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(allocator);
    for (routes, 0..) |r, i| {
        if (i > 0) try buf.append(allocator, '\n');
        try buf.appendSlice(allocator, r.pattern);
    }
    try buf.appendSlice(allocator, clipboard.prompt_suffix);

    if (clipboard.copy(allocator, buf.items)) {
        status.* = "copied prompt";
    } else {
        status.* = "copied to stdout (no clipboard)";
    }
}

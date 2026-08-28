//! Terminal raw-mode and ANSI escape code helpers for Zig 0.16.
//!
//! Uses std.posix.tcgetattr/tcsetattr (available in 0.16) and the packed-struct
//! termios flags. All I/O goes through libc via sys.zig.

const std = @import("std");
const posix = std.posix;
const sys = @import("sys.zig");

pub const stdin_fd = posix.STDIN_FILENO;
pub const stdout_fd = posix.STDOUT_FILENO;
pub const stderr_fd = posix.STDERR_FILENO;

/// Saves the original termios on init and restores it on deinit.
pub const RawMode = struct {
    original: posix.termios,

    /// Enter raw mode on stdin. Call `deinit` to restore.
    pub fn init() !RawMode {
        const original = try posix.tcgetattr(stdin_fd);
        var raw = original;

        // Disable input flags: no break (BRKINT), no CR->NL (ICRNL), no XON flow
        // control (IXON). These match the original linksy input expectations.
        raw.iflag.BRKINT = false;
        raw.iflag.ICRNL = false;
        raw.iflag.IXON = false;

        // Disable output processing — we emit our own escape codes.
        raw.oflag.OPOST = false;

        // Disable canonical mode (ICANON), echo (ECHO), signal generation (ISIG),
        // and extended input processing (IEXTEN).
        raw.lflag.ECHO = false;
        raw.lflag.ICANON = false;
        raw.lflag.ISIG = false;
        raw.lflag.IEXTEN = false;

        // Set character-at-a-time reads with a 100ms timeout (VTIME=1, VMIN=0).
        // This lets us poll for keypresses without blocking.
        raw.cc[@intFromEnum(posix.V.MIN)] = 0;
        raw.cc[@intFromEnum(posix.V.TIME)] = 1;

        try posix.tcsetattr(stdin_fd, .NOW, raw);
        return .{ .original = original };
    }

    /// Restore the original terminal settings.
    pub fn deinit(self: RawMode) void {
        posix.tcsetattr(stdin_fd, .NOW, self.original) catch {};
    }
};

// --- ANSI escape sequences -----------------------------------------------

pub const RESET = "\x1b[0m";
pub const HIDE_CURSOR = "\x1b[?25l";
pub const SHOW_CURSOR = "\x1b[?25h";
pub const CLEAR_SCREEN = "\x1b[2J";
pub const CLEAR_LINE = "\x1b[2K";
pub const ALT_SCREEN = "\x1b[?1049h";
pub const NORMAL_SCREEN = "\x1b[?1049l";

pub fn moveCursor(writer: anytype, row: usize, col: usize) !void {
    try writer.print("\x1b[{d};{d}H", .{ row + 1, col + 1 });
}

/// Write a 24-bit foreground color escape: \x1b[38;2;R;G;Bm
pub fn fgColor(writer: anytype, r: u8, g: u8, b: u8) !void {
    try writer.print("\x1b[38;2;{d};{d};{d}m", .{ r, g, b });
}

/// Write a 24-bit background color escape: \x1b[48;2;R;G;Bm
pub fn bgColor(writer: anytype, r: u8, g: u8, b: u8) !void {
    try writer.print("\x1b[48;2;{d};{d};{d}m", .{ r, g, b });
}

/// Dim/faint style: \x1b[2m
pub const DIM = "\x1b[2m";
pub const BOLD = "\x1b[1m";

// --- Output buffer --------------------------------------------------------

/// A simple write buffer for stdout. Accumulates bytes, flushes on demand.
pub const Out = struct {
    buf: std.ArrayList(u8),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) Out {
        return .{ .buf = .empty, .allocator = allocator };
    }

    pub fn deinit(self: *Out) void {
        self.buf.deinit(self.allocator);
    }

    pub fn write(self: *Out, s: []const u8) !void {
        try self.buf.appendSlice(self.allocator, s);
    }

    pub fn print(self: *Out, comptime fmt: []const u8, args: anytype) !void {
        try self.buf.print(self.allocator, fmt, args);
    }

    pub fn flush(self: *Out) !void {
        if (self.buf.items.len > 0) {
            try sys.writeAll(stdout_fd, self.buf.items);
            self.buf.clearRetainingCapacity();
        }
    }
};

// --- Input reading -------------------------------------------------------

/// Read up to `buf.len` bytes from stdin (non-blocking in raw mode due to
/// VTIME). Returns the number of bytes read (0 = no input).
pub fn readInput(buf: []u8) !usize {
    if (buf.len == 0) return 0;
    while (true) {
        const n = posix.read(stdin_fd, buf) catch |err| switch (err) {
            error.WouldBlock => return 0,
            else => return err,
        };
        return n;
    }
}

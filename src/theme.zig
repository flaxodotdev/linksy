//! linksy.sh theme colors, extracted from the site's CSS.
//!
//! The site defines these CSS custom properties (light + dark):
//!   --background:#fff   --foreground:#131310  --primary:#0075ef  --query:#ff0075
//!   --signal:#d39900    --muted-foreground:#64635e  --destructive:#cc2827
//! Dark mode:
//!   --background:#000   --foreground:#ededeb  --primary:#2393ff  --query:#ff5a8b
//!   --signal:#f9d100    --muted-foreground:#86857f  --destructive:#f0574e
//!
//! Token -> CSS class -> color:
//!   punct      -> foreground/30   (dim)
//!   static     -> foreground      (normal)
//!   param      -> query           (pink/magenta)
//!   catchall   -> primary         (blue)
//!   querykey   -> signal          (amber)
//!   queryvalue -> signal/60       (dim amber)
//!   fragment   -> foreground/40   (very dim)

const std = @import("std");
const tok = @import("tokenizer.zig");
const sys = @import("sys.zig");

pub const Color = struct {
    r: u8,
    g: u8,
    b: u8,

    pub fn rgb(self: Color) [3]u8 {
        return .{ self.r, self.g, self.b };
    }
};

pub const Theme = struct {
    background: Color,
    foreground: Color,
    foreground_dim: Color,
    foreground_faint: Color,
    primary: Color,
    query: Color,
    signal: Color,
    signal_dim: Color,
    muted: Color,
    destructive: Color,
};

pub const light: Theme = .{
    .background = .{ .r = 0xff, .g = 0xff, .b = 0xff },
    .foreground = .{ .r = 0x13, .g = 0x13, .b = 0x10 },
    .foreground_dim = .{ .r = 0x8a, .g = 0x8a, .b = 0x84 }, // foreground @ 30%
    .foreground_faint = .{ .r = 0x9c, .g = 0x9c, .b = 0x96 }, // foreground @ 40%
    .primary = .{ .r = 0x00, .g = 0x75, .b = 0xef },
    .query = .{ .r = 0xff, .g = 0x00, .b = 0x75 },
    .signal = .{ .r = 0xd3, .g = 0x99, .b = 0x00 },
    .signal_dim = .{ .r = 0xe3, .g = 0xb0, .b = 0x4d }, // signal @ 60%
    .muted = .{ .r = 0xdc, .g = 0xdc, .b = 0xd9 },
    .destructive = .{ .r = 0xcc, .g = 0x28, .b = 0x27 },
};

pub const dark: Theme = .{
    .background = .{ .r = 0x00, .g = 0x00, .b = 0x00 },
    .foreground = .{ .r = 0xed, .g = 0xed, .b = 0xeb },
    .foreground_dim = .{ .r = 0x76, .g = 0x76, .b = 0x72 },
    .foreground_faint = .{ .r = 0x88, .g = 0x88, .b = 0x84 },
    .primary = .{ .r = 0x23, .g = 0x93, .b = 0xff },
    .query = .{ .r = 0xff, .g = 0x5a, .b = 0x8b },
    .signal = .{ .r = 0xf9, .g = 0xd1, .b = 0x00 },
    .signal_dim = .{ .r = 0xb8, .g = 0x99, .b = 0x33 },
    .muted = .{ .r = 0x22, .g = 0x22, .b = 0x20 },
    .destructive = .{ .r = 0xf0, .g = 0x57, .b = 0x4e },
};

/// Map a token type to its theme color.
pub fn colorFor(theme: Theme, t: tok.TokenType) Color {
    return switch (t) {
        .punct => theme.foreground_dim,
        .static => theme.foreground,
        .param => theme.query,
        .catchall => theme.primary,
        .querykey => theme.signal,
        .queryvalue => theme.signal_dim,
        .fragment => theme.foreground_faint,
    };
}

/// Detect dark background via the COLORFGBG env var or default to dark.
pub fn detect() Theme {
    if (sys.getenv("COLORFGBG")) |val| {
        if (std.mem.indexOfScalar(u8, val, ';')) |i| {
            const bg_str = std.mem.trim(u8, val[i + 1 ..], &std.ascii.whitespace);
            const bg = std.fmt.parseInt(u8, bg_str, 10) catch return dark;
            // 0 = black, 7 = light gray; treat 0-6 as dark.
            if (bg <= 6) return dark;
            return light;
        }
    }
    // No info: dark is the safe default for a terminal app.
    return dark;
}

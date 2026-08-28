//! Clipboard support — replicates linksy.sh's "copy prompt" button.
//!
//! The web app uses `navigator.clipboard.writeText(text)`. In the CLI we pipe
//! to the platform's clipboard command via popen:
//!   macOS:   pbcopy
//!   Linux:   xclip -selection clipboard (or xsel)
//!   Wayland: wl-copy
//!
//! We also print the text to stdout as a fallback so it's always available.

const std = @import("std");
const sys = @import("sys.zig");

/// The prompt text appended after the patterns, matching the web app exactly:
///   navigator.clipboard.writeText(patterns.join("\n") + "\n\nimplement these URL contracts in the app")
pub const prompt_suffix = "\n\nimplement these URL contracts in the app";

/// Detect the best clipboard command for the current platform.
fn clipboardCommand(allocator: std.mem.Allocator) ?[]const u8 {
    const cmd = switch (@import("builtin").os.tag) {
        .macos, .ios, .maccatalyst, .tvos, .watchos, .visionos => "pbcopy",
        .linux => blk: {
            // Prefer wl-copy (Wayland), then xclip, then xsel.
            if (commandExists(allocator, "wl-copy")) break :blk "wl-copy";
            if (commandExists(allocator, "xclip")) break :blk "xclip -selection clipboard";
            if (commandExists(allocator, "xsel")) break :blk "xsel --clipboard --input";
            break :blk null;
        },
        else => null,
    };
    return cmd;
}

/// Check if a command exists on PATH using `command -v`.
fn commandExists(allocator: std.mem.Allocator, name: []const u8) bool {
    const script = std.fmt.allocPrint(allocator, "command -v {s} >/dev/null 2>&1", .{name}) catch return false;
    defer allocator.free(script);
    const script_z = allocator.dupeZ(u8, script) catch return false;
    defer allocator.free(script_z);
    const f = sys.popenRead(allocator, script) orelse return false;
    sys.pcloseFile(f);
    return true;
}

/// Copy text to the system clipboard. Returns true on success. On failure,
/// the caller should fall back to printing the text.
pub fn copy(allocator: std.mem.Allocator, text: []const u8) bool {
    const cmd = clipboardCommand(allocator) orelse return false;
    return sys.pipeIntoCommand(allocator, cmd, text);
}

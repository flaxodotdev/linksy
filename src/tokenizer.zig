//! URL pattern tokenizer — a faithful port of linksy.sh's tokenizer.
//!
//! The original web app parses a URL pattern string into typed, colorable tokens:
//!   /api/users/:id/[...slug]?q=1&lang=en#frag
//!   punct  static  param catchall  query          fragment
//!
//! Token text is a slice of the input string (tokens only split on delimiters,
//! so every token is a contiguous substring of the input). The caller must keep
//! the input alive for as long as the tokens are used.
//!
//! Token types and their linksy.sh theme color (from the site's CSS):
//!   punct     -> foreground/30  (dim)        "/"  "?"  "="  "&"  "#"
//!   static    -> foreground     (normal)     literal path segments
//!   param     -> query          (pink)       ":id"  "[id]"
//!   catchall  -> primary        (blue)       "*x"   "[...slug]"
//!   querykey  -> signal         (amber)      "q"
//!   queryvalue-> signal/60      (amber dim)  "1"
//!   fragment  -> foreground/40  (very dim)   after "#"

const std = @import("std");

pub const TokenType = enum {
    punct,
    static,
    param,
    catchall,
    querykey,
    queryvalue,
    fragment,
};

pub const Token = struct {
    text: []const u8,
    type: TokenType,
};

pub const State = enum { path, qkey, qvalue };

/// Parse a URL pattern into tokens whose `text` slices into `input`.
/// Caller owns the returned slice; the text lives in `input` (not copied).
pub fn tokenize(allocator: std.mem.Allocator, input: []const u8) ![]Token {
    var tokens: std.ArrayList(Token) = .empty;
    errdefer tokens.deinit(allocator);

    var state: State = .path;
    // Start index of the current accumulating token within `input`.
    var tok_start: usize = 0;

    var i: usize = 0;
    while (i < input.len) : (i += 1) {
        const ch = input[i];
        if (ch == '#') {
            // Flush whatever was accumulating before the '#'.
            if (tok_start < i) {
                const text = input[tok_start..i];
                if (state == .path) {
                    try tokens.append(allocator, .{ .text = text, .type = classifyPath(text) });
                } else {
                    try tokens.append(allocator, .{ .text = text, .type = if (state == .qkey) .querykey else .queryvalue });
                }
            }
            try tokens.append(allocator, .{ .text = input[i .. i + 1], .type = .punct });
            const rest = input[i + 1 ..];
            if (rest.len > 0) {
                try tokens.append(allocator, .{ .text = rest, .type = .fragment });
            }
            return tokens.toOwnedSlice(allocator);
        }
        if (state == .path) {
            switch (ch) {
                '/' => {
                    if (tok_start < i) try tokens.append(allocator, .{ .text = input[tok_start..i], .type = classifyPath(input[tok_start..i]) });
                    try tokens.append(allocator, .{ .text = input[i .. i + 1], .type = .punct });
                    tok_start = i + 1;
                },
                '?' => {
                    if (tok_start < i) try tokens.append(allocator, .{ .text = input[tok_start..i], .type = classifyPath(input[tok_start..i]) });
                    try tokens.append(allocator, .{ .text = input[i .. i + 1], .type = .punct });
                    tok_start = i + 1;
                    state = .qkey;
                },
                else => {},
            }
        } else {
            switch (ch) {
                '=' => {
                    if (tok_start < i) try tokens.append(allocator, .{ .text = input[tok_start..i], .type = if (state == .qkey) .querykey else .queryvalue });
                    try tokens.append(allocator, .{ .text = input[i .. i + 1], .type = .punct });
                    tok_start = i + 1;
                    state = .qvalue;
                },
                '&' => {
                    if (tok_start < i) try tokens.append(allocator, .{ .text = input[tok_start..i], .type = if (state == .qkey) .querykey else .queryvalue });
                    try tokens.append(allocator, .{ .text = input[i .. i + 1], .type = .punct });
                    tok_start = i + 1;
                    state = .qkey;
                },
                else => {},
            }
        }
    }
    // Flush any trailing token.
    if (tok_start < input.len) {
        const text = input[tok_start..];
        if (state == .path) {
            try tokens.append(allocator, .{ .text = text, .type = classifyPath(text) });
        } else {
            try tokens.append(allocator, .{ .text = text, .type = if (state == .qkey) .querykey else .queryvalue });
        }
    }
    return tokens.toOwnedSlice(allocator);
}

fn classifyPath(text: []const u8) TokenType {
    if (std.mem.startsWith(u8, text, ":")) return .param;
    if (std.mem.startsWith(u8, text, "*")) return .catchall;
    if (std.mem.startsWith(u8, text, "[...") and std.mem.endsWith(u8, text, "]")) return .catchall;
    if (std.mem.startsWith(u8, text, "[") and std.mem.endsWith(u8, text, "]")) return .param;
    return .static;
}

test "tokenize static path" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, "/api/users");
    defer allocator.free(tokens);
    try std.testing.expectEqual(@as(usize, 4), tokens.len);
    try std.testing.expectEqual(TokenType.punct, tokens[0].type);
    try std.testing.expectEqualStrings("/", tokens[0].text);
    try std.testing.expectEqual(TokenType.static, tokens[1].type);
    try std.testing.expectEqualStrings("api", tokens[1].text);
    try std.testing.expectEqualStrings("/", tokens[2].text);
    try std.testing.expectEqualStrings("users", tokens[3].text);
}

test "tokenize param and catchall" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, "/u/:id/[...slug]/*rest");
    defer allocator.free(tokens);
    // / u / :id / [...slug] / *rest  = 8 tokens
    try std.testing.expectEqual(@as(usize, 8), tokens.len);
    try std.testing.expectEqualStrings(":id", tokens[3].text);
    try std.testing.expectEqual(TokenType.param, tokens[3].type);
    try std.testing.expectEqualStrings("[...slug]", tokens[5].text);
    try std.testing.expectEqual(TokenType.catchall, tokens[5].type);
    try std.testing.expectEqualStrings("*rest", tokens[7].text);
    try std.testing.expectEqual(TokenType.catchall, tokens[7].type);
}

test "tokenize bracket param" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, "/[id]");
    defer allocator.free(tokens);
    try std.testing.expectEqual(TokenType.param, tokens[1].type);
    try std.testing.expectEqualStrings("[id]", tokens[1].text);
}

test "tokenize query string" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, "/s?q=hi&lang=en");
    defer allocator.free(tokens);
    // / s ? q = hi & lang = en
    try std.testing.expectEqual(@as(usize, 10), tokens.len);
    try std.testing.expectEqual(TokenType.punct, tokens[2].type); // ?
    try std.testing.expectEqual(TokenType.querykey, tokens[3].type); // q
    try std.testing.expectEqualStrings("q", tokens[3].text);
    try std.testing.expectEqual(TokenType.queryvalue, tokens[5].type); // hi
    try std.testing.expectEqualStrings("hi", tokens[5].text);
    try std.testing.expectEqual(TokenType.punct, tokens[6].type); // &
    try std.testing.expectEqual(TokenType.querykey, tokens[7].type); // lang
    try std.testing.expectEqual(TokenType.queryvalue, tokens[9].type); // en
}

test "tokenize fragment" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, "/x#section-title");
    defer allocator.free(tokens);
    // / x # section-title
    try std.testing.expectEqual(@as(usize, 4), tokens.len);
    try std.testing.expectEqual(TokenType.punct, tokens[2].type);
    try std.testing.expectEqualStrings("#", tokens[2].text);
    try std.testing.expectEqual(TokenType.fragment, tokens[3].type);
    try std.testing.expectEqualStrings("section-title", tokens[3].text);
}

test "tokenize query then fragment" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, "/p?a=1#frag");
    defer allocator.free(tokens);
    // / p ? a = 1 # frag
    try std.testing.expectEqual(@as(usize, 8), tokens.len);
    try std.testing.expectEqual(TokenType.queryvalue, tokens[5].type);
    try std.testing.expectEqual(TokenType.punct, tokens[6].type);
    try std.testing.expectEqual(TokenType.fragment, tokens[7].type);
    try std.testing.expectEqualStrings("frag", tokens[7].text);
}

test "tokenize empty" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, "");
    defer allocator.free(tokens);
    try std.testing.expectEqual(@as(usize, 0), tokens.len);
}

test "tokenize bare param without slash" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, ":id");
    defer allocator.free(tokens);
    try std.testing.expectEqual(@as(usize, 1), tokens.len);
    try std.testing.expectEqual(TokenType.param, tokens[0].type);
}

test "tokenize consecutive slashes" {
    const allocator = std.testing.allocator;
    const tokens = try tokenize(allocator, "//");
    defer allocator.free(tokens);
    try std.testing.expectEqual(@as(usize, 2), tokens.len);
    try std.testing.expectEqual(TokenType.punct, tokens[0].type);
    try std.testing.expectEqual(TokenType.punct, tokens[1].type);
}

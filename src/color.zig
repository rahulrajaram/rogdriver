const std = @import("std");

pub const RGB = struct {
    r: u8,
    g: u8,
    b: u8,

    pub const black = RGB{ .r = 0, .g = 0, .b = 0 };
    pub const white = RGB{ .r = 255, .g = 255, .b = 255 };
    pub const red = RGB{ .r = 255, .g = 0, .b = 0 };
    pub const green = RGB{ .r = 0, .g = 255, .b = 0 };
    pub const blue = RGB{ .r = 0, .g = 0, .b = 255 };
};

const NamedColor = struct {
    name: []const u8,
    color: RGB,
};

const named_colors = [_]NamedColor{
    .{ .name = "red", .color = .{ .r = 255, .g = 0, .b = 0 } },
    .{ .name = "green", .color = .{ .r = 0, .g = 255, .b = 0 } },
    .{ .name = "blue", .color = .{ .r = 0, .g = 0, .b = 255 } },
    .{ .name = "white", .color = .{ .r = 255, .g = 255, .b = 255 } },
    .{ .name = "black", .color = .{ .r = 0, .g = 0, .b = 0 } },
    .{ .name = "yellow", .color = .{ .r = 255, .g = 255, .b = 0 } },
    .{ .name = "cyan", .color = .{ .r = 0, .g = 255, .b = 255 } },
    .{ .name = "magenta", .color = .{ .r = 255, .g = 0, .b = 255 } },
    .{ .name = "orange", .color = .{ .r = 255, .g = 165, .b = 0 } },
    .{ .name = "purple", .color = .{ .r = 128, .g = 0, .b = 128 } },
    .{ .name = "pink", .color = .{ .r = 255, .g = 105, .b = 180 } },
    .{ .name = "teal", .color = .{ .r = 0, .g = 128, .b = 128 } },
    .{ .name = "lime", .color = .{ .r = 0, .g = 255, .b = 0 } },
    .{ .name = "aqua", .color = .{ .r = 0, .g = 255, .b = 255 } },
    .{ .name = "coral", .color = .{ .r = 255, .g = 127, .b = 80 } },
    .{ .name = "gold", .color = .{ .r = 255, .g = 215, .b = 0 } },
};

pub const ParseError = error{
    InvalidColor,
};

/// Parse a color string. Accepts:
///   - Hex: "ff0000", "#ff0000", "FF0000", "#FF0000"
///   - Named: "red", "blue", "green", etc.
pub fn parseColor(input: []const u8) ParseError!RGB {
    if (input.len == 0) return ParseError.InvalidColor;

    // Try named color first (case-insensitive)
    for (named_colors) |nc| {
        if (eqlIgnoreCase(input, nc.name)) {
            return nc.color;
        }
    }

    // Try hex
    const hex = if (input[0] == '#') input[1..] else input;
    if (hex.len != 6) return ParseError.InvalidColor;

    const r = parseHexByte(hex[0..2]) orelse return ParseError.InvalidColor;
    const g = parseHexByte(hex[2..4]) orelse return ParseError.InvalidColor;
    const b = parseHexByte(hex[4..6]) orelse return ParseError.InvalidColor;

    return RGB{ .r = r, .g = g, .b = b };
}

fn parseHexByte(s: *const [2]u8) ?u8 {
    const hi = hexDigit(s[0]) orelse return null;
    const lo = hexDigit(s[1]) orelse return null;
    return (hi << 4) | lo;
}

fn hexDigit(c: u8) ?u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn eqlIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        if (toLower(ca) != toLower(cb)) return false;
    }
    return true;
}

fn toLower(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

test "parse hex color" {
    const c = try parseColor("ff8000");
    try std.testing.expectEqual(@as(u8, 255), c.r);
    try std.testing.expectEqual(@as(u8, 128), c.g);
    try std.testing.expectEqual(@as(u8, 0), c.b);
}

test "parse hex color with hash" {
    const c = try parseColor("#00FF00");
    try std.testing.expectEqual(@as(u8, 0), c.r);
    try std.testing.expectEqual(@as(u8, 255), c.g);
    try std.testing.expectEqual(@as(u8, 0), c.b);
}

test "parse named color" {
    const c = try parseColor("red");
    try std.testing.expectEqual(@as(u8, 255), c.r);
    try std.testing.expectEqual(@as(u8, 0), c.g);
    try std.testing.expectEqual(@as(u8, 0), c.b);
}

test "parse named color case insensitive" {
    const c = try parseColor("BLUE");
    try std.testing.expectEqual(@as(u8, 0), c.r);
    try std.testing.expectEqual(@as(u8, 0), c.g);
    try std.testing.expectEqual(@as(u8, 255), c.b);
}

test "invalid color" {
    try std.testing.expectError(ParseError.InvalidColor, parseColor("notacolor"));
    try std.testing.expectError(ParseError.InvalidColor, parseColor("xyz"));
    try std.testing.expectError(ParseError.InvalidColor, parseColor(""));
}

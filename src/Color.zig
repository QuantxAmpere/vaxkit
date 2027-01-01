//! An sRGB color with alpha, and its conversions.
const std = @import("std");

const Color = @This();

r: u8,
g: u8,
b: u8,
a: u8 = 255,

pub const black: Color = .{ .r = 0, .g = 0, .b = 0 };
pub const white: Color = .{ .r = 255, .g = 255, .b = 255 };

/// Accepts #rgb, #rrggbb and #rrggbbaa; the # is optional.
pub fn parse(text: []const u8) ?Color {
    const digits = std.mem.trimStart(u8, std.mem.trim(u8, text, " \t\"'"), "#");
    for (digits) |c| if (!std.ascii.isHex(c)) return null;
    switch (digits.len) {
        3 => {
            var full: [6]u8 = undefined;
            for (digits, 0..) |c, i| @memset(full[i * 2 ..][0..2], c);
            return parse(&full);
        },
        6, 8 => {
            var bytes: [4]u8 = .{ 0, 0, 0, 255 };
            _ = std.fmt.hexToBytes(&bytes, digits) catch return null;
            return .{ .r = bytes[0], .g = bytes[1], .b = bytes[2], .a = bytes[3] };
        },
        else => return null,
    }
}

pub const Hex = [9]u8;

/// #rrggbb
pub fn hex(self: Color, buffer: *Hex) []const u8 {
    return std.fmt.bufPrint(buffer, "#{x:0>2}{x:0>2}{x:0>2}", .{ self.r, self.g, self.b }) catch unreachable;
}

/// #rrggbbaa
pub fn hexAlpha(self: Color, buffer: *Hex) []const u8 {
    return std.fmt.bufPrint(buffer, "#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ self.r, self.g, self.b, self.a }) catch unreachable;
}

pub fn rgb(self: Color) [3]u8 {
    return .{ self.r, self.g, self.b };
}

pub fn withAlpha(self: Color, a: u8) Color {
    return .{ .r = self.r, .g = self.g, .b = self.b, .a = a };
}

/// `amount` = 0 is `self`, 1 is `other`.
pub fn mix(self: Color, other: Color, amount: f32) Color {
    return .{
        .r = lerp(self.r, other.r, amount),
        .g = lerp(self.g, other.g, amount),
        .b = lerp(self.b, other.b, amount),
        .a = self.a,
    };
}

fn lerp(from: u8, to: u8, amount: f32) u8 {
    const a: f32 = @floatFromInt(from);
    const b: f32 = @floatFromInt(to);
    return @intFromFloat(@round(a + (b - a) * amount));
}

pub fn isDark(self: Color) bool {
    const weighted = 299 * @as(u32, self.r) + 587 * @as(u32, self.g) + 114 * @as(u32, self.b);
    return weighted < 128_000;
}

/// Black or white, whichever reads better on `self`.
pub fn contrast(self: Color) Color {
    return if (self.isDark()) white else black;
}

/// Hue in degrees, saturation and lightness in percent.
pub const Hsl = struct { h: f32, s: f32, l: f32 };

pub fn toHsl(self: Color) Hsl {
    const r = @as(f32, @floatFromInt(self.r)) / 255;
    const g = @as(f32, @floatFromInt(self.g)) / 255;
    const b = @as(f32, @floatFromInt(self.b)) / 255;
    const max = @max(r, g, b);
    const min = @min(r, g, b);
    const delta = max - min;
    const l = (max + min) / 2;
    if (delta == 0) return .{ .h = 0, .s = 0, .l = l * 100 };
    const s = delta / (1 - @abs(2 * l - 1));
    const sector = if (max == r) @mod((g - b) / delta, 6) else if (max == g) (b - r) / delta + 2 else (r - g) / delta + 4;
    return .{ .h = sector * 60, .s = s * 100, .l = l * 100 };
}

pub fn fromHsl(hsl: Hsl, a: u8) Color {
    const s = hsl.s / 100;
    const l = hsl.l / 100;
    const chroma = (1 - @abs(2 * l - 1)) * s;
    const sector = @mod(hsl.h, 360) / 60;
    const x = chroma * (1 - @abs(@mod(sector, 2) - 1));
    const rgb_part: [3]f32 = switch (@as(u8, @intFromFloat(sector))) {
        0 => .{ chroma, x, 0 },
        1 => .{ x, chroma, 0 },
        2 => .{ 0, chroma, x },
        3 => .{ 0, x, chroma },
        4 => .{ x, 0, chroma },
        else => .{ chroma, 0, x },
    };
    const base = l - chroma / 2;
    return .{ .r = channel(rgb_part[0] + base), .g = channel(rgb_part[1] + base), .b = channel(rgb_part[2] + base), .a = a };
}

fn channel(value: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(value, 0, 1) * 255));
}

test "parse and print" {
    var buffer: Hex = undefined;
    try std.testing.expectEqualStrings("#d79921", parse("#d79921").?.hex(&buffer));
    try std.testing.expectEqualStrings("#aabbcc", parse("abc").?.hex(&buffer));
    try std.testing.expectEqualStrings("#11223344", parse("#11223344").?.hexAlpha(&buffer));
    try std.testing.expect(parse("#12") == null);
    try std.testing.expect(parse("nothex") == null);
}

test "HSL round trip" {
    var prng: std.Random.DefaultPrng = .init(1);
    for (0..500) |_| {
        const color: Color = .{ .r = prng.random().int(u8), .g = prng.random().int(u8), .b = prng.random().int(u8) };
        const back = fromHsl(color.toHsl(), 255);
        try std.testing.expect(@abs(@as(i16, color.r) - back.r) <= 1);
        try std.testing.expect(@abs(@as(i16, color.g) - back.g) <= 1);
        try std.testing.expect(@abs(@as(i16, color.b) - back.b) <= 1);
    }
}

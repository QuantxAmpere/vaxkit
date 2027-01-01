//! A picture that is drawn by the CPU, with smooth edges. Coordinates are pixels with the origin
//! in the top left corner; the center of the first pixel is at 0.5, 0.5. Whatever is outside of the
//! canvas is cut off.
const std = @import("std");
const Color = @import("Color.zig");

const Allocator = std.mem.Allocator;
const Canvas = @This();

width: u16 = 0,
height: u16 = 0,
/// Rows of pixels from top to bottom. The colors are not multiplied by alpha, as kitty expects.
pixels: []Color = &.{},
/// How much of each pixel the current shape covers. Zero outside of `drawShape`.
coverage: []u8 = &.{},

pub const Point = struct { x: f32, y: f32 };

pub fn deinit(self: *Canvas, gpa: Allocator) void {
    gpa.free(self.pixels);
    gpa.free(self.coverage);
    self.* = .{};
}

/// Empties the canvas, and changes its size if necessary.
pub fn reset(self: *Canvas, gpa: Allocator, width: u16, height: u16) !void {
    const count = @as(usize, width) * height;
    if (count != self.pixels.len) {
        const pixels = try gpa.alloc(Color, count);
        errdefer gpa.free(pixels);
        const coverage = try gpa.alloc(u8, count);
        gpa.free(self.pixels);
        gpa.free(self.coverage);
        self.pixels = pixels;
        self.coverage = coverage;
        @memset(coverage, 0);
    }
    self.width = width;
    self.height = height;
    @memset(self.pixels, .{ .r = 0, .g = 0, .b = 0, .a = 0 });
}

/// RGBA, 8 bits each.
pub fn bytes(self: *const Canvas) []const u8 {
    return std.mem.sliceAsBytes(self.pixels);
}

pub fn pixel(self: *const Canvas, x: usize, y: usize) Color {
    return self.pixels[y * self.width + x];
}

/// A rectangle with sharp edges, rounded to whole pixels.
pub fn fillRect(self: *Canvas, left: f32, top: f32, right: f32, bottom: f32, color: Color) void {
    const columns = span(@round(left), @round(right), self.width);
    const rows = span(@round(top), @round(bottom), self.height);
    for (rows.start..rows.end) |y| {
        for (self.pixels[y * self.width ..][columns.start..columns.end]) |*target| target.* = over(target.*, color, 255);
    }
}

/// A sharp vertical line, `width` pixels wide, e.g. for a grid.
pub fn vertical(self: *Canvas, x: f32, top: f32, bottom: f32, width: f32, color: Color) void {
    const left = @round(x - width / 2);
    self.fillRect(left, top, left + @max(1, @round(width)), bottom, color);
}

pub fn horizontal(self: *Canvas, y: f32, left: f32, right: f32, width: f32, color: Color) void {
    const top = @round(y - width / 2);
    self.fillRect(left, top, right, top + @max(1, @round(width)), color);
}

/// Connects the points with lines that have round ends. Where lines meet or cross, the color is
/// not applied twice.
pub fn polyline(self: *Canvas, points: []const Point, width: f32, color: Color) void {
    if (points.len == 0) return;
    var area: Area = .empty;
    if (points.len == 1) self.coverLine(points[0], points[0], width / 2, &area);
    for (points[1..], points[0 .. points.len - 1]) |to, from| self.coverLine(from, to, width / 2, &area);
    self.paintCoverage(area, color);
}

pub fn line(self: *Canvas, from: Point, to: Point, width: f32, color: Color) void {
    self.polyline(&.{ from, to }, width, color);
}

/// `dash` pixels of line, then the same amount of nothing.
pub fn dashed(self: *Canvas, from: Point, to: Point, width: f32, dash: f32, color: Color) void {
    const length = std.math.hypot(to.x - from.x, to.y - from.y);
    if (length == 0 or dash <= 0) return;
    const step: Point = .{ .x = (to.x - from.x) / length, .y = (to.y - from.y) / length };
    var area: Area = .empty;
    var at: f32 = 0;
    while (at < length) : (at += dash * 2) {
        const end = @min(at + dash, length);
        self.coverLine(
            .{ .x = from.x + step.x * at, .y = from.y + step.y * at },
            .{ .x = from.x + step.x * end, .y = from.y + step.y * end },
            width / 2,
            &area,
        );
    }
    self.paintCoverage(area, color);
}

pub fn disc(self: *Canvas, middle: Point, radius: f32, color: Color) void {
    var area: Area = .empty;
    self.coverLine(middle, middle, radius, &area);
    self.paintCoverage(area, color);
}

/// Fills everything between the line through the points and `bottom`. The points must go from left
/// to right. The color fades out towards the bottom.
pub fn areaBelow(self: *Canvas, points: []const Point, bottom: f32, color: Color) void {
    if (points.len < 2) return;
    const rows = span(0, bottom, self.height);
    for (points[1..], points[0 .. points.len - 1]) |to, from| {
        const columns = span(@round(from.x), @round(to.x), self.width);
        for (columns.start..columns.end) |x| {
            const amount = if (to.x == from.x) 0 else std.math.clamp((center(x) - from.x) / (to.x - from.x), 0, 1);
            const top = from.y + (to.y - from.y) * amount;
            if (top >= bottom) continue;
            const first: usize = @intFromFloat(std.math.clamp(@floor(top), 0, @as(f32, @floatFromInt(rows.end))));
            for (first..rows.end) |y| {
                const inside = std.math.clamp(center(y) - top + 0.5, 0, 1);
                const fade = std.math.clamp((bottom - center(y)) / (bottom - top), 0, 1);
                const target = &self.pixels[y * self.width + x];
                target.* = over(target.*, color, @intFromFloat(inside * fade * 255));
            }
        }
    }
}

fn center(index: usize) f32 {
    return @as(f32, @floatFromInt(index)) + 0.5;
}

const Span = struct { start: usize, end: usize };

/// The whole pixels from `from` to `to` that are on the canvas.
fn span(from: f32, to: f32, limit: u16) Span {
    const max: f32 = @floatFromInt(limit);
    if (!(from < to)) return .{ .start = 0, .end = 0 };
    return .{ .start = @intFromFloat(std.math.clamp(from, 0, max)), .end = @intFromFloat(std.math.clamp(to, 0, max)) };
}

/// The pixels that the current shape touched.
const Area = struct {
    columns: Span,
    rows: Span,

    const empty: Area = .{ .columns = .{ .start = std.math.maxInt(usize), .end = 0 }, .rows = .{ .start = std.math.maxInt(usize), .end = 0 } };

    fn add(self: *Area, columns: Span, rows: Span) void {
        if (columns.start >= columns.end or rows.start >= rows.end) return;
        self.columns = .{ .start = @min(self.columns.start, columns.start), .end = @max(self.columns.end, columns.end) };
        self.rows = .{ .start = @min(self.rows.start, rows.start), .end = @max(self.rows.end, rows.end) };
    }
};

/// Adds everything closer than `radius` to the line to the coverage.
fn coverLine(self: *Canvas, from: Point, to: Point, radius: f32, area: *Area) void {
    const reach = radius + 1;
    const d: Point = .{ .x = to.x - from.x, .y = to.y - from.y };
    const length_squared = d.x * d.x + d.y * d.y;
    const length = @sqrt(length_squared);
    const rows = span(@floor(@min(from.y, to.y) - reach), @ceil(@max(from.y, to.y) + reach), self.height);
    for (rows.start..rows.end) |y| {
        // Only the part of the row that is near the line, because long lines have large bounding boxes.
        var left = @min(from.x, to.x);
        var right = @max(from.x, to.x);
        if (@abs(d.y) > 0.001) {
            const at = from.x + (center(y) - from.y) * d.x / d.y;
            const spread = reach * length / @abs(d.y);
            left = @max(left, at - spread);
            right = @min(right, at + spread);
        }
        const columns = span(@floor(left - reach), @ceil(right + reach), self.width);
        area.add(columns, .{ .start = y, .end = y + 1 });
        for (columns.start..columns.end) |x| {
            const p: Point = .{ .x = center(x) - from.x, .y = center(y) - from.y };
            const amount = if (length_squared == 0) 0 else std.math.clamp((p.x * d.x + p.y * d.y) / length_squared, 0, 1);
            const distance = std.math.hypot(p.x - d.x * amount, p.y - d.y * amount);
            const covered: u8 = @intFromFloat(std.math.clamp(radius + 0.5 - distance, 0, 1) * 255);
            const target = &self.coverage[y * self.width + x];
            target.* = @max(target.*, covered);
        }
    }
}

/// Puts the color on everything that is covered, and clears the coverage for the next shape.
fn paintCoverage(self: *Canvas, area: Area, color: Color) void {
    if (area.rows.start >= area.rows.end) return;
    for (area.rows.start..area.rows.end) |y| {
        for (area.columns.start..area.columns.end) |x| {
            const covered = &self.coverage[y * self.width + x];
            if (covered.* == 0) continue;
            const target = &self.pixels[y * self.width + x];
            target.* = over(target.*, color, covered.*);
            covered.* = 0;
        }
    }
}

/// `amount` is how much of the pixel `above` covers, on top of its own alpha.
fn over(below: Color, above: Color, amount: u8) Color {
    const a = div255(@as(u32, above.a) * amount);
    if (a == 255 or below.a == 0) return above.withAlpha(@intCast(a));
    if (a == 0) return below;
    const rest = div255(@as(u32, below.a) * (255 - a));
    const total = a + rest;
    return .{
        .r = @intCast((above.r * a + below.r * rest + total / 2) / total),
        .g = @intCast((above.g * a + below.g * rest + total / 2) / total),
        .b = @intCast((above.b * a + below.b * rest + total / 2) / total),
        .a = @intCast(total),
    };
}

fn div255(value: u32) u32 {
    return (value + 127) / 255;
}

test polyline {
    const gpa = std.testing.allocator;
    var canvas: Canvas = .{};
    defer canvas.deinit(gpa);
    try canvas.reset(gpa, 40, 20);
    const red: Color = .{ .r = 255, .g = 0, .b = 0, .a = 128 };
    canvas.polyline(&.{ .{ .x = 5, .y = 10 }, .{ .x = 20, .y = 10 }, .{ .x = 35, .y = 10 } }, 4, red);
    try std.testing.expectEqual(red, canvas.pixel(10, 10));
    // The color is applied once where the two lines meet.
    try std.testing.expectEqual(red, canvas.pixel(20, 10));
    try std.testing.expectEqual(0, canvas.pixel(10, 2).a);
    for (canvas.coverage) |covered| try std.testing.expectEqual(0, covered);
}

test "shapes outside of the canvas are cut off" {
    const gpa = std.testing.allocator;
    var canvas: Canvas = .{};
    defer canvas.deinit(gpa);
    try canvas.reset(gpa, 16, 16);
    const far = 1000;
    canvas.line(.{ .x = -far, .y = -far }, .{ .x = far, .y = far }, 3, .white);
    canvas.disc(.{ .x = -far, .y = 4 }, 5, .white);
    canvas.fillRect(-far, 20, far, far, .white);
    canvas.dashed(.{ .x = 8, .y = -far }, .{ .x = 8, .y = far }, 1, 4, .white);
    canvas.areaBelow(&.{ .{ .x = -far, .y = -far }, .{ .x = far, .y = far } }, far, .white);
    try std.testing.expectEqual(255, canvas.pixel(8, 8).a);
    try canvas.reset(gpa, 0, 0);
    canvas.line(.{ .x = 0, .y = 0 }, .{ .x = 5, .y = 5 }, 3, .white);
}

test over {
    const half_white = Color.white.withAlpha(128);
    try std.testing.expectEqual(half_white, over(.{ .r = 0, .g = 0, .b = 0, .a = 0 }, half_white, 255));
    const grey = over(.black, half_white, 255);
    try std.testing.expectEqual(255, grey.a);
    try std.testing.expect(@abs(@as(i16, grey.r) - 128) <= 1);
    try std.testing.expectEqual(Color.black, over(.black, .white, 0));
}

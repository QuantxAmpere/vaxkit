//! Finds out what a mouse event hit. While drawing, a program adds a zone for everything that can
//! be clicked; whatever was drawn last is on top.
const std = @import("std");
const vaxis = @import("vaxis");

const Allocator = std.mem.Allocator;

/// The size of a cell in pixels, or 0 if the terminal only reports the cell under the mouse.
pub const Grid = struct {
    cell_width: u16 = 0,
    cell_height: u16 = 0,

    pub fn of(vx: *const vaxis.Vaxis) Grid {
        if (!vx.state.pixel_mouse or vx.screen.width == 0 or vx.screen.height == 0) return .{};
        return .{ .cell_width = vx.screen.width_pix / vx.screen.width, .cell_height = vx.screen.height_pix / vx.screen.height };
    }
};

pub fn Zones(comptime Tag: type) type {
    return struct {
        const Self = @This();

        pub const Hit = struct {
            tag: Tag,
            /// Position inside the zone in cells, with the part inside the cell.
            col: f32,
            row: f32,
            width: u16,
            height: u16,
        };

        const Zone = struct { tag: Tag, col: i17, row: i17, width: u16, height: u16 };

        items: std.ArrayList(Zone) = .empty,

        pub fn deinit(self: *Self, gpa: Allocator) void {
            self.items.deinit(gpa);
        }

        /// Call before drawing a frame.
        pub fn reset(self: *Self) void {
            self.items.clearRetainingCapacity();
        }

        pub fn add(self: *Self, gpa: Allocator, win: vaxis.Window, tag: Tag) !void {
            if (win.width == 0 or win.height == 0) return;
            try self.items.append(gpa, .{ .tag = tag, .col = win.x_off, .row = win.y_off, .width = win.width, .height = win.height });
        }

        /// What is at the position of the mouse.
        pub fn at(self: *const Self, grid: Grid, mouse: vaxis.Mouse) ?Hit {
            var i = self.items.items.len;
            while (i > 0) {
                i -= 1;
                const zone = self.items.items[i];
                if (mouse.col < zone.col or mouse.col >= zone.col + zone.width) continue;
                if (mouse.row < zone.row or mouse.row >= zone.row + zone.height) continue;
                return locate(zone, grid, mouse);
            }
            return null;
        }

        /// The position relative to the topmost zone with this tag, even if the mouse is outside,
        /// so that a drag can leave the zone it started in.
        pub fn relative(self: *const Self, tag: Tag, grid: Grid, mouse: vaxis.Mouse) ?Hit {
            var i = self.items.items.len;
            while (i > 0) {
                i -= 1;
                const zone = self.items.items[i];
                if (std.meta.eql(zone.tag, tag)) return locate(zone, grid, mouse);
            }
            return null;
        }

        fn locate(zone: Zone, grid: Grid, mouse: vaxis.Mouse) Hit {
            return .{
                .tag = zone.tag,
                .col = @as(f32, @floatFromInt(mouse.col - zone.col)) + within(mouse.xoffset, grid.cell_width),
                .row = @as(f32, @floatFromInt(mouse.row - zone.row)) + within(mouse.yoffset, grid.cell_height),
                .width = zone.width,
                .height = zone.height,
            };
        }
    };
}

/// Without pixel positions, the middle of the cell is the best guess.
fn within(offset: u16, cell: u16) f32 {
    if (cell == 0) return 0.5;
    return @as(f32, @floatFromInt(offset)) / @as(f32, @floatFromInt(cell));
}

test Zones {
    const gpa = std.testing.allocator;
    var screen: vaxis.Screen = try .init(gpa, .{ .cols = 20, .rows = 10, .x_pixel = 200, .y_pixel = 200 });
    const grid: Grid = .{ .cell_width = 10, .cell_height = 20 };
    defer screen.deinit(gpa);
    const win: vaxis.Window = .{ .x_off = 0, .y_off = 0, .parent_x_off = 0, .parent_y_off = 0, .width = 20, .height = 10, .screen = &screen };
    var zones: Zones(enum { back, button }) = .{};
    defer zones.deinit(gpa);
    try zones.add(gpa, win, .back);
    try zones.add(gpa, win.child(.{ .x_off = 5, .y_off = 2, .width = 4, .height = 1 }), .button);

    const mouse: vaxis.Mouse = .{ .col = 6, .row = 2, .xoffset = 5, .yoffset = 5, .button = .left, .mods = .{}, .type = .press };
    const hit = zones.at(grid, mouse).?;
    try std.testing.expectEqual(.button, hit.tag);
    try std.testing.expectEqual(1.5, hit.col);
    try std.testing.expectEqual(0.25, hit.row);

    var outside = mouse;
    outside.col = 3;
    try std.testing.expectEqual(.back, zones.at(grid, outside).?.tag);
    try std.testing.expectEqual(-1.5, zones.relative(.button, grid, outside).?.col);
}

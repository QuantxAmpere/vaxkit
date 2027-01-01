//! Boxes and lists in the style of lazygit. Only default and ANSI colors are used for the UI
//! itself, so the terminal's theme decides what it looks like.
//!
//! Programs draw everything again for every frame. A frame that hits the end of a window is cut
//! off, never an error.
const std = @import("std");
const vaxis = @import("vaxis");
const Color = @import("Color.zig");

const Allocator = std.mem.Allocator;
const Style = vaxis.Style;
const Window = vaxis.Window;

pub const style = struct {
    pub const normal: Style = .{};
    pub const dim: Style = .{ .dim = true };
    pub const bold: Style = .{ .bold = true };
    pub const border: Style = .{};
    pub const focused: Style = .{ .fg = .{ .index = 2 }, .bold = true };
    pub const key: Style = .{ .fg = .{ .index = 4 } };
    pub const marker: Style = .{ .fg = .{ .index = 2 }, .bold = true };
    pub const value: Style = .{ .fg = .{ .index = 6 } };
    pub const busy: Style = .{ .fg = .{ .index = 6 } };
    pub const failure: Style = .{ .fg = .{ .index = 1 }, .bold = true };
    pub const warning: Style = .{ .fg = .{ .index = 3 }, .bold = true };
    pub const selected: Style = .{ .bg = .{ .index = 4 }, .fg = .{ .index = 15 }, .bold = true };
};

const spinner_frames = [_][]const u8{ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" };

pub fn spinner(frame: usize) []const u8 {
    return spinner_frames[frame % spinner_frames.len];
}

pub fn rgb(color: Color) vaxis.Color {
    return .{ .rgb = color.rgb() };
}

/// Writes one line and returns the column after it. Text that does not fit is cut off.
pub fn text(win: Window, col: usize, row: usize, string: []const u8, text_style: Style) usize {
    if (row >= win.height or col >= win.width) return col;
    const result = win.print(&.{.{ .text = string, .style = text_style }}, .{
        .row_offset = @intCast(row),
        .col_offset = @intCast(col),
        .wrap = .none,
    });
    return result.col;
}

pub fn fill(win: Window, row: usize, cell_style: Style) void {
    if (row >= win.height) return;
    win.child(.{ .y_off = @intCast(row), .height = 1 }).fill(.{ .style = cell_style });
}

pub const BoxOptions = struct {
    key: []const u8 = "",
    /// Several titles are drawn as tabs.
    titles: []const []const u8,
    active: usize = 0,
    focused: bool = false,
    /// Bottom right corner, e.g. "2 of 7".
    footer: []const u8 = "",
};

/// Draws a border with titles and returns the area inside.
pub fn box(win: Window, options: BoxOptions) Window {
    const border = if (options.focused) style.focused else style.border;
    win.clear();
    const inner = win.child(.{ .border = .{ .where = .all, .style = border } });
    if (win.height == 0 or win.width < 4) return inner;

    const top = win.child(.{ .x_off = 2, .height = 1, .width = win.width - 3 });
    var col: usize = 0;
    if (options.key.len > 0) {
        col = text(top, col, 0, "[", border);
        col = text(top, col, 0, options.key, border);
        col = text(top, col, 0, "]─", border);
    }
    for (options.titles, 0..) |title, i| {
        if (i > 0) col = text(top, col, 0, " - ", border);
        const highlighted = options.titles.len > 1 and i == options.active;
        col = text(top, col, 0, title, if (highlighted) style.focused else if (options.titles.len > 1) style.normal else border);
    }
    const width = win.gwidth(options.footer);
    if (width > 0 and width + 4 < win.width) {
        _ = text(win.child(.{ .y_off = win.height - 1, .height = 1 }), win.width - width - 2, 0, options.footer, border);
    }
    return inner;
}

pub const Row = struct {
    label: []const u8,
    label_style: Style = style.normal,
    /// One cell in front of the label.
    marker: []const u8 = " ",
    /// Second column, e.g. the value of a setting.
    value: []const u8 = "",
    swatch: ?Color = null,
    /// Dimmed text at the right edge.
    note: []const u8 = "",
};

/// Position in a list and its filter. The index counts the rows that pass the filter.
pub const List = struct {
    index: usize = 0,
    offset: usize = 0,
    height: usize = 1,
    filter: std.ArrayList(u8) = .empty,

    pub fn deinit(self: *List, gpa: Allocator) void {
        self.filter.deinit(gpa);
    }

    pub fn reset(self: *List) void {
        self.index = 0;
        self.offset = 0;
        self.filter.clearRetainingCapacity();
    }

    pub fn move(self: *List, delta: isize, count: usize) void {
        if (count == 0) return;
        const target = @as(isize, @intCast(self.index)) + delta;
        self.index = @intCast(std.math.clamp(target, 0, @as(isize, @intCast(count - 1))));
    }

    fn scroll(self: *List, height: usize, count: usize) void {
        self.height = @max(height, 1);
        if (count > 0) self.index = @min(self.index, count - 1) else self.index = 0;
        if (self.index < self.offset) self.offset = self.index;
        if (self.index >= self.offset + self.height) self.offset = self.index + 1 - self.height;
        self.offset = @min(self.offset, count -| self.height);
    }

    pub fn footer(self: *const List, arena: Allocator, count: usize) []const u8 {
        if (count == 0) return "";
        return std.fmt.allocPrint(arena, "{d} of {d}", .{ @min(self.index + 1, count), count }) catch "";
    }
};

pub fn rows(win: Window, list: *List, items: []const Row, focused: bool) void {
    list.scroll(win.height, items.len);
    var label_width: usize = 0;
    for (items) |item| label_width = @max(label_width, win.gwidth(item.label));
    label_width = @min(label_width, win.width / 2);
    const end = @min(items.len, list.offset + win.height);
    for (items[@min(list.offset, end)..end], 0..) |item, row| {
        const selected = list.offset + row == list.index;
        drawRow(line(win, row), item, label_width, selected and focused, selected);
    }
}

fn drawRow(win: Window, item: Row, label_width: usize, highlighted: bool, selected: bool) void {
    if (highlighted) win.fill(.{ .style = style.selected });
    const label_style = if (highlighted) style.selected else if (selected) bolder(item.label_style) else item.label_style;
    _ = text(win, 0, 0, item.marker, if (highlighted) style.selected else style.marker);
    var col = text(win, 2, 0, item.label, label_style);
    if (item.value.len > 0 or item.swatch != null) {
        col = @max(col + 2, label_width + 4);
        if (item.swatch) |color| col = text(win, col, 0, "    ", .{ .bg = rgb(color) }) + 1;
        col = text(win, col, 0, item.value, if (highlighted) style.selected else style.value);
    }
    const note_width = win.gwidth(item.note);
    if (note_width > 0 and col + 1 + note_width < win.width) {
        _ = text(win, win.width - note_width, 0, item.note, if (highlighted) style.selected else style.dim);
    }
}

fn bolder(base: Style) Style {
    var result = base;
    result.bold = true;
    return result;
}

/// Writes one line that ends at the right edge.
pub fn textRight(win: Window, row: usize, string: []const u8, text_style: Style) void {
    _ = text(win, win.width -| win.gwidth(string), row, string, text_style);
}

/// One row of a window, for widgets that draw line by line.
pub fn line(win: Window, row: usize) Window {
    if (row >= win.height) return win.child(.{ .height = 0 });
    return win.child(.{ .y_off = @intCast(row), .height = 1 });
}

/// The row of `items` at a row of the window, for clicks into a list that `rows` has drawn.
pub fn rowAt(list: *const List, row: usize, count: usize) ?usize {
    const index = list.offset + row;
    return if (index < count) index else null;
}

/// A centered area for a modal, never bigger than the screen.
pub fn centered(win: Window, width: usize, height: usize) Window {
    const w: u16 = @intCast(@min(width, win.width));
    const h: u16 = @intCast(@min(height, win.height));
    return win.child(.{ .x_off = (win.width - w) / 2, .y_off = (win.height - h) / 2, .width = w, .height = h });
}

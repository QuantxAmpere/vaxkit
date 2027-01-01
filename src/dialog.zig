//! Dialogs on top of everything else. Each one handles its own keys and tells the program when it
//! is done. `draw` returns the area with the rows, for programs that want to make them clickable.
const std = @import("std");
const vaxis = @import("vaxis");
const ui = @import("draw.zig");

const Allocator = std.mem.Allocator;
const Key = vaxis.Key;
const TextInput = vaxis.widgets.TextInput;
const Window = vaxis.Window;
const style = ui.style;

pub const Result = enum { open, changed, cancelled, done };

pub fn isEnter(key: Key) bool {
    return key.matches(Key.enter, .{}) or key.matches(Key.kp_enter, .{});
}

pub fn isCancel(key: Key) bool {
    return key.matches(Key.escape, .{}) or key.matches('c', .{ .ctrl = true });
}

/// The frame that all dialogs share. Sizes include the border.
pub fn frame(win: Window, width: usize, height: usize, title: []const u8, hint: []const u8) Window {
    return ui.box(ui.centered(win, width, height), .{ .titles = &.{title}, .focused = true, .footer = hint });
}

/// Asks for one line of text.
pub const Input = struct {
    title: []const u8,
    /// A line above the input, e.g. which values are allowed.
    note: []const u8 = "",
    input: TextInput,
    /// Why the last try was refused.
    problem: []const u8 = "",
    width: usize = 60,

    pub fn init(gpa: Allocator, title: []const u8, initial: []const u8) !Input {
        var input: TextInput = .init(gpa);
        errdefer input.deinit();
        try input.insertSliceAtCursor(initial);
        return .{ .title = title, .input = input };
    }

    pub fn deinit(self: *Input) void {
        self.input.deinit();
    }

    /// Caller owns the text.
    pub fn text(self: *const Input, gpa: Allocator) ![]u8 {
        return self.input.toOwnedContents(gpa);
    }

    pub fn handle(self: *Input, key: Key) !Result {
        if (isCancel(key)) return .cancelled;
        if (isEnter(key)) return .done;
        self.problem = "";
        try self.input.update(.{ .key_press = key });
        return .changed;
    }

    pub fn draw(self: *Input, win: Window) Window {
        const notes: usize = @intFromBool(self.note.len > 0);
        const inner = frame(win, self.width, 4 + notes, self.title, "enter: ok  esc: cancel");
        if (notes > 0) _ = ui.text(inner, 1, 0, self.note, style.dim);
        self.input.draw(ui.line(inner, notes).child(.{ .x_off = 1, .width = inner.width -| 2 }));
        _ = ui.text(inner, 1, notes + 1, self.problem, style.failure);
        return inner;
    }
};

/// A question with the harmless answer first.
pub const Confirm = struct {
    title: []const u8,
    /// What will happen, one entry per line.
    body: []const []const u8 = &.{},
    answers: []const []const u8 = &.{ "No", "Yes" },
    index: usize = 0,

    pub fn handle(self: *Confirm, key: Key) Result {
        if (isCancel(key) or key.matchesAny(&.{ 'q', 'n' }, .{})) return .cancelled;
        if (isEnter(key) or key.matches(Key.space, .{})) return if (self.index == 0) .cancelled else .done;
        if (key.matchesAny(&.{ 'j', 'l', Key.down, Key.right, Key.tab }, .{})) self.index = (self.index + 1) % self.answers.len;
        if (key.matchesAny(&.{ 'k', 'h', Key.up, Key.left }, .{})) self.index = (self.index + self.answers.len - 1) % self.answers.len;
        if (key.matches('y', .{})) {
            self.index = 1;
            return .done;
        }
        return .open;
    }

    /// Returns the rows with the answers.
    pub fn draw(self: *const Confirm, win: Window) Window {
        var width: usize = @max(50, win.gwidth(self.title) + 6);
        for (self.body) |line| width = @max(width, win.gwidth(line) + 4);
        const gap: usize = if (self.body.len > 0) self.body.len + 1 else 0;
        const inner = frame(win, width, self.answers.len + gap + 2, self.title, "enter: ok  esc: cancel");
        for (self.body, 0..) |line, row| _ = ui.text(inner, 1, row, line, style.normal);
        const rows = inner.child(.{ .y_off = @intCast(@min(gap, inner.height)) });
        for (self.answers, 0..) |label, row| {
            const chosen = row == self.index;
            if (chosen) ui.fill(rows, row, style.selected);
            _ = ui.text(rows, 1, row, label, if (chosen) style.selected else style.normal);
        }
        return rows;
    }
};

/// Picks from a list. The rows belong to the program, which passes them for every frame, so they
/// may change while the dialog is open.
pub const Picker = struct {
    title: []const u8,
    hint: []const u8 = "enter: ok  esc: cancel",
    width: usize = 60,
    list: ui.List = .{},

    pub fn handle(self: *Picker, key: Key, count: usize) Result {
        if (isCancel(key) or key.matches('q', .{})) return .cancelled;
        if (isEnter(key)) return if (count == 0) .cancelled else .done;
        const page: isize = @intCast(self.list.height);
        if (key.matchesAny(&.{ 'j', Key.down, Key.tab }, .{})) self.list.move(1, count);
        if (key.matchesAny(&.{ 'k', Key.up }, .{})) self.list.move(-1, count);
        if (key.matches(Key.page_down, .{})) self.list.move(page, count);
        if (key.matches(Key.page_up, .{})) self.list.move(-page, count);
        return .open;
    }

    pub fn draw(self: *Picker, win: Window, rows: []const ui.Row) Window {
        const height = @min(rows.len + 2, win.height -| 2);
        const inner = frame(win, self.width, @max(height, 3), self.title, self.hint);
        if (rows.len == 0) _ = ui.text(inner, 1, 0, "Nothing to choose from", style.dim);
        ui.rows(inner, &self.list, rows, true);
        return inner;
    }
};

/// A searchable list, made for key bindings. The program passes the rows that match `query`.
pub const Search = struct {
    title: []const u8,
    hint: []const u8 = "text: search  `k`: search for a key  esc: close",
    input: TextInput,
    list: ui.List = .{},

    pub fn init(gpa: Allocator, title: []const u8) Search {
        return .{ .title = title, .input = .init(gpa) };
    }

    pub fn deinit(self: *Search) void {
        self.input.deinit();
    }

    /// Valid until the next key.
    pub fn query(self: *Search) []const u8 {
        // The cursor may stand inside the text, which the input keeps in two halves around it.
        self.input.buf.moveGapRight(self.input.buf.secondHalf().len);
        return self.input.buf.firstHalf();
    }

    pub fn handle(self: *Search, key: Key, count: usize) !Result {
        if (isCancel(key) or isEnter(key)) return .cancelled;
        const page: isize = @intCast(self.list.height);
        if (key.matches(Key.down, .{})) {
            self.list.move(1, count);
        } else if (key.matches(Key.up, .{})) {
            self.list.move(-1, count);
        } else if (key.matches(Key.page_down, .{})) {
            self.list.move(page, count);
        } else if (key.matches(Key.page_up, .{})) {
            self.list.move(-page, count);
        } else {
            try self.input.update(.{ .key_press = key });
            self.list.reset();
        }
        return .open;
    }

    pub fn draw(self: *Search, win: Window, rows: []const ui.Row) Window {
        const inner = frame(win, 90, @as(usize, win.height) * 3 / 4, self.title, self.hint);
        const label = ui.text(inner, 1, 0, "Search: ", style.key);
        self.input.draw(ui.line(inner, 0).child(.{ .x_off = @intCast(label), .width = inner.width -| @as(u16, @intCast(label + 1)) }));
        const list = inner.child(.{ .y_off = @min(2, inner.height) });
        ui.rows(list, &self.list, rows, true);
        return list;
    }
};

fn expectRow(screen: *vaxis.Screen, row: u16, expected: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    for (0..screen.width) |col| try out.writeAll(screen.readCell(@intCast(col), row).?.char.grapheme);
    try std.testing.expectEqualStrings(expected, std.mem.trim(u8, out.buffered(), " "));
}

test Confirm {
    const gpa = std.testing.allocator;
    var screen: vaxis.Screen = try .init(gpa, .{ .cols = 50, .rows = 6, .x_pixel = 0, .y_pixel = 0 });
    defer screen.deinit(gpa);
    const win: Window = .{ .x_off = 0, .y_off = 0, .parent_x_off = 0, .parent_y_off = 0, .width = 50, .height = 6, .screen = &screen };
    var dialog: Confirm = .{ .title = "Sure?", .body = &.{"It gets hot."} };
    _ = dialog.draw(win);
    try expectRow(&screen, 1, "│ It gets hot.                                   │");
    try expectRow(&screen, 3, "│ No                                             │");
    // Enter on the first answer is a no.
    try std.testing.expectEqual(.cancelled, dialog.handle(.{ .codepoint = Key.enter }));
    try std.testing.expectEqual(.open, dialog.handle(.{ .codepoint = 'j' }));
    try std.testing.expectEqual(.done, dialog.handle(.{ .codepoint = Key.enter }));
}

test Input {
    const gpa = std.testing.allocator;
    var dialog: Input = try .init(gpa, "Speed", "4");
    defer dialog.deinit();
    try std.testing.expectEqual(.changed, try dialog.handle(.{ .codepoint = '2', .text = "2" }));
    try std.testing.expectEqual(.done, try dialog.handle(.{ .codepoint = Key.enter }));
    const text = try dialog.text(gpa);
    defer gpa.free(text);
    try std.testing.expectEqualStrings("42", text);
}

//! Shows a canvas in a part of the terminal with the kitty graphics protocol, below the text, so
//! labels can be written on top of it. The pixels go through shared memory, which is fast enough to
//! follow the mouse at the full resolution of the screen.
const std = @import("std");
const vaxis = @import("vaxis");
const Canvas = @import("Canvas.zig");

const Allocator = std.mem.Allocator;
const Graphic = @This();

/// Draw on it between `begin` and `end`.
canvas: Canvas = .{},
id: ?u32 = null,
/// Of the picture that the terminal has.
shown: u64 = 0,
/// Every picture has its own file, because the terminal may still be reading the last one.
sent: u32 = 0,
/// Over SSH the terminal can't open files of this machine, so the pixels go through the connection.
remote: bool = false,

pub fn init(env: *const std.process.Environ.Map) Graphic {
    return .{ .remote = env.get("SSH_CONNECTION") != null };
}

pub fn deinit(self: *Graphic, gpa: Allocator) void {
    self.canvas.deinit(gpa);
}

/// Empties the canvas and gives it the size of the window in pixels. Returns null if the terminal
/// can't show pictures or the window has no size.
pub fn begin(self: *Graphic, gpa: Allocator, vx: *const vaxis.Vaxis, win: vaxis.Window) !?*Canvas {
    const screen = &vx.screen;
    if (!vx.caps.kitty_graphics or screen.width == 0 or screen.height == 0) return null;
    const width = win.width * (screen.width_pix / screen.width);
    const height = win.height * (screen.height_pix / screen.height);
    if (width == 0 or height == 0) return null;
    try self.canvas.reset(gpa, width, height);
    return &self.canvas;
}

/// Places the canvas in the window. The terminal only gets the pixels again if they changed.
pub fn end(self: *Graphic, gpa: Allocator, vx: *vaxis.Vaxis, tty: *std.Io.Writer, win: vaxis.Window) !void {
    const canvas = &self.canvas;
    if (self.id == null) self.id = try vx.reserveImageId(gpa);
    const id = self.id.?;
    const hash = std.hash.Wyhash.hash(canvas.width, canvas.bytes());
    if (hash != self.shown or !vx.hasImage(id)) {
        try self.send(gpa, vx, tty, id);
        self.shown = hash;
    }
    try self.place(win, id);
}

/// Shows the last picture again without drawing it, if the window still has the same size. Returns
/// false if it has to be drawn.
pub fn again(self: *Graphic, vx: *const vaxis.Vaxis, win: vaxis.Window) !bool {
    const id = self.id orelse return false;
    const screen = &vx.screen;
    if (!vx.hasImage(id) or screen.width == 0 or screen.height == 0) return false;
    if (self.canvas.width != win.width * (screen.width_pix / screen.width)) return false;
    if (self.canvas.height != win.height * (screen.height_pix / screen.height)) return false;
    try self.place(win, id);
    return true;
}

fn place(self: *const Graphic, win: vaxis.Window, id: u32) !void {
    const image: vaxis.Image = .init(id, self.canvas.width, self.canvas.height);
    try image.draw(win, .{ .z_index = -1 });
}

fn send(self: *Graphic, gpa: Allocator, vx: *vaxis.Vaxis, tty: *std.Io.Writer, id: u32) !void {
    const canvas = &self.canvas;
    const options: vaxis.Vaxis.TransmitOptions = .{ .format = .rgba, .width = canvas.width, .height = canvas.height, .id = id, .batch = true };
    if (!self.remote) {
        // The terminal deletes the file after reading it, unless the program runs as another user.
        var buffer: [64]u8 = undefined;
        self.sent +%= 1;
        if (self.sent > kept) std.Io.Dir.cwd().deleteFile(vx.io, sharedPath(&buffer, id, self.sent - kept)) catch {};
        const path = sharedPath(&buffer, id, self.sent);
        if (std.Io.Dir.cwd().writeFile(vx.io, .{ .sub_path = path, .data = canvas.bytes() })) {
            const name = path["/dev/shm".len..];
            _ = try vx.transmit(gpa, tty, .{ .shared_memory = .{ .path = name } }, options);
            return;
        } else |_| {}
    }
    var compressed = options;
    compressed.compress = true;
    _ = try vx.transmit(gpa, tty, .{ .bytes = canvas.bytes() }, compressed);
}

const prefix = "vaxkit-";
/// How many pictures the terminal may be behind.
const kept = 4;

fn sharedPath(buffer: *[64]u8, id: u32, number: u32) []const u8 {
    return std.fmt.bufPrint(buffer, "/dev/shm/{s}{d}-{x}-{d}", .{ prefix, std.os.linux.getpid(), id, number }) catch unreachable;
}

/// Deletes pictures that the terminal never read, e.g. because it was closed. Call it once before
/// the program ends.
pub fn removeLeftovers(io: std.Io) void {
    var buffer: [32]u8 = undefined;
    const mine = std.fmt.bufPrint(&buffer, prefix ++ "{d}-", .{std.os.linux.getpid()}) catch return;
    var dir = std.Io.Dir.cwd().openDir(io, "/dev/shm", .{ .iterate = true }) catch return;
    defer dir.close(io);
    var entries = dir.iterate();
    while (entries.next(io) catch null) |entry| {
        if (std.mem.startsWith(u8, entry.name, mine)) dir.deleteFile(io, entry.name) catch {};
    }
}

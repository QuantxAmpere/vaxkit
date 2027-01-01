//! The parts that my terminal programs share: boxes and lists in the style of lazygit, dialogs,
//! key tables, mouse zones, and smooth graphics for kitty. Everything builds on libvaxis, which is
//! available as `vaxkit.vaxis`, so that a program and this library always use the same one.
const std = @import("std");

pub const vaxis = @import("vaxis");

pub const Canvas = @import("Canvas.zig");
pub const Color = @import("Color.zig");
pub const Graphic = @import("Graphic.zig");
pub const dialog = @import("dialog.zig");
pub const draw = @import("draw.zig");
pub const files = @import("files.zig");
pub const keys = @import("keys.zig");
pub const mouse = @import("mouse.zig");

test {
    std.testing.refAllDecls(@This());
}

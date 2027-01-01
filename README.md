# vaxkit

The parts that my terminal programs share, on top of [libvaxis](https://github.com/rockorager/libvaxis). Written in Zig
0.17, made for kitty. [fanctl](https://github.com/QuantxAmpere/fanctl) uses it.

| Module | Content |
|---|---|
| `draw` | Boxes, tabs and lists in the style of lazygit, with the colors of the terminal's theme |
| `dialog` | Text input, confirmation, picker, and a searchable list for key bindings |
| `keys` | Tables of key bindings that depend on the focused part of the UI, and the search in them |
| `mouse` | Clickable zones with positions inside a cell, for clicks and drags |
| `Canvas` | Anti-aliased lines, dots and areas in memory |
| `Graphic` | Shows a canvas below the text with the kitty graphics protocol, fast enough to follow the mouse |
| `Color` | Hex, HSL, mixing and contrast |
| `files` | Atomic writes and the XDG directories |
| `vaxis` | libvaxis itself, so that a program needs only one dependency |

## Use

```sh
zig fetch --save git+https://github.com/QuantxAmpere/vaxkit
```

```zig
// build.zig
const vaxkit = b.dependency("vaxkit", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("vaxkit", vaxkit.module("vaxkit"));
```

```zig
const vaxkit = @import("vaxkit");

const inner = vaxkit.draw.box(win, .{ .key = "1", .titles = &.{"Graph"}, .focused = true });
if (try graphic.begin(gpa, &vx, inner)) |canvas| {
    canvas.polyline(points, 3, .{ .r = 255, .g = 80, .b = 80 });
    try graphic.end(gpa, &vx, tty.writer(), inner);
}
```

## Develop

```sh
direnv allow     # once; or enter the shell by hand with `nix develop`
zig build test
```

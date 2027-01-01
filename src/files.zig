//! Small file helpers on absolute paths.
const std = @import("std");

const Io = std.Io;
const Allocator = std.mem.Allocator;
const max_file_size = 4 * 1024 * 1024;

fn cwd() Io.Dir {
    return .cwd();
}

pub fn read(io: Io, gpa: Allocator, path: []const u8) ![]u8 {
    return cwd().readFileAlloc(io, path, gpa, .limited(max_file_size));
}

pub fn exists(io: Io, path: []const u8) bool {
    cwd().access(io, path, .{}) catch return false;
    return true;
}

pub fn makeDir(io: Io, path: []const u8) !void {
    try cwd().createDirPath(io, path);
}

/// Writes a sibling file and renames it over `path`, so a reader never sees half a file.
pub fn write(io: Io, path: []const u8, text: []const u8) !void {
    if (std.fs.path.dirname(path)) |parent| try makeDir(io, parent);
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const temporary = try std.fmt.bufPrint(&buffer, "{s}.tmp{d}", .{ path, std.Thread.getCurrentId() });
    errdefer cwd().deleteFile(io, temporary) catch {};
    try cwd().writeFile(io, .{ .sub_path = temporary, .data = text });
    try cwd().rename(temporary, cwd(), path, io);
}

/// The directory for this program in one of the XDG base directories, e.g. `.state`.
pub const Base = enum {
    config,
    state,
    cache,

    /// Null without $HOME. Caller owns the path.
    pub fn path(self: Base, gpa: Allocator, env: *const std.process.Environ.Map, program: []const u8) !?[]u8 {
        const variable, const fallback = switch (self) {
            .config => .{ "XDG_CONFIG_HOME", ".config" },
            .state => .{ "XDG_STATE_HOME", ".local/state" },
            .cache => .{ "XDG_CACHE_HOME", ".cache" },
        };
        if (env.get(variable)) |base| if (std.fs.path.isAbsolute(base)) return try std.fs.path.join(gpa, &.{ base, program });
        const home = env.get("HOME") orelse return null;
        return try std.fs.path.join(gpa, &.{ home, fallback, program });
    }
};

test write {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(root);
    const path = try std.fs.path.join(gpa, &.{ root, "new/dir/file" });
    defer gpa.free(path);
    for ([_][]const u8{ "first", "second" }) |expected| {
        try write(io, path, expected);
        const found = try read(io, gpa, path);
        defer gpa.free(found);
        try std.testing.expectEqualStrings(expected, found);
    }
}

test "base directories" {
    const gpa = std.testing.allocator;
    var env: std.process.Environ.Map = .init(gpa);
    defer env.deinit();
    try std.testing.expectEqual(null, try Base.path(.config, gpa, &env, "demo"));
    try env.put("HOME", "/home/me");
    try env.put("XDG_STATE_HOME", "/state");
    const config = (try Base.path(.config, gpa, &env, "demo")).?;
    defer gpa.free(config);
    const state = (try Base.path(.state, gpa, &env, "demo")).?;
    defer gpa.free(state);
    try std.testing.expectEqualStrings("/home/me/.config/demo", config);
    try std.testing.expectEqualStrings("/state/demo", state);
}

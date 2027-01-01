//! Key bindings as one table. The table drives the key handling, the hints in the bottom row and
//! the searchable list behind `?`.
const std = @import("std");
const vaxis = @import("vaxis");

const Key = vaxis.Key;

pub const Chord = struct {
    key: u21,
    mods: Key.Modifiers = .{},

    pub fn matches(self: Chord, key: Key) bool {
        return key.matches(self.key, self.mods);
    }
};

/// Chords without modifiers.
pub inline fn on(comptime list: []const u21) []const Chord {
    return comptime chords: {
        var result: [list.len]Chord = undefined;
        for (list, &result) |key, *chord| chord.* = .{ .key = key };
        const final = result;
        break :chords &final;
    };
}

/// A binding for a program with these actions. A scope says which part of the UI it belongs to;
/// several can be active at once.
pub fn Binding(comptime Action: type, comptime Scope: type) type {
    return struct {
        const Self = @This();

        pub const Scopes = std.EnumSet(Scope);

        scope: Scope,
        chords: []const Chord,
        label: []const u8,
        action: Action,
        description: []const u8,
        /// Shown in the bottom row while the scope is active, if set.
        hint: []const u8 = "",

        pub fn matches(self: Self, key: Key) bool {
            for (self.chords) |chord| if (chord.matches(key)) return true;
            return false;
        }

        /// The first binding of the active scopes that the key belongs to.
        pub fn find(bindings: []const Self, scopes: Scopes, key: Key) ?Action {
            for (bindings) |binding| if (scopes.contains(binding.scope) and binding.matches(key)) return binding.action;
            return null;
        }

        /// Whether a binding shows up for a search in the help: `k` in backticks looks for the key,
        /// anything else is a fuzzy search in the description.
        pub fn search(self: Self, query: []const u8) bool {
            if (query.len > 0 and query[0] == '`') {
                const wanted = std.mem.trim(u8, query, "`");
                return wanted.len == 0 or std.mem.eql(u8, self.label, wanted) or alsoMentions(self.description, wanted);
            }
            return fuzzy(self.description, query);
        }
    };
}

/// "Next box (also → and tab)" mentions "tab".
fn alsoMentions(description: []const u8, wanted: []const u8) bool {
    const start = std.mem.find(u8, description, "(also ") orelse return false;
    var words = std.mem.tokenizeAny(u8, description[start + "(also ".len ..], " ),");
    while (words.next()) |word| if (std.mem.eql(u8, word, wanted)) return true;
    return false;
}

/// All letters of the query in the right order, ignoring case and spaces.
pub fn fuzzy(text: []const u8, query: []const u8) bool {
    var at: usize = 0;
    for (query) |wanted| {
        if (wanted == ' ') continue;
        while (at < text.len and std.ascii.toLower(text[at]) != std.ascii.toLower(wanted)) at += 1;
        if (at == text.len) return false;
        at += 1;
    }
    return true;
}

test Binding {
    const B = Binding(enum { next, quit }, enum { global, list });
    const bindings = [_]B{
        .{ .scope = .list, .chords = on(&.{ 'j', Key.down }), .label = "j", .action = .next, .description = "Next row (also ↓)" },
        .{ .scope = .global, .chords = &.{.{ .key = 'c', .mods = .{ .ctrl = true } }}, .label = "ctrl+c", .action = .quit, .description = "Quit" },
    };
    try std.testing.expectEqual(.next, B.find(&bindings, .full, .{ .codepoint = Key.down }));
    try std.testing.expectEqual(null, B.find(&bindings, .initOne(.global), .{ .codepoint = 'j' }));
    try std.testing.expectEqual(.quit, B.find(&bindings, .full, .{ .codepoint = 'c', .mods = .{ .ctrl = true } }));
    try std.testing.expect(bindings[0].search("nxt rw"));
    try std.testing.expect(bindings[0].search("`↓`"));
    try std.testing.expect(!bindings[0].search("`k`"));
}

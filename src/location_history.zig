const std = @import("std");
const ziggy = @import("ziggy");

pub const Entry = struct {
    path: []u8,
    view: ziggy.EditorViewState.Snapshot,

    pub fn clone(self: Entry, allocator: std.mem.Allocator) !Entry {
        return .{
            .path = try allocator.dupe(u8, self.path),
            .view = self.view,
        };
    }

    pub fn deinit(self: *Entry, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
    }
};

pub const Snapshot = struct {
    current: ?Entry = null,
    backwards: std.ArrayList(Entry) = .{},
    forwards: std.ArrayList(Entry) = .{},

    pub fn deinit(self: *Snapshot, allocator: std.mem.Allocator) void {
        if (self.current) |*entry| entry.deinit(allocator);
        deinitEntries(&self.backwards, allocator);
        deinitEntries(&self.forwards, allocator);
    }
};

pub const State = struct {
    current: ?Entry = null,
    backwards: std.ArrayList(Entry) = .{},
    forwards: std.ArrayList(Entry) = .{},

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        if (self.current) |*entry| entry.deinit(allocator);
        deinitEntries(&self.backwards, allocator);
        deinitEntries(&self.forwards, allocator);
    }

    pub fn replaceCurrent(self: *State, allocator: std.mem.Allocator, entry: Entry) !void {
        if (self.current) |*current| current.deinit(allocator);
        self.current = try entry.clone(allocator);
    }

    pub fn recordTransition(self: *State, allocator: std.mem.Allocator, from: Entry, to: Entry) !void {
        defer {
            var owned_from = from;
            owned_from.deinit(allocator);
            var owned_to = to;
            owned_to.deinit(allocator);
        }
        if (sameLocation(from, to)) {
            try self.replaceCurrent(allocator, to);
            return;
        }
        if (self.backwards.items.len == 0 or !sameLocation(self.backwards.items[self.backwards.items.len - 1], from)) {
            try self.backwards.append(allocator, try from.clone(allocator));
        }
        try self.replaceCurrent(allocator, to);
        clearEntries(&self.forwards, allocator);
    }

    pub fn goBack(self: *State, allocator: std.mem.Allocator, current_actual: Entry) !?Entry {
        defer {
            var owned = current_actual;
            owned.deinit(allocator);
        }
        if (self.backwards.items.len == 0) return null;

        const current_for_stack = if (self.current) |current|
            if (sameLocation(current, current_actual)) current else current_actual
        else
            current_actual;

        try self.forwards.append(allocator, try current_for_stack.clone(allocator));
        const target = self.backwards.pop().?;
        errdefer {
            var tmp = target;
            tmp.deinit(allocator);
        }
        try self.replaceCurrent(allocator, target);
        const clone = try target.clone(allocator);
        var owned_target = target;
        owned_target.deinit(allocator);
        return clone;
    }

    pub fn goForward(self: *State, allocator: std.mem.Allocator, current_actual: Entry) !?Entry {
        defer {
            var owned = current_actual;
            owned.deinit(allocator);
        }
        if (self.forwards.items.len == 0) return null;

        const current_for_stack = if (self.current) |current|
            if (sameLocation(current, current_actual)) current else current_actual
        else
            current_actual;

        try self.backwards.append(allocator, try current_for_stack.clone(allocator));
        const target = self.forwards.pop().?;
        errdefer {
            var tmp = target;
            tmp.deinit(allocator);
        }
        try self.replaceCurrent(allocator, target);
        const clone = try target.clone(allocator);
        var owned_target = target;
        owned_target.deinit(allocator);
        return clone;
    }

    pub fn snapshot(self: *const State, allocator: std.mem.Allocator) !Snapshot {
        var saved: Snapshot = .{};
        errdefer saved.deinit(allocator);

        if (self.current) |current| saved.current = try current.clone(allocator);
        for (self.backwards.items) |entry| try saved.backwards.append(allocator, try entry.clone(allocator));
        for (self.forwards.items) |entry| try saved.forwards.append(allocator, try entry.clone(allocator));
        return saved;
    }

    pub fn restore(self: *State, allocator: std.mem.Allocator, saved: Snapshot) !void {
        self.deinit(allocator);
        self.* = .{};
        if (saved.current) |current| self.current = try current.clone(allocator);
        for (saved.backwards.items) |entry| try self.backwards.append(allocator, try entry.clone(allocator));
        for (saved.forwards.items) |entry| try self.forwards.append(allocator, try entry.clone(allocator));
    }

    pub fn canGoBack(self: *const State) bool {
        return self.backwards.items.len > 0;
    }

    pub fn canGoForward(self: *const State) bool {
        return self.forwards.items.len > 0;
    }
};

fn sameLocation(a: Entry, b: Entry) bool {
    return std.mem.eql(u8, a.path, b.path) and
        a.view.cursor == b.view.cursor and
        a.view.selection_anchor == b.view.selection_anchor and
        a.view.viewport.offset_line == b.view.viewport.offset_line and
        a.view.viewport.offset_column == b.view.viewport.offset_column;
}

fn deinitEntries(entries: *std.ArrayList(Entry), allocator: std.mem.Allocator) void {
    clearEntries(entries, allocator);
    entries.deinit(allocator);
    entries.* = .{};
}

fn clearEntries(entries: *std.ArrayList(Entry), allocator: std.mem.Allocator) void {
    for (entries.items) |*entry| entry.deinit(allocator);
    entries.clearRetainingCapacity();
}

test "location history records transitions and navigates back forward" {
    var state: State = .{};
    defer state.deinit(std.testing.allocator);

    try state.recordTransition(std.testing.allocator, .{
        .path = try std.testing.allocator.dupe(u8, "a.zig"),
        .view = .{ .cursor = 1 },
    }, .{
        .path = try std.testing.allocator.dupe(u8, "b.zig"),
        .view = .{ .cursor = 5 },
    });

    try std.testing.expect(state.canGoBack());
    const back = (try state.goBack(std.testing.allocator, .{
        .path = try std.testing.allocator.dupe(u8, "b.zig"),
        .view = .{ .cursor = 5 },
    })).?;
    defer {
        var tmp = back;
        tmp.deinit(std.testing.allocator);
    }
    try std.testing.expectEqualStrings("a.zig", back.path);
    try std.testing.expect(state.canGoForward());
}

const std = @import("std");

pub const State = struct {
    lines: std.ArrayList([]const u8) = .{},
    selected: usize = 0,

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        self.clear(allocator);
    }

    pub fn clear(self: *State, allocator: std.mem.Allocator) void {
        for (self.lines.items) |line| allocator.free(line);
        self.lines.deinit(allocator);
        self.lines = .{};
        self.selected = 0;
    }

    pub fn reset(self: *State, allocator: std.mem.Allocator, root_path: []const u8) !void {
        self.clear(allocator);
        try self.appendFmt(allocator, "root: {s}", .{root_path});
        try self.appendLine(allocator, "terminal ready");
    }

    pub fn appendLine(self: *State, allocator: std.mem.Allocator, line: []const u8) !void {
        try self.lines.append(allocator, try allocator.dupe(u8, line));
        self.selected = clampIndex(self.selected, self.lines.items.len);
    }

    pub fn appendFmt(self: *State, allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
        try self.lines.append(allocator, try std.fmt.allocPrint(allocator, fmt, args));
        self.selected = clampIndex(self.selected, self.lines.items.len);
    }
};

fn clampIndex(index: usize, len: usize) usize {
    return if (len == 0) 0 else @min(index, len - 1);
}

test "terminal state reset keeps root banner" {
    var state: State = .{};
    defer state.deinit(std.testing.allocator);

    try state.reset(std.testing.allocator, "C:/work/ziged");
    try std.testing.expectEqual(@as(usize, 2), state.lines.items.len);
    try std.testing.expect(std.mem.startsWith(u8, state.lines.items[0], "root: "));
}

const std = @import("std");
pub const Entry = struct {
    code: [2]u8,
    path: []u8,

    pub fn deinit(self: *Entry, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
    }
};

pub const State = struct {
    branch: ?[]u8 = null,
    ahead: usize = 0,
    behind: usize = 0,
    changed: usize = 0,
    untracked: usize = 0,
    available: bool = false,
    entries: std.ArrayList(Entry) = .{},

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        if (self.branch) |branch| allocator.free(branch);
        for (self.entries.items) |*entry| entry.deinit(allocator);
        self.entries.deinit(allocator);
        self.* = .{};
    }
};

pub fn load(allocator: std.mem.Allocator, root_path: []const u8) !State {
    const result = std.process.Child.run(.{
        .allocator = allocator,
        .argv = &.{ "git", "-C", root_path, "status", "--porcelain=v1", "--branch" },
    }) catch return .{};
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    if (result.term.Exited != 0) return .{};
    return parsePorcelain(allocator, result.stdout);
}

pub fn parsePorcelain(allocator: std.mem.Allocator, output: []const u8) !State {
    var state: State = .{ .available = true };
    errdefer state.deinit(allocator);

    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        if (std.mem.startsWith(u8, line, "## ")) {
            try parseBranchHeader(allocator, &state, line[3..]);
            continue;
        }
        if (line.len < 3) continue;

        const code = [2]u8{ line[0], line[1] };
        const path_text = std.mem.trim(u8, line[3..], " ");
        try state.entries.append(allocator, .{
            .code = code,
            .path = try allocator.dupe(u8, path_text),
        });

        if (code[0] == '?' and code[1] == '?') {
            state.untracked += 1;
        } else {
            state.changed += 1;
        }
    }
    return state;
}

fn parseBranchHeader(allocator: std.mem.Allocator, state: *State, line: []const u8) !void {
    var parts = std.mem.splitSequence(u8, line, "...");
    const branch_part = parts.first();
    if (!std.mem.eql(u8, branch_part, "HEAD (no branch)")) {
        state.branch = try allocator.dupe(u8, branch_part);
    }
    if (std.mem.indexOf(u8, line, "[ahead ")) |idx| {
        const start = idx + "[ahead ".len;
        const end = std.mem.indexOfAnyPos(u8, line, start, ",]") orelse line.len;
        state.ahead = std.fmt.parseInt(usize, line[start..end], 10) catch 0;
    }
    if (std.mem.indexOf(u8, line, "behind ")) |idx| {
        const start = idx + "behind ".len;
        const end = std.mem.indexOfAnyPos(u8, line, start, ",]") orelse line.len;
        state.behind = std.fmt.parseInt(usize, line[start..end], 10) catch 0;
    }
}

test "parse git porcelain status output" {
    const sample =
        \\## main...origin/main [ahead 2, behind 1]
        \\ M src/app.zig
        \\?? docs/new.md
    ;
    var state = try parsePorcelain(std.testing.allocator, sample);
    defer state.deinit(std.testing.allocator);

    try std.testing.expectEqualStrings("main", state.branch.?);
    try std.testing.expectEqual(@as(usize, 2), state.ahead);
    try std.testing.expectEqual(@as(usize, 1), state.behind);
    try std.testing.expectEqual(@as(usize, 1), state.changed);
    try std.testing.expectEqual(@as(usize, 1), state.untracked);
    try std.testing.expectEqual(@as(usize, 2), state.entries.items.len);
}

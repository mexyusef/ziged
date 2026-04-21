const std = @import("std");
const TerminalState = @import("terminal_state.zig").State;

pub const TaskId = enum {
    build,
    tests,
    restore_session,
};

pub const Task = struct {
    id: TaskId,
    label: []const u8,
    command: []const u8,
};

pub const all = [_]Task{
    .{ .id = .build, .label = "Run Build", .command = "zig build" },
    .{ .id = .tests, .label = "Run Tests", .command = "zig build test" },
    .{ .id = .restore_session, .label = "Restore Session", .command = "ziged --session restore" },
};

pub const State = struct {
    last_run: ?TaskId = null,
    run_count: usize = 0,

    pub fn run(self: *State, allocator: std.mem.Allocator, terminal: *TerminalState, id: TaskId, root_path: []const u8) ![]const u8 {
        const task = find(id);
        try terminal.appendFmt(allocator, "> {s}", .{task.command});
        try terminal.appendFmt(allocator, "task {s} started in {s}", .{ task.label, root_path });
        switch (id) {
            .restore_session => try terminal.appendFmt(allocator, "session restore requested for {s}", .{root_path}),
            else => try runShellTask(allocator, terminal, id, root_path),
        }
        try terminal.appendFmt(allocator, "task {s} completed", .{task.label});
        self.last_run = id;
        self.run_count += 1;
        return task.label;
    }
};

pub fn find(id: TaskId) Task {
    for (all) |task| {
        if (task.id == id) return task;
    }
    unreachable;
}

pub fn parseId(raw: []const u8) ?TaskId {
    inline for (std.meta.fields(TaskId)) |field| {
        if (std.mem.eql(u8, raw, field.name)) return @enumFromInt(field.value);
    }
    return null;
}

test "task runner appends task lifecycle to terminal" {
    var terminal: TerminalState = .{};
    defer terminal.deinit(std.testing.allocator);
    try terminal.reset(std.testing.allocator, "C:/work/ziged");

    var state: State = .{};
    const label = try state.run(std.testing.allocator, &terminal, .build, "C:/work/ziged");
    try std.testing.expectEqualStrings("Run Build", label);
    try std.testing.expect(terminal.lines.items.len >= 4);
}

fn runShellTask(allocator: std.mem.Allocator, terminal: *TerminalState, id: TaskId, root_path: []const u8) !void {
    const command = switch (id) {
        .build => "zig build",
        .tests => "zig build test",
        .restore_session => unreachable,
    };
    const shell = try std.fmt.allocPrint(allocator, "Set-Location '{s}'; {s}", .{ root_path, command });
    defer allocator.free(shell);

    const result = std.process.Child.run(.{
        .allocator = allocator,
        .argv = &.{ "powershell", "-NoProfile", "-Command", shell },
    }) catch |err| {
        try terminal.appendFmt(allocator, "task process failed: {s}", .{@errorName(err)});
        return;
    };
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    try appendOutput(allocator, terminal, result.stdout);
    try appendOutput(allocator, terminal, result.stderr);
    switch (result.term) {
        .Exited => |code| try terminal.appendFmt(allocator, "exit code {d}", .{code}),
        else => try terminal.appendLine(allocator, "task terminated unexpectedly"),
    }
}

fn appendOutput(allocator: std.mem.Allocator, terminal: *TerminalState, output: []const u8) !void {
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trimRight(u8, line, "\r");
        if (trimmed.len == 0) continue;
        try terminal.appendLine(allocator, trimmed);
    }
}

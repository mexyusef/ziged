const std = @import("std");
const ziggy = @import("ziggy");

pub const Severity = enum {
    info,
    warning,
    err,
};

pub const Entry = struct {
    severity: Severity,
    message: []u8,
    line: ?usize = null,

    pub fn deinit(self: *Entry, allocator: std.mem.Allocator) void {
        allocator.free(self.message);
    }
};

pub const State = struct {
    entries: std.ArrayList(Entry) = .{},
    display: std.ArrayList([]const u8) = .{},
    selected: usize = 0,

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        self.clear(allocator);
    }

    pub fn clear(self: *State, allocator: std.mem.Allocator) void {
        for (self.entries.items) |*entry| entry.deinit(allocator);
        self.entries.deinit(allocator);
        self.entries = .{};
        self.display.deinit(allocator);
        self.display = .{};
        self.selected = 0;
    }

    pub fn refresh(
        self: *State,
        allocator: std.mem.Allocator,
        editor: *const ziggy.Editor,
        buffer_title: ?[]const u8,
        buffer_dirty: bool,
        explorer_count: usize,
        open_buffers: usize,
    ) !void {
        self.clear(allocator);

        if (buffer_title) |title| {
            try self.appendFmt(allocator, .info, null, "buffer {s}", .{title});
            try self.appendFmt(allocator, .info, null, "dirty {s}", .{if (buffer_dirty) "yes" else "no"});
        } else {
            try self.appendFmt(allocator, .info, null, "session restored", .{});
        }

        if (editor.selectedRange()) |range| {
            try self.appendFmt(allocator, .info, editor.currentLine() + 1, "selection size {d}", .{range.end - range.start});
        }
        try self.appendFmt(allocator, .info, editor.currentLine() + 1, "current line {d}", .{editor.currentLine() + 1});
        try self.appendFmt(allocator, .info, null, "explorer loaded with {d} entries", .{explorer_count});
        try self.appendFmt(allocator, .info, null, "open buffers {d}", .{open_buffers});

        var line_number: usize = 1;
        var iter = std.mem.splitScalar(u8, editor.value, '\n');
        while (iter.next()) |line| : (line_number += 1) {
            if (std.mem.indexOf(u8, line, "TODO") != null or std.mem.indexOf(u8, line, "FIXME") != null) {
                try self.appendFmt(allocator, .warning, line_number, "action item in source", .{});
            }
            if (line.len > 120) {
                try self.appendFmt(allocator, .warning, line_number, "line exceeds 120 columns", .{});
            }
        }

        if (self.entries.items.len == 0) {
            try self.appendFmt(allocator, .info, null, "no diagnostics", .{});
        }
        try self.rebuildDisplay(allocator);
    }

    pub fn appendFmt(
        self: *State,
        allocator: std.mem.Allocator,
        severity: Severity,
        line: ?usize,
        comptime fmt: []const u8,
        args: anytype,
    ) !void {
        const label = if (line) |line_number|
            try std.fmt.allocPrint(allocator, "{s}: {d}: " ++ fmt, .{@tagName(severity), line_number} ++ args)
        else
            try std.fmt.allocPrint(allocator, "{s}: " ++ fmt, .{@tagName(severity)} ++ args);
        try self.entries.append(allocator, .{
            .severity = severity,
            .message = label,
            .line = line,
        });
        self.selected = clampIndex(self.selected, self.entries.items.len);
    }

    pub fn selectedLine(self: *const State) ?usize {
        if (self.entries.items.len == 0) return null;
        return self.entries.items[clampIndex(self.selected, self.entries.items.len)].line;
    }

    fn rebuildDisplay(self: *State, allocator: std.mem.Allocator) !void {
        self.display.deinit(allocator);
        self.display = .{};
        try self.display.ensureTotalCapacity(allocator, self.entries.items.len);
        for (self.entries.items) |entry| try self.display.append(allocator, entry.message);
    }
};

fn clampIndex(index: usize, len: usize) usize {
    return if (len == 0) 0 else @min(index, len - 1);
}

test "diagnostics refresh reports cursor and todo lines" {
    var editor = try ziggy.Editor.init(std.testing.allocator, "const a = 1;\n// TODO: clean this\n");
    defer editor.deinit(std.testing.allocator);

    var state: State = .{};
    defer state.deinit(std.testing.allocator);

    try state.refresh(std.testing.allocator, &editor, "main.zig", false, 7, 2);
    try std.testing.expect(state.entries.items.len >= 5);

    var found_warning = false;
    for (state.entries.items) |entry| {
        if (std.mem.indexOf(u8, entry.message, "action item in source") != null) found_warning = true;
    }
    try std.testing.expect(found_warning);
}

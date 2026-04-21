const std = @import("std");
const ziggy = @import("ziggy");

pub const Kind = enum {
    find,
    goto_line,
    replace,
    save_as,
    open_project,
};

pub const HistoryBundle = struct {
    find: std.ArrayList([]const u8) = .{},
    goto_line: std.ArrayList([]const u8) = .{},
    replace: std.ArrayList([]const u8) = .{},
    save_as: std.ArrayList([]const u8) = .{},
    open_project: std.ArrayList([]const u8) = .{},

    pub fn deinit(self: *HistoryBundle, allocator: std.mem.Allocator) void {
        deinitStrings(&self.find, allocator);
        deinitStrings(&self.goto_line, allocator);
        deinitStrings(&self.replace, allocator);
        deinitStrings(&self.save_as, allocator);
        deinitStrings(&self.open_project, allocator);
    }

    pub fn list(self: *HistoryBundle, kind: Kind) *std.ArrayList([]const u8) {
        return switch (kind) {
            .find => &self.find,
            .goto_line => &self.goto_line,
            .replace => &self.replace,
            .save_as => &self.save_as,
            .open_project => &self.open_project,
        };
    }

    pub fn listConst(self: *const HistoryBundle, kind: Kind) *const std.ArrayList([]const u8) {
        return switch (kind) {
            .find => &self.find,
            .goto_line => &self.goto_line,
            .replace => &self.replace,
            .save_as => &self.save_as,
            .open_project => &self.open_project,
        };
    }
};

pub const State = struct {
    kind: ?Kind = null,
    input: []u8 = &.{},
    cursor: usize = 0,
    selected_history: usize = 0,
    original_view: ziggy.EditorViewState.Snapshot = .{ .cursor = 0 },
    original_path: ?[]u8 = null,
    histories: HistoryBundle = .{},

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        if (self.input.len > 0) allocator.free(self.input);
        if (self.original_path) |path| allocator.free(path);
        self.histories.deinit(allocator);
        self.* = .{};
    }

    pub fn open(self: *State, allocator: std.mem.Allocator, kind: Kind, current_view: ziggy.EditorViewState.Snapshot, current_path: ?[]const u8, seed: []const u8) !void {
        self.close(allocator);
        self.kind = kind;
        self.original_view = current_view;
        if (current_path) |path| self.original_path = try allocator.dupe(u8, path);
        self.input = try allocator.dupe(u8, seed);
        self.cursor = self.input.len;
        self.selected_history = 0;
    }

    pub fn close(self: *State, allocator: std.mem.Allocator) void {
        if (self.input.len > 0) allocator.free(self.input);
        self.input = &.{};
        self.cursor = 0;
        self.selected_history = 0;
        self.kind = null;
        if (self.original_path) |path| allocator.free(path);
        self.original_path = null;
        self.original_view = .{ .cursor = 0 };
    }

    pub fn isActive(self: *const State) bool {
        return self.kind != null;
    }

    pub fn title(self: *const State) []const u8 {
        const kind = self.kind orelse return "Mini";
        return switch (kind) {
            .find => "Find",
            .goto_line => "Goto",
            .replace => "Replace",
            .save_as => "Save As",
            .open_project => "Open Project",
        };
    }

    pub fn hint(self: *const State) []const u8 {
        const kind = self.kind orelse return "";
        return switch (kind) {
            .find => "Type to preview next match, Enter accepts, Esc restores",
            .goto_line => "Use line or line:column, Enter jumps, Esc restores",
            .replace => "Use find => replace, Enter replaces all, Esc restores",
            .save_as => "Enter a path relative to the project root",
            .open_project => "Enter an absolute or relative project path",
        };
    }

    pub fn labels(self: *const State, allocator: std.mem.Allocator) ![][]const u8 {
        if (self.kind == null) return allocator.alloc([]const u8, 0);
        const history = self.histories.listConst(self.kind.?);
        const items = try allocator.alloc([]const u8, history.items.len);
        for (history.items, 0..) |item, index| items[index] = item;
        return items;
    }

    pub fn insertChar(self: *State, allocator: std.mem.Allocator, char: u8) !void {
        var next = try allocator.alloc(u8, self.input.len + 1);
        @memcpy(next[0..self.cursor], self.input[0..self.cursor]);
        next[self.cursor] = char;
        @memcpy(next[self.cursor + 1 ..], self.input[self.cursor..]);
        allocator.free(self.input);
        self.input = next;
        self.cursor += 1;
    }

    pub fn backspace(self: *State, allocator: std.mem.Allocator) !void {
        if (self.cursor == 0 or self.input.len == 0) return;
        var next = try allocator.alloc(u8, self.input.len - 1);
        @memcpy(next[0 .. self.cursor - 1], self.input[0 .. self.cursor - 1]);
        @memcpy(next[self.cursor - 1 ..], self.input[self.cursor..]);
        allocator.free(self.input);
        self.input = next;
        self.cursor -= 1;
    }

    pub fn deleteForward(self: *State, allocator: std.mem.Allocator) !void {
        if (self.cursor >= self.input.len) return;
        var next = try allocator.alloc(u8, self.input.len - 1);
        @memcpy(next[0..self.cursor], self.input[0..self.cursor]);
        @memcpy(next[self.cursor..], self.input[self.cursor + 1 ..]);
        allocator.free(self.input);
        self.input = next;
    }

    pub fn moveLeft(self: *State) void {
        if (self.cursor > 0) self.cursor -= 1;
    }

    pub fn moveRight(self: *State) void {
        if (self.cursor < self.input.len) self.cursor += 1;
    }

    pub fn moveHome(self: *State) void {
        self.cursor = 0;
    }

    pub fn moveEnd(self: *State) void {
        self.cursor = self.input.len;
    }

    pub fn historyPrevious(self: *State) void {
        const kind = self.kind orelse return;
        const history = self.histories.list(kind);
        if (history.items.len == 0) return;
        self.selected_history = if (self.selected_history + 1 >= history.items.len) history.items.len - 1 else self.selected_history + 1;
    }

    pub fn historyNext(self: *State) void {
        if (self.selected_history == 0) return;
        self.selected_history -= 1;
    }

    pub fn applySelectedHistory(self: *State, allocator: std.mem.Allocator) !void {
        const kind = self.kind orelse return;
        const history = self.histories.list(kind);
        if (history.items.len == 0) return;
        const index = history.items.len - 1 - @min(self.selected_history, history.items.len - 1);
        allocator.free(self.input);
        self.input = try allocator.dupe(u8, history.items[index]);
        self.cursor = self.input.len;
    }

    pub fn rememberInput(self: *State, allocator: std.mem.Allocator) !void {
        const kind = self.kind orelse return;
        const trimmed = std.mem.trim(u8, self.input, " \t\r\n");
        if (trimmed.len == 0) return;
        try rememberValue(self.histories.list(kind), allocator, trimmed);
    }
};

pub fn parseGoto(text: []const u8) ?struct { line: usize, column: usize } {
    const trimmed = std.mem.trim(u8, text, " \t");
    if (trimmed.len == 0) return null;
    if (std.mem.indexOfScalar(u8, trimmed, ':')) |separator| {
        const line = std.fmt.parseInt(usize, trimmed[0..separator], 10) catch return null;
        const column = std.fmt.parseInt(usize, trimmed[separator + 1 ..], 10) catch return null;
        if (line == 0) return null;
        return .{ .line = line, .column = column };
    }
    const line = std.fmt.parseInt(usize, trimmed, 10) catch return null;
    if (line == 0) return null;
    return .{ .line = line, .column = 1 };
}

pub fn parseReplace(text: []const u8) ?struct { needle: []const u8, replacement: []const u8 } {
    const separator = std.mem.indexOf(u8, text, "=>") orelse return null;
    const needle = std.mem.trim(u8, text[0..separator], " \t");
    const replacement = std.mem.trim(u8, text[separator + 2 ..], " \t");
    if (needle.len == 0) return null;
    return .{ .needle = needle, .replacement = replacement };
}

fn rememberValue(items: *std.ArrayList([]const u8), allocator: std.mem.Allocator, value: []const u8) !void {
    for (items.items, 0..) |item, index| {
        if (std.mem.eql(u8, item, value)) {
            allocator.free(items.orderedRemove(index));
            break;
        }
    }
    try items.insert(allocator, 0, try allocator.dupe(u8, value));
    while (items.items.len > 12) allocator.free(items.pop().?);
}

fn deinitStrings(items: *std.ArrayList([]const u8), allocator: std.mem.Allocator) void {
    for (items.items) |item| allocator.free(item);
    items.deinit(allocator);
    items.* = .{};
}

test "mini mode parses goto and replace inputs" {
    const goto_line = parseGoto("12:4").?;
    try std.testing.expectEqual(@as(usize, 12), goto_line.line);
    try std.testing.expectEqual(@as(usize, 4), goto_line.column);

    const replacement = parseReplace("alpha => beta").?;
    try std.testing.expectEqualStrings("alpha", replacement.needle);
    try std.testing.expectEqualStrings("beta", replacement.replacement);
}

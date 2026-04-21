const std = @import("std");
const app_actions = @import("actions.zig");
const mini_mode = @import("mini_mode.zig");

pub const Snapshot = struct {
    keymap_namespace: app_actions.Namespace = .default,
    wrap_editor: bool = false,
    theme_name: []u8,
    explorer_root: []u8,
    open_buffers: std.ArrayList([]const u8) = .{},
    recent_files: std.ArrayList([]const u8) = .{},
    project_history: std.ArrayList([]const u8) = .{},
    find_history: std.ArrayList([]const u8) = .{},
    goto_history: std.ArrayList([]const u8) = .{},
    replace_history: std.ArrayList([]const u8) = .{},
    save_as_history: std.ArrayList([]const u8) = .{},
    open_project_history: std.ArrayList([]const u8) = .{},

    pub fn deinit(self: *Snapshot, allocator: std.mem.Allocator) void {
        allocator.free(self.theme_name);
        allocator.free(self.explorer_root);
        deinitStrings(&self.open_buffers, allocator);
        deinitStrings(&self.recent_files, allocator);
        deinitStrings(&self.project_history, allocator);
        deinitStrings(&self.find_history, allocator);
        deinitStrings(&self.goto_history, allocator);
        deinitStrings(&self.replace_history, allocator);
        deinitStrings(&self.save_as_history, allocator);
        deinitStrings(&self.open_project_history, allocator);
    }
};

pub fn captureFromWorkspace(workspace: anytype, allocator: std.mem.Allocator) !Snapshot {
    var state: Snapshot = .{
        .keymap_namespace = workspace.keymap_namespace,
        .wrap_editor = workspace.wrap_editor,
        .theme_name = try allocator.dupe(u8, @tagName(workspace.theme_name)),
        .explorer_root = try allocator.dupe(u8, workspace.explorer_entries.root_path),
    };
    errdefer state.deinit(allocator);

    for (workspace.buffers.items.items) |buffer| try state.open_buffers.append(allocator, try allocator.dupe(u8, buffer.path));
    for (workspace.buffers.recent_files.items) |item| try state.recent_files.append(allocator, try allocator.dupe(u8, item));
    for (workspace.project_history.items) |item| try state.project_history.append(allocator, try allocator.dupe(u8, item));
    try cloneStrings(&state.find_history, allocator, workspace.mini.histories.find.items);
    try cloneStrings(&state.goto_history, allocator, workspace.mini.histories.goto_line.items);
    try cloneStrings(&state.replace_history, allocator, workspace.mini.histories.replace.items);
    try cloneStrings(&state.save_as_history, allocator, workspace.mini.histories.save_as.items);
    try cloneStrings(&state.open_project_history, allocator, workspace.mini.histories.open_project.items);
    return state;
}

pub fn load(allocator: std.mem.Allocator, project_root: []const u8) !?Snapshot {
    const path = try stateFilePath(allocator, project_root);
    defer allocator.free(path);

    var file = std.fs.openFileAbsolute(path, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer file.close();
    const content = try file.readToEndAlloc(allocator, 1024 * 1024);
    defer allocator.free(content);

    var snapshot: Snapshot = .{
        .theme_name = try allocator.dupe(u8, "agent"),
        .explorer_root = try allocator.dupe(u8, project_root),
    };
    errdefer snapshot.deinit(allocator);

    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trimRight(u8, raw_line, "\r");
        if (line.len == 0) continue;
        if (parseLine(allocator, &snapshot, line)) continue;
    }
    return snapshot;
}

pub fn save(workspace: anytype, allocator: std.mem.Allocator) !void {
    var snapshot = try captureFromWorkspace(workspace, allocator);
    defer snapshot.deinit(allocator);

    const path = try stateFilePath(allocator, workspace.project_root);
    defer allocator.free(path);
    const dir_path = std.fs.path.dirname(path).?;
    try ensureDirAbsolute(dir_path);

    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);
    try buffer.writer(allocator).print("keymap_namespace={s}\n", .{@tagName(snapshot.keymap_namespace)});
    try buffer.writer(allocator).print("wrap_editor={s}\n", .{if (snapshot.wrap_editor) "true" else "false"});
    try buffer.writer(allocator).print("theme_name={s}\n", .{snapshot.theme_name});
    try buffer.writer(allocator).print("explorer_root={s}\n", .{snapshot.explorer_root});
    try appendList(&buffer, allocator, "open_buffer", snapshot.open_buffers.items);
    try appendList(&buffer, allocator, "recent_file", snapshot.recent_files.items);
    try appendList(&buffer, allocator, "project_history", snapshot.project_history.items);
    try appendList(&buffer, allocator, "find_history", snapshot.find_history.items);
    try appendList(&buffer, allocator, "goto_history", snapshot.goto_history.items);
    try appendList(&buffer, allocator, "replace_history", snapshot.replace_history.items);
    try appendList(&buffer, allocator, "save_as_history", snapshot.save_as_history.items);
    try appendList(&buffer, allocator, "open_project_history", snapshot.open_project_history.items);

    var file = try std.fs.createFileAbsolute(path, .{ .truncate = true });
    defer file.close();
    try file.writeAll(buffer.items);
}

pub fn restoreIntoWorkspace(workspace: anytype, allocator: std.mem.Allocator, snapshot: *const Snapshot) !void {
    workspace.keymap_namespace = snapshot.keymap_namespace;
    workspace.wrap_editor = snapshot.wrap_editor;
    workspace.theme_name = @import("theme.zig").parseName(snapshot.theme_name) orelse .agent;
    try workspace.restoreExplorerRoot(allocator, snapshot.explorer_root);
    workspace.buffers.clear(allocator);
    for (snapshot.open_buffers.items) |path| _ = workspace.openFileBuffer(allocator, path) catch {};
    if (workspace.buffers.items.items.len == 0) _ = try workspace.buffers.addBuffer(allocator, "untitled", "");
    workspace.buffers.pane_buffers = .{ 0, 0, 0 };
    try workspace.restoreRecentFiles(allocator, snapshot.recent_files.items);
    try workspace.restoreProjectHistory(allocator, snapshot.project_history.items);
    try replaceHistory(allocator, &workspace.mini.histories.find, snapshot.find_history.items);
    try replaceHistory(allocator, &workspace.mini.histories.goto_line, snapshot.goto_history.items);
    try replaceHistory(allocator, &workspace.mini.histories.replace, snapshot.replace_history.items);
    try replaceHistory(allocator, &workspace.mini.histories.save_as, snapshot.save_as_history.items);
    try replaceHistory(allocator, &workspace.mini.histories.open_project, snapshot.open_project_history.items);
}

fn parseLine(allocator: std.mem.Allocator, snapshot: *Snapshot, line: []const u8) bool {
    if (splitPrefix(line, "keymap_namespace=")) |value| {
        snapshot.keymap_namespace = app_actions.parseNamespace(value) orelse .default;
        return true;
    }
    if (splitPrefix(line, "wrap_editor=")) |value| {
        snapshot.wrap_editor = std.mem.eql(u8, value, "true");
        return true;
    }
    if (splitPrefix(line, "theme_name=")) |value| {
        allocator.free(snapshot.theme_name);
        snapshot.theme_name = allocator.dupe(u8, value) catch return true;
        return true;
    }
    if (splitPrefix(line, "explorer_root=")) |value| {
        allocator.free(snapshot.explorer_root);
        snapshot.explorer_root = allocator.dupe(u8, value) catch return true;
        return true;
    }
    if (splitPrefix(line, "open_buffer=")) |value| {
        snapshot.open_buffers.append(allocator, allocator.dupe(u8, value) catch return true) catch {};
        return true;
    }
    if (splitPrefix(line, "recent_file=")) |value| {
        snapshot.recent_files.append(allocator, allocator.dupe(u8, value) catch return true) catch {};
        return true;
    }
    if (splitPrefix(line, "project_history=")) |value| {
        snapshot.project_history.append(allocator, allocator.dupe(u8, value) catch return true) catch {};
        return true;
    }
    if (splitPrefix(line, "find_history=")) |value| {
        snapshot.find_history.append(allocator, allocator.dupe(u8, value) catch return true) catch {};
        return true;
    }
    if (splitPrefix(line, "goto_history=")) |value| {
        snapshot.goto_history.append(allocator, allocator.dupe(u8, value) catch return true) catch {};
        return true;
    }
    if (splitPrefix(line, "replace_history=")) |value| {
        snapshot.replace_history.append(allocator, allocator.dupe(u8, value) catch return true) catch {};
        return true;
    }
    if (splitPrefix(line, "save_as_history=")) |value| {
        snapshot.save_as_history.append(allocator, allocator.dupe(u8, value) catch return true) catch {};
        return true;
    }
    if (splitPrefix(line, "open_project_history=")) |value| {
        snapshot.open_project_history.append(allocator, allocator.dupe(u8, value) catch return true) catch {};
        return true;
    }
    return false;
}

fn stateFilePath(allocator: std.mem.Allocator, project_root: []const u8) ![]u8 {
    return std.fs.path.join(allocator, &.{ project_root, ".ziged", "project-state.txt" });
}

fn splitPrefix(line: []const u8, prefix: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, line, prefix)) return null;
    return line[prefix.len..];
}

fn appendList(buffer: *std.ArrayList(u8), allocator: std.mem.Allocator, prefix: []const u8, values: []const []const u8) !void {
    var writer = buffer.writer(allocator);
    for (values) |value| try writer.print("{s}={s}\n", .{ prefix, value });
}

fn cloneStrings(out: *std.ArrayList([]const u8), allocator: std.mem.Allocator, values: []const []const u8) !void {
    for (values) |value| try out.append(allocator, try allocator.dupe(u8, value));
}

fn replaceHistory(allocator: std.mem.Allocator, out: *std.ArrayList([]const u8), values: []const []const u8) !void {
    deinitStrings(out, allocator);
    for (values) |value| try out.append(allocator, try allocator.dupe(u8, value));
}

fn deinitStrings(items: *std.ArrayList([]const u8), allocator: std.mem.Allocator) void {
    for (items.items) |item| allocator.free(item);
    items.deinit(allocator);
    items.* = .{};
}

fn ensureDirAbsolute(path: []const u8) !void {
    std.fs.makeDirAbsolute(path) catch |err| switch (err) {
        error.PathAlreadyExists => return,
        error.FileNotFound => {
            const parent = std.fs.path.dirname(path) orelse return err;
            if (std.mem.eql(u8, parent, path)) return err;
            try ensureDirAbsolute(parent);
            try ensureDirAbsolute(path);
        },
        else => return err,
    };
}

test "project state parses saved lines" {
    var snapshot = (try loadFromText(std.testing.allocator,
        \\keymap_namespace=helix
        \\wrap_editor=true
        \\theme_name=solar
        \\explorer_root=C:\work\repo
        \\open_buffer=src/app.zig
        \\find_history=workspace
    )).?;
    defer snapshot.deinit(std.testing.allocator);

    try std.testing.expectEqual(app_actions.Namespace.helix, snapshot.keymap_namespace);
    try std.testing.expect(snapshot.wrap_editor);
    try std.testing.expectEqualStrings("solar", snapshot.theme_name);
    try std.testing.expectEqual(@as(usize, 1), snapshot.open_buffers.items.len);
    try std.testing.expectEqual(@as(usize, 1), snapshot.find_history.items.len);
}

fn loadFromText(allocator: std.mem.Allocator, content: []const u8) !?Snapshot {
    var snapshot: Snapshot = .{
        .theme_name = try allocator.dupe(u8, "agent"),
        .explorer_root = try allocator.dupe(u8, "."),
    };
    errdefer snapshot.deinit(allocator);

    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |line| _ = parseLine(allocator, &snapshot, std.mem.trimRight(u8, line, "\r"));
    return snapshot;
}

const std = @import("std");
const ziggy = @import("ziggy");
const app_const = @import("constants.zig");
const BufferRecord = @import("buffer_record.zig");

const BufferManager = @This();

items: std.ArrayList(BufferRecord) = .{},
recent_files: std.ArrayList([]const u8) = .{},
pane_buffers: [app_const.pane_slots]usize = .{ 0, 0, 0 },

pub fn deinit(self: *BufferManager, allocator: std.mem.Allocator) void {
    self.clear(allocator);
}

pub fn clear(self: *BufferManager, allocator: std.mem.Allocator) void {
    for (self.recent_files.items) |item| allocator.free(item);
    self.recent_files.deinit(allocator);
    self.recent_files = .{};
    for (self.items.items) |*buffer| buffer.deinit(allocator);
    self.items.deinit(allocator);
    self.items = .{};
    self.pane_buffers = .{ 0, 0, 0 };
}

pub fn bootstrap(self: *BufferManager, allocator: std.mem.Allocator, root_path: []const u8, initial: []const u8) !void {
    self.clear(allocator);
    _ = try self.addBuffer(allocator, "src/session.zig", initial);
    const default_candidates = [_][]const u8{ "src/main.zig", "build.zig", "README.md" };
    for (default_candidates) |candidate| {
        _ = self.openFileBuffer(allocator, candidate, root_path) catch {};
    }
    self.pane_buffers = .{
        0,
        app_const.clampIndex(1, self.items.items.len),
        app_const.clampIndex(2, self.items.items.len),
    };
}

pub fn tabLabels(self: *const BufferManager, allocator: std.mem.Allocator) ![][]const u8 {
    var labels = try allocator.alloc([]const u8, self.items.items.len);
    for (self.items.items, 0..) |buffer, index| {
        labels[index] = if (buffer.dirty)
            try std.fmt.allocPrint(allocator, "{s}*", .{buffer.title})
        else
            buffer.title;
    }
    return labels;
}

pub fn bufferIndexByPath(self: *const BufferManager, path: []const u8) ?usize {
    for (self.items.items, 0..) |buffer, index| {
        if (std.mem.eql(u8, buffer.path, path)) return index;
    }
    return null;
}

pub fn addBuffer(self: *BufferManager, allocator: std.mem.Allocator, path: []const u8, content: []const u8) !usize {
    try self.items.append(allocator, try BufferRecord.init(allocator, path, content));
    const index = self.items.items.len - 1;
    try self.addRecentFile(allocator, path);
    return index;
}

pub fn addRecentFile(self: *BufferManager, allocator: std.mem.Allocator, path: []const u8) !void {
    for (self.recent_files.items, 0..) |item, index| {
        if (std.mem.eql(u8, item, path)) {
            allocator.free(self.recent_files.orderedRemove(index));
            break;
        }
    }
    try self.recent_files.insert(allocator, 0, try allocator.dupe(u8, path));
    while (self.recent_files.items.len > 10) allocator.free(self.recent_files.pop().?);
}

pub fn restoreRecentFiles(self: *BufferManager, allocator: std.mem.Allocator, paths: []const []const u8) !void {
    for (self.recent_files.items) |item| allocator.free(item);
    self.recent_files.deinit(allocator);
    self.recent_files = .{};
    for (paths) |path| try self.recent_files.append(allocator, try allocator.dupe(u8, path));
}

pub fn openFileBuffer(self: *BufferManager, allocator: std.mem.Allocator, path: []const u8, root_path: []const u8) !usize {
    if (self.bufferIndexByPath(path)) |existing| {
        try self.addRecentFile(allocator, path);
        return existing;
    }
    const disk_path = if (std.fs.path.isAbsolute(path))
        try allocator.dupe(u8, path)
    else
        try std.fs.path.join(allocator, &.{ root_path, path });
    defer allocator.free(disk_path);

    const content = std.fs.cwd().readFileAlloc(allocator, disk_path, 1024 * 1024) catch |err| switch (err) {
        error.IsDir => return error.IsDir,
        else => return err,
    };
    defer allocator.free(content);
    return try self.addBuffer(allocator, path, content);
}

pub fn saveBuffer(self: *BufferManager, allocator: std.mem.Allocator, index: usize, root_path: []const u8) !usize {
    if (self.items.items.len == 0) return 0;
    const clamped = app_const.clampIndex(index, self.items.items.len);
    const buffer = &self.items.items[clamped];
    const disk_path = try resolveDiskPath(allocator, buffer.path, root_path);
    defer allocator.free(disk_path);

    try writeFileAbsolute(disk_path, buffer.content);
    buffer.dirty = false;
    try self.addRecentFile(allocator, buffer.path);
    return clamped;
}

pub fn saveAll(self: *BufferManager, allocator: std.mem.Allocator, root_path: []const u8) !usize {
    var saved: usize = 0;
    for (self.items.items, 0..) |_, index| {
        _ = try self.saveBuffer(allocator, index, root_path);
        saved += 1;
    }
    return saved;
}

pub fn reloadBuffer(self: *BufferManager, allocator: std.mem.Allocator, index: usize, root_path: []const u8) !usize {
    if (self.items.items.len == 0) return 0;
    const clamped = app_const.clampIndex(index, self.items.items.len);
    const buffer = &self.items.items[clamped];
    const disk_path = try resolveDiskPath(allocator, buffer.path, root_path);
    defer allocator.free(disk_path);

    const content = try std.fs.cwd().readFileAlloc(allocator, disk_path, 1024 * 1024);
    defer allocator.free(content);
    try buffer.setContent(allocator, content);
    buffer.dirty = false;
    return clamped;
}

pub fn reloadAll(self: *BufferManager, allocator: std.mem.Allocator, root_path: []const u8) !usize {
    var reloaded: usize = 0;
    for (self.items.items, 0..) |_, index| {
        _ = try self.reloadBuffer(allocator, index, root_path);
        reloaded += 1;
    }
    return reloaded;
}

pub fn renameBuffer(self: *BufferManager, allocator: std.mem.Allocator, index: usize, path: []const u8) !usize {
    if (self.items.items.len == 0) return 0;
    const clamped = app_const.clampIndex(index, self.items.items.len);
    try self.items.items[clamped].setPath(allocator, path);
    return clamped;
}

pub fn closeBuffer(self: *BufferManager, allocator: std.mem.Allocator, index: usize) void {
    if (self.items.items.len == 0) return;
    const clamped = app_const.clampIndex(index, self.items.items.len);
    var removed = self.items.orderedRemove(clamped);
    removed.deinit(allocator);
    for (&self.pane_buffers) |*pane_index| {
        if (self.items.items.len == 0) {
            pane_index.* = 0;
        } else if (pane_index.* >= clamped and pane_index.* > 0) {
            pane_index.* -= 1;
        }
        pane_index.* = app_const.clampIndex(pane_index.*, self.items.items.len);
    }
}

pub fn closeOtherBuffers(self: *BufferManager, allocator: std.mem.Allocator, keep_index: usize) usize {
    if (self.items.items.len <= 1) return self.items.items.len;
    const keep = app_const.clampIndex(keep_index, self.items.items.len);
    var survivors: std.ArrayList(BufferRecord) = .{};
    survivors.append(allocator, self.items.items[keep]) catch return self.items.items.len;

    for (self.items.items, 0..) |*buffer, index| {
        if (index == keep) continue;
        buffer.deinit(allocator);
    }
    self.items.deinit(allocator);
    self.items = survivors;
    self.pane_buffers = .{ 0, 0, 0 };
    return self.items.items.len;
}

pub fn currentBufferIndex(self: *const BufferManager, focused_pane: usize) usize {
    const slot = if (focused_pane == 0) 0 else @min(focused_pane - 1, app_const.pane_slots - 1);
    return app_const.clampIndex(self.pane_buffers[slot], self.items.items.len);
}

pub fn saveEditorToPaneBuffer(
    self: *BufferManager,
    allocator: std.mem.Allocator,
    focused_pane: usize,
    editor: *ziggy.Editor,
    viewport: ziggy.TextArea.Viewport,
) !void {
    if (self.items.items.len == 0) return;
    const index = self.currentBufferIndex(focused_pane);
    var buffer = &self.items.items[index];
    const content_changed = !std.mem.eql(u8, buffer.content, editor.value);
    if (content_changed) try buffer.setContent(allocator, editor.value);
    buffer.view = ziggy.EditorViewState.capture(editor, viewport);
    if (content_changed) buffer.dirty = true;
}

pub fn loadBufferIntoEditor(
    self: *BufferManager,
    allocator: std.mem.Allocator,
    editor: *ziggy.Editor,
    viewport: *ziggy.TextArea.Viewport,
    index: usize,
) !usize {
    if (self.items.items.len == 0) return 0;
    const clamped = app_const.clampIndex(index, self.items.items.len);
    const buffer = &self.items.items[clamped];
    try editor.setText(allocator, buffer.content, buffer.view.cursor);
    viewport.* = buffer.view.viewport;
    ziggy.EditorViewState.restore(editor, buffer.view);
    return clamped;
}

pub fn assignBufferToFocusedPane(
    self: *BufferManager,
    allocator: std.mem.Allocator,
    editor: *ziggy.Editor,
    viewport: *ziggy.TextArea.Viewport,
    focused_pane: usize,
    buffer_index: usize,
) !usize {
    if (self.items.items.len == 0) return 0;
    const slot = if (focused_pane == 0) 0 else @min(focused_pane - 1, app_const.pane_slots - 1);
    self.pane_buffers[slot] = app_const.clampIndex(buffer_index, self.items.items.len);
    return try self.loadBufferIntoEditor(allocator, editor, viewport, self.pane_buffers[slot]);
}

pub fn switchToPaneBuffer(
    self: *BufferManager,
    allocator: std.mem.Allocator,
    editor: *ziggy.Editor,
    viewport: *ziggy.TextArea.Viewport,
    focused_pane: usize,
) !usize {
    return self.loadBufferIntoEditor(allocator, editor, viewport, self.currentBufferIndex(focused_pane));
}

fn resolveDiskPath(allocator: std.mem.Allocator, path: []const u8, root_path: []const u8) ![]u8 {
    return if (std.fs.path.isAbsolute(path))
        allocator.dupe(u8, path)
    else
        std.fs.path.join(allocator, &.{ root_path, path });
}

fn writeFileAbsolute(path: []const u8, content: []const u8) !void {
    if (std.fs.path.dirname(path)) |dir_path| try ensureDirAbsolute(dir_path);
    var file = try std.fs.createFileAbsolute(path, .{ .truncate = true });
    defer file.close();
    try file.writeAll(content);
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

test "buffer manager saves and reloads buffers against project root" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.makePath("src");
    {
        var file = try tmp.dir.createFile("src/sample.zig", .{});
        defer file.close();
        try file.writeAll("const value = 1;\n");
    }

    const root_path = try tmp.dir.realpathAlloc(std.testing.allocator, ".");
    defer std.testing.allocator.free(root_path);

    var manager: BufferManager = .{};
    defer manager.deinit(std.testing.allocator);

    const index = try manager.openFileBuffer(std.testing.allocator, "src/sample.zig", root_path);
    try std.testing.expectEqualStrings("const value = 1;\n", manager.items.items[index].content);

    try manager.items.items[index].setContent(std.testing.allocator, "const value = 2;\n");
    manager.items.items[index].dirty = true;
    _ = try manager.saveBuffer(std.testing.allocator, index, root_path);
    try std.testing.expect(!manager.items.items[index].dirty);

    const saved = try tmp.dir.readFileAlloc(std.testing.allocator, "src/sample.zig", 1024);
    defer std.testing.allocator.free(saved);
    try std.testing.expectEqualStrings("const value = 2;\n", saved);

    {
        var file = try tmp.dir.createFile("src/sample.zig", .{ .truncate = true });
        defer file.close();
        try file.writeAll("const value = 3;\n");
    }

    _ = try manager.reloadBuffer(std.testing.allocator, index, root_path);
    try std.testing.expectEqualStrings("const value = 3;\n", manager.items.items[index].content);
}

test "buffer manager closes buffers and preserves requested survivor" {
    var manager: BufferManager = .{};
    defer manager.deinit(std.testing.allocator);

    _ = try manager.addBuffer(std.testing.allocator, "a.zig", "a");
    _ = try manager.addBuffer(std.testing.allocator, "b.zig", "b");
    _ = try manager.addBuffer(std.testing.allocator, "c.zig", "c");

    manager.closeBuffer(std.testing.allocator, 1);
    try std.testing.expectEqual(@as(usize, 2), manager.items.items.len);
    try std.testing.expectEqualStrings("a.zig", manager.items.items[0].path);
    try std.testing.expectEqualStrings("c.zig", manager.items.items[1].path);

    _ = manager.closeOtherBuffers(std.testing.allocator, 1);
    try std.testing.expectEqual(@as(usize, 1), manager.items.items.len);
    try std.testing.expectEqualStrings("c.zig", manager.items.items[0].path);
}

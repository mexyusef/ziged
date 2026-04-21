const std = @import("std");
const app_const = @import("constants.zig");

const FileTree = @This();

root_path: []u8,
items: std.ArrayList([]const u8) = .{},
paths: std.ArrayList([]const u8) = .{},
is_dir: std.ArrayList(bool) = .{},
is_parent: std.ArrayList(bool) = .{},
expanded_dirs: std.ArrayList([]const u8) = .{},

const Child = struct {
    name: []u8,
    abs_path: []u8,
    is_dir: bool,
};

pub fn init(allocator: std.mem.Allocator, root_path: []const u8) !FileTree {
    const resolved_root = try resolveAbsolutePath(allocator, root_path);
    errdefer allocator.free(resolved_root);
    var tree: FileTree = .{
        .root_path = resolved_root,
    };
    try tree.expanded_dirs.append(allocator, try allocator.dupe(u8, tree.root_path));
    try tree.reload(allocator);
    return tree;
}

pub fn deinit(self: *FileTree, allocator: std.mem.Allocator) void {
    allocator.free(self.root_path);
    clearOwnedStrings(allocator, &self.items);
    clearOwnedStrings(allocator, &self.paths);
    clearOwnedStrings(allocator, &self.expanded_dirs);
    self.is_dir.deinit(allocator);
    self.is_parent.deinit(allocator);
}

pub fn setRoot(self: *FileTree, allocator: std.mem.Allocator, path: []const u8) !void {
    const resolved_root = try resolveAbsolutePath(allocator, path);
    errdefer allocator.free(resolved_root);
    allocator.free(self.root_path);
    self.root_path = resolved_root;
    clearOwnedStrings(allocator, &self.expanded_dirs);
    try self.expanded_dirs.append(allocator, try allocator.dupe(u8, self.root_path));
    try self.reload(allocator);
}

pub fn reload(self: *FileTree, allocator: std.mem.Allocator) !void {
    clearOwnedStrings(allocator, &self.items);
    clearOwnedStrings(allocator, &self.paths);
    self.is_dir.deinit(allocator);
    self.is_dir = .{};
    self.is_parent.deinit(allocator);
    self.is_parent = .{};

    try self.appendEntry(
        allocator,
        try std.fmt.allocPrint(allocator, ".. [{s}]", .{std.fs.path.basename(self.root_path)}),
        self.root_path,
        true,
        true,
    );
    try self.appendDirectory(allocator, self.root_path, 0);
}

pub fn pathAt(self: *const FileTree, index: usize) []const u8 {
    return self.paths.items[app_const.clampIndex(index, self.paths.items.len)];
}

pub fn labelAt(self: *const FileTree, index: usize) []const u8 {
    return self.items.items[app_const.clampIndex(index, self.items.items.len)];
}

pub fn isDirAt(self: *const FileTree, index: usize) bool {
    return self.is_dir.items[app_const.clampIndex(index, self.is_dir.items.len)];
}

pub fn isParentAt(self: *const FileTree, index: usize) bool {
    return self.is_parent.items[app_const.clampIndex(index, self.is_parent.items.len)];
}

pub fn toggleDirAt(self: *FileTree, allocator: std.mem.Allocator, index: usize) !void {
    if (self.items.items.len == 0) return;
    const clamped = app_const.clampIndex(index, self.items.items.len);
    if (!self.is_dir.items[clamped] or self.is_parent.items[clamped]) return;
    const path = self.paths.items[clamped];
    if (self.expandedIndex(path)) |expanded_index| {
        allocator.free(self.expanded_dirs.orderedRemove(expanded_index));
    } else {
        try self.expanded_dirs.append(allocator, try allocator.dupe(u8, path));
    }
    try self.reload(allocator);
}

fn appendDirectory(self: *FileTree, allocator: std.mem.Allocator, dir_path: []const u8, depth: usize) !void {
    var dir = try std.fs.openDirAbsolute(dir_path, .{ .iterate = true });
    defer dir.close();

    var children = std.ArrayList(Child){};
    defer {
        for (children.items) |child| {
            allocator.free(child.name);
            allocator.free(child.abs_path);
        }
        children.deinit(allocator);
    }

    var iter = dir.iterate();
    while (try iter.next()) |entry| {
        if (std.mem.eql(u8, entry.name, ".zig-cache") or std.mem.eql(u8, entry.name, "zig-out")) continue;
        const child_abs = try std.fs.path.join(allocator, &.{ dir_path, entry.name });
        try children.append(allocator, .{
            .name = try allocator.dupe(u8, entry.name),
            .abs_path = child_abs,
            .is_dir = entry.kind == .directory,
        });
    }

    std.mem.sort(Child, children.items, {}, struct {
        fn lessThan(_: void, lhs: Child, rhs: Child) bool {
            if (lhs.is_dir != rhs.is_dir) return lhs.is_dir and !rhs.is_dir;
            return std.ascii.lessThanIgnoreCase(lhs.name, rhs.name);
        }
    }.lessThan);

    for (children.items) |child| {
        const indent = try allocator.alloc(u8, depth * 2);
        defer allocator.free(indent);
        @memset(indent, ' ');
        const suffix = if (child.is_dir) "/" else "";
        const label = try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{ indent, child.name, suffix });
        try self.appendEntry(allocator, label, child.abs_path, child.is_dir, false);
        if (child.is_dir and self.isExpanded(child.abs_path)) {
            try self.appendDirectory(allocator, child.abs_path, depth + 1);
        }
    }
}

fn appendEntry(self: *FileTree, allocator: std.mem.Allocator, label: []u8, path: []const u8, entry_is_dir: bool, entry_is_parent: bool) !void {
    try self.items.append(allocator, label);
    try self.paths.append(allocator, try allocator.dupe(u8, path));
    try self.is_dir.append(allocator, entry_is_dir);
    try self.is_parent.append(allocator, entry_is_parent);
}

fn isExpanded(self: *const FileTree, path: []const u8) bool {
    return self.expandedIndex(path) != null;
}

fn expandedIndex(self: *const FileTree, path: []const u8) ?usize {
    for (self.expanded_dirs.items, 0..) |expanded, index| {
        if (std.mem.eql(u8, expanded, path)) return index;
    }
    return null;
}

fn clearOwnedStrings(allocator: std.mem.Allocator, items: *std.ArrayList([]const u8)) void {
    for (items.items) |item| allocator.free(item);
    items.deinit(allocator);
    items.* = .{};
}

fn resolveAbsolutePath(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    if (std.fs.path.isAbsolute(path)) {
        return std.fs.cwd().realpathAlloc(allocator, path) catch try allocator.dupe(u8, path);
    }
    return std.fs.cwd().realpathAlloc(allocator, path);
}

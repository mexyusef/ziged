const std = @import("std");
const ziggy = @import("ziggy");

const BufferRecord = @This();

path: []u8,
title: []u8,
content: []u8,
view: ziggy.EditorViewState.Snapshot = .{ .cursor = 0 },
dirty: bool = false,

pub fn init(allocator: std.mem.Allocator, path: []const u8, content: []const u8) !BufferRecord {
    return .{
        .path = try allocator.dupe(u8, path),
        .title = try allocator.dupe(u8, std.fs.path.basename(path)),
        .content = try allocator.dupe(u8, content),
    };
}

pub fn deinit(self: *BufferRecord, allocator: std.mem.Allocator) void {
    allocator.free(self.path);
    allocator.free(self.title);
    allocator.free(self.content);
}

pub fn setContent(self: *BufferRecord, allocator: std.mem.Allocator, content: []const u8) !void {
    allocator.free(self.content);
    self.content = try allocator.dupe(u8, content);
}

pub fn setPath(self: *BufferRecord, allocator: std.mem.Allocator, path: []const u8) !void {
    allocator.free(self.path);
    allocator.free(self.title);
    self.path = try allocator.dupe(u8, path);
    self.title = try allocator.dupe(u8, std.fs.path.basename(path));
}

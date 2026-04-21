const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("../workspace.zig");
const search = @import("../search.zig");

pub fn buildEntries(allocator: std.mem.Allocator, workspace: *const WorkspaceState) ![]ziggy.PaletteController.Entry {
    var files = try search.collectProjectFiles(allocator, workspace.project_root);
    defer {
        for (files.items) |file| allocator.free(file);
        files.deinit(allocator);
    }

    const entries = try allocator.alloc(ziggy.PaletteController.Entry, files.items.len);
    for (files.items, 0..) |file, index| {
        entries[index] = .{
            .label = try allocator.dupe(u8, file),
            .value = try allocator.dupe(u8, file),
            .detail = try std.fmt.allocPrint(allocator, "project file: {s}", .{file}),
        };
    }
    return entries;
}

const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("../workspace.zig");

pub fn buildEntries(allocator: std.mem.Allocator, workspace: *const WorkspaceState) ![]ziggy.PaletteController.Entry {
    const entries = try allocator.alloc(ziggy.PaletteController.Entry, workspace.buffers.recent_files.items.len);
    for (workspace.buffers.recent_files.items, 0..) |path, index| {
        entries[index] = .{
            .label = try allocator.dupe(u8, path),
            .value = try allocator.dupe(u8, path),
            .detail = try std.fmt.allocPrint(allocator, "recent file: {s}", .{path}),
        };
    }
    return entries;
}

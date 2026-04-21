const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("../workspace.zig");

pub fn buildEntries(allocator: std.mem.Allocator, workspace: *const WorkspaceState) ![]ziggy.PaletteController.Entry {
    const entries = try allocator.alloc(ziggy.PaletteController.Entry, workspace.buffers.items.items.len);
    for (workspace.buffers.items.items, 0..) |buffer, index| {
        entries[index] = .{
            .label = try allocator.dupe(u8, buffer.title),
            .value = try allocator.dupe(u8, buffer.path),
            .detail = try std.fmt.allocPrint(allocator, "{s}{s}", .{
                if (buffer.dirty) "* " else "",
                buffer.path,
            }),
        };
    }
    return entries;
}

const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("../workspace.zig");

pub fn buildEntries(allocator: std.mem.Allocator, workspace: *const WorkspaceState) ![]ziggy.PaletteController.Entry {
    const entries = try allocator.alloc(ziggy.PaletteController.Entry, workspace.symbol_entries.items.len);
    for (workspace.symbol_entries.items, 0..) |entry, index| {
        entries[index] = .{
            .label = try allocator.dupe(u8, entry),
            .value = try allocator.dupe(u8, entry),
            .detail = try std.fmt.allocPrint(allocator, "symbol: {s}", .{entry}),
        };
    }
    return entries;
}

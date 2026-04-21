const std = @import("std");
const ziggy = @import("ziggy");
const theme = @import("../theme.zig");

pub fn buildEntries(allocator: std.mem.Allocator) ![]ziggy.PaletteController.Entry {
    const names = theme.themeNames();
    const entries = try allocator.alloc(ziggy.PaletteController.Entry, names.len);
    for (names, 0..) |name, index| {
        entries[index] = .{
            .label = try allocator.dupe(u8, name),
            .value = try allocator.dupe(u8, name),
            .detail = try std.fmt.allocPrint(allocator, "theme: {s}", .{name}),
        };
    }
    return entries;
}

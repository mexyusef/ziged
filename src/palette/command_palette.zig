const std = @import("std");
const ziggy = @import("ziggy");
const registry = @import("../command_registry.zig");

pub fn buildEntries(allocator: std.mem.Allocator) ![]ziggy.PaletteController.Entry {
    return registry.buildPaletteEntries(allocator);
}

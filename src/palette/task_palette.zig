const std = @import("std");
const ziggy = @import("ziggy");
const task_runner = @import("../task_runner.zig");

pub fn buildEntries(allocator: std.mem.Allocator) ![]ziggy.PaletteController.Entry {
    const entries = try allocator.alloc(ziggy.PaletteController.Entry, task_runner.all.len);
    for (task_runner.all, 0..) |task, index| {
        entries[index] = .{
            .label = try allocator.dupe(u8, task.label),
            .value = try allocator.dupe(u8, @tagName(task.id)),
            .detail = try allocator.dupe(u8, task.command),
        };
    }
    return entries;
}

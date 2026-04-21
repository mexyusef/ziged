const std = @import("std");
const ziggy = @import("ziggy");

pub const Mode = enum {
    commands,
    buffers,
    files,
    symbols,
    recent_files,
    search_results,
    clipboard,
    recent_projects,
    themes,
    tasks,
    vcs,
};

pub fn clearOwnedEntries(allocator: std.mem.Allocator, entries: *std.ArrayList(ziggy.PaletteController.Entry)) void {
    for (entries.items) |entry| {
        allocator.free(entry.label);
        if (entry.value) |value| allocator.free(value);
        if (entry.detail) |detail| allocator.free(detail);
    }
    entries.deinit(allocator);
    entries.* = .{};
}

const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("../workspace.zig");
const search = @import("../search.zig");

pub fn buildEntries(allocator: std.mem.Allocator, workspace: *const WorkspaceState) ![]ziggy.PaletteController.Entry {
    var projects = try search.collectRecentProjects(allocator, workspace.project_root);
    defer {
        for (projects.items) |project| allocator.free(project);
        projects.deinit(allocator);
    }

    for (workspace.project_history.items) |project| {
        try search.appendUniquePath(allocator, &projects, project);
    }

    const entries = try allocator.alloc(ziggy.PaletteController.Entry, projects.items.len);
    for (projects.items, 0..) |project, index| {
        entries[index] = .{
            .label = try allocator.dupe(u8, std.fs.path.basename(project)),
            .value = try allocator.dupe(u8, project),
            .detail = try allocator.dupe(u8, project),
        };
    }
    return entries;
}

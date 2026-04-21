const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("../workspace.zig");
const search = @import("../search.zig");

pub fn buildEntries(allocator: std.mem.Allocator, workspace: *const WorkspaceState) ![]ziggy.PaletteController.Entry {
    var matches = try search.collectTextMatches(allocator, workspace.project_root, workspace.palette_query, 50);
    defer search.deinitMatches(allocator, &matches);

    const entries = try allocator.alloc(ziggy.PaletteController.Entry, matches.items.len);
    for (matches.items, 0..) |match, index| {
        entries[index] = .{
            .label = try std.fmt.allocPrint(allocator, "{s}:{d}:{d}", .{ match.path, match.line, match.column }),
            .value = try std.fmt.allocPrint(allocator, "{s}:{d}:{d}", .{ match.path, match.line, match.column }),
            .detail = try allocator.dupe(u8, match.preview),
        };
    }
    return entries;
}

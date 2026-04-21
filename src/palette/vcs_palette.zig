const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("../workspace.zig");

pub fn buildEntries(allocator: std.mem.Allocator, workspace: *const WorkspaceState) ![]ziggy.PaletteController.Entry {
    const command_count: usize = 3;
    const item_count = if (workspace.vcs_entries.items.len == 0) 1 else workspace.vcs_entries.items.len;
    const entries = try allocator.alloc(ziggy.PaletteController.Entry, command_count + item_count);

    entries[0] = .{
        .label = try allocator.dupe(u8, "Refresh VCS Status"),
        .value = try allocator.dupe(u8, "__refresh__"),
        .detail = try allocator.dupe(u8, "reload git status for the active project"),
    };
    entries[1] = .{
        .label = try allocator.dupe(u8, "Show Git Diff Stat"),
        .value = try allocator.dupe(u8, "__diff_stat__"),
        .detail = try allocator.dupe(u8, "append git diff --stat output to the terminal"),
    };
    entries[2] = .{
        .label = try allocator.dupe(u8, "Open Project Root"),
        .value = try allocator.dupe(u8, "__project_root__"),
        .detail = try allocator.dupe(u8, workspace.project_root),
    };

    if (workspace.vcs_entries.items.len == 0) {
        entries[3] = .{
            .label = try allocator.dupe(u8, "No VCS changes"),
            .value = null,
            .detail = try allocator.dupe(u8, "git status is clean or unavailable"),
        };
        return entries;
    }

    for (workspace.vcs_entries.items, 0..) |entry, index| {
        entries[command_count + index] = .{
            .label = try allocator.dupe(u8, entry),
            .value = try allocator.dupe(u8, entry),
            .detail = try std.fmt.allocPrint(
                allocator,
                "branch {s} ahead {d} behind {d} changed {d} untracked {d}",
                .{
                    workspace.vcs.branch orelse "(none)",
                    workspace.vcs.ahead,
                    workspace.vcs.behind,
                    workspace.vcs.changed,
                    workspace.vcs.untracked,
                },
            ),
        };
    }
    return entries;
}

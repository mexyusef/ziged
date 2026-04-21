const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("../workspace.zig");

pub fn buildEntries(allocator: std.mem.Allocator, workspace: *const WorkspaceState) ![]ziggy.PaletteController.Entry {
    var count: usize = workspace.clipboard_history.items.len + 1;
    if (workspace.editor.selectedRange() != null) count += 1;
    if (workspace.editor.lineCount() > 0) count += 1;

    const entries = try allocator.alloc(ziggy.PaletteController.Entry, count);
    var index: usize = 0;

    entries[index] = .{
        .label = try allocator.dupe(u8, "Clear Clipboard History"),
        .value = try allocator.dupe(u8, "__clear__"),
        .detail = try allocator.dupe(u8, "remove stored clipboard items from ziged history"),
    };
    index += 1;

    if (workspace.editor.selectedRange()) |range| {
        const selected = workspace.editor.value[range.start..range.end];
        entries[index] = .{
            .label = try allocator.dupe(u8, "Selection"),
            .value = try allocator.dupe(u8, selected),
            .detail = try allocator.dupe(u8, selected),
        };
        index += 1;
    }

    const line = currentLineText(workspace);
    entries[index] = .{
        .label = try allocator.dupe(u8, "Current Line"),
        .value = try allocator.dupe(u8, line),
        .detail = try allocator.dupe(u8, line),
    };
    index += 1;

    for (workspace.clipboard_history.items) |item| {
        entries[index] = .{
            .label = try allocator.dupe(u8, "Clipboard"),
            .value = try allocator.dupe(u8, item),
            .detail = try std.fmt.allocPrint(allocator, "stored snippet: {s}", .{item}),
        };
        index += 1;
    }

    return entries;
}

fn currentLineText(workspace: *const WorkspaceState) []const u8 {
    var lines = std.mem.splitScalar(u8, workspace.editor.value, '\n');
    var line_index: usize = 0;
    while (lines.next()) |line| : (line_index += 1) {
        if (line_index == workspace.editor.currentLine()) return line;
    }
    return workspace.editor.value;
}

const std = @import("std");
const ziggy = @import("ziggy");
const WorkspaceState = @import("workspace.zig");

pub fn handleEditorKey(
    state: *WorkspaceState,
    allocator: std.mem.Allocator,
    key: ziggy.Key,
    suggestions: []const ziggy.Completion.Item,
    visible_editor_height: usize,
) !bool {
    return state.handleEditorKey(allocator, key, suggestions, visible_editor_height);
}

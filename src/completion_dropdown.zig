const std = @import("std");
const ziggy = @import("ziggy");

pub fn build(
    allocator: std.mem.Allocator,
    popup: *ziggy.Completion.State,
    theme: ziggy.AgentTheme,
) !?*const ziggy.Node {
    return ziggy.AutocompletePopup.build(allocator, popup, .{
        .title = "Completions",
        .hint = "Tab accepts",
        .style = theme.pane,
        .selected_style = theme.selected_alt,
        .box_style = theme.pane,
        .border_style = theme.border_style,
    });
}

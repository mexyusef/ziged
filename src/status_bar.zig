const std = @import("std");
const ziggy = @import("ziggy");

pub const State = struct {
    status_text: []const u8,
    project_name: []const u8,
    buffer_path: []const u8,
    buffer_dirty: bool,
    keymap_namespace: []const u8,
    mini_mode: ?[]const u8,
    pane_index: usize,
    shell_focus: []const u8,
    line: usize,
    column: usize,
    line_count: usize,
    selection_len: ?usize,
    show_problems: bool,
    show_terminal: bool,
    show_explorer: bool,
    right_panel_mode: []const u8,
    bottom_panel_mode: []const u8,
    branch: ?[]const u8,
    ahead: usize,
    behind: usize,
    changed: usize,
    untracked: usize,
    workspace_visible: bool,
    explorer_visible: bool,
    problems_visible: bool,
    wrap_editor: bool,
};

pub fn build(allocator: std.mem.Allocator, theme: ziggy.AgentTheme, state: State) !*const ziggy.Node {
    const left = try std.fmt.allocPrint(
        allocator,
        "{s}{s}",
        .{
            std.fs.path.basename(state.buffer_path),
            if (state.buffer_dirty) "*" else "",
        },
    );
    const center = try std.fmt.allocPrint(
        allocator,
        "{s}  {s}  Ctrl+H Help  Alt+Z Wrap:{s}  F8 W:{s}  F9 E:{s}  F10 P:{s}",
        .{
            state.status_text,
            state.shell_focus,
            if (state.wrap_editor) "on" else "off",
            if (state.workspace_visible) "on" else "off",
            if (state.explorer_visible) "on" else "off",
            if (state.problems_visible) "on" else "off",
        },
    );
    const dirty_marker = if (state.buffer_dirty) "dirty" else "saved";
    const selection_text = if (state.selection_len) |len| try std.fmt.allocPrint(allocator, " sel:{d}", .{len}) else "";
    const right = if (state.branch) |branch|
        try std.fmt.allocPrint(
            allocator,
            "{s}  {s}  {d}:{d}/{d}{s}  git:{s} +{d} ?{d}",
            .{
                state.project_name,
                dirty_marker,
                state.line,
                state.column,
                state.line_count,
                selection_text,
                branch,
                state.changed,
                state.untracked,
            },
        )
    else
        try std.fmt.allocPrint(
            allocator,
            "{s}  {s}  {d}:{d}/{d}{s}  git:-",
            .{
                state.project_name,
                dirty_marker,
                state.line,
                state.column,
                state.line_count,
                selection_text,
            },
        );

    return ziggy.FooterBar.build(allocator, left, right, .{
        .center = center,
        .style = theme.pane,
        .left_style = theme.selected_alt,
        .center_style = theme.status_idle,
        .right_style = theme.status_idle,
        .border_style = theme.border_style,
    });
}

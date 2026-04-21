const std = @import("std");
const ziggy = @import("ziggy");

pub const ID = enum {
    navigate_back,
    navigate_forward,
    open_file,
    switch_buffer,
    search_recent_files,
    search_project_text,
    show_clipboard,
    show_recent_projects,
    show_themes,
    show_tasks,
    show_vcs,
    toggle_sidebar,
    toggle_explorer,
    show_diagnostics,
    toggle_terminal,
    save_document,
    save_all,
    reload_document,
    reload_all,
    close_buffer,
    close_other_buffers,
    find_in_buffer,
    goto_line,
    replace_in_buffer,
    save_document_as,
    open_project,
    cycle_keymap,
    format_document,
    search_files,
    search_symbols,
    search_commands,
    run_build_task,
    run_test_task,
    restore_session_task,
};

pub const Command = struct {
    id: ID,
    label: []const u8,
    detail: []const u8,
};

pub const all = [_]Command{
    .{ .id = .navigate_back, .label = "Navigate Back", .detail = "jump to the previous location in history" },
    .{ .id = .navigate_forward, .label = "Navigate Forward", .detail = "jump to the next location in history" },
    .{ .id = .open_file, .label = "Open File", .detail = "open the selected file into the focused pane" },
    .{ .id = .switch_buffer, .label = "Switch Buffer", .detail = "switch the focused pane to a different buffer" },
    .{ .id = .search_recent_files, .label = "Recent Files", .detail = "open the recent files palette" },
    .{ .id = .search_project_text, .label = "Search Project Text", .detail = "search text across workspace files" },
    .{ .id = .show_clipboard, .label = "Clipboard History", .detail = "open clipboard and selection snippets" },
    .{ .id = .show_recent_projects, .label = "Recent Projects", .detail = "open nearby project roots" },
    .{ .id = .show_themes, .label = "Themes", .detail = "switch the workspace theme" },
    .{ .id = .show_tasks, .label = "Tasks", .detail = "open the task palette" },
    .{ .id = .show_vcs, .label = "VCS Status", .detail = "show changed or untracked files" },
    .{ .id = .toggle_sidebar, .label = "Toggle Sidebar", .detail = "show or hide the navigation sidebar" },
    .{ .id = .toggle_explorer, .label = "Toggle Explorer", .detail = "show or hide the file tree panel" },
    .{ .id = .show_diagnostics, .label = "Show Diagnostics", .detail = "open the diagnostics dock" },
    .{ .id = .toggle_terminal, .label = "Toggle Terminal", .detail = "show or hide the terminal dock" },
    .{ .id = .save_document, .label = "Save Document", .detail = "write the active buffer to disk" },
    .{ .id = .save_all, .label = "Save All", .detail = "write all open buffers to disk" },
    .{ .id = .reload_document, .label = "Reload Document", .detail = "reload the active buffer from disk" },
    .{ .id = .reload_all, .label = "Reload All", .detail = "reload all open buffers from disk" },
    .{ .id = .close_buffer, .label = "Close Buffer", .detail = "close the active buffer" },
    .{ .id = .close_other_buffers, .label = "Close Other Buffers", .detail = "keep the current buffer and close the rest" },
    .{ .id = .find_in_buffer, .label = "Find In Buffer", .detail = "open incremental find mini-mode" },
    .{ .id = .goto_line, .label = "Goto Line", .detail = "open goto line mini-mode" },
    .{ .id = .replace_in_buffer, .label = "Replace In Buffer", .detail = "open replace mini-mode" },
    .{ .id = .save_document_as, .label = "Save Document As", .detail = "write the active buffer to a new path" },
    .{ .id = .open_project, .label = "Open Project", .detail = "switch to another project root" },
    .{ .id = .cycle_keymap, .label = "Cycle Keymap", .detail = "switch between default, helix, vim, and emacs presets" },
    .{ .id = .format_document, .label = "Format Document", .detail = "format the active buffer" },
    .{ .id = .search_files, .label = "Search Files", .detail = "open the file search palette" },
    .{ .id = .search_symbols, .label = "Search Symbols", .detail = "open the symbol search palette" },
    .{ .id = .search_commands, .label = "Search Commands", .detail = "open the command search palette" },
    .{ .id = .run_build_task, .label = "Run Build", .detail = "enqueue the build task in the terminal dock" },
    .{ .id = .run_test_task, .label = "Run Tests", .detail = "enqueue the test task in the terminal dock" },
    .{ .id = .restore_session_task, .label = "Restore Session", .detail = "enqueue a session restore task log" },
};

pub fn idString(id: ID) []const u8 {
    return @tagName(id);
}

pub fn parseId(raw: []const u8) ?ID {
    inline for (std.meta.fields(ID)) |field| {
        if (std.mem.eql(u8, raw, field.name)) return @enumFromInt(field.value);
    }
    return null;
}

pub fn find(id: ID) Command {
    for (all) |command| {
        if (command.id == id) return command;
    }
    unreachable;
}

pub fn buildPaletteEntries(allocator: std.mem.Allocator) ![]ziggy.PaletteController.Entry {
    const entries = try allocator.alloc(ziggy.PaletteController.Entry, all.len);
    for (all, 0..) |command, index| {
        entries[index] = .{
            .label = try allocator.dupe(u8, command.label),
            .value = try allocator.dupe(u8, idString(command.id)),
            .detail = try allocator.dupe(u8, command.detail),
        };
    }
    return entries;
}

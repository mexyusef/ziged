const std = @import("std");
const ziggy = @import("ziggy");
const app_const = @import("constants.zig");
const command_registry = @import("command_registry.zig");
const WorkspaceState = @import("workspace.zig");
const palette_base = @import("palette/base.zig");
const LocationHistory = @import("location_history.zig");
const Scope = @import("actions.zig").Scope;
const Action = @import("actions.zig").Action;

pub const Session = struct {
    active_tab: usize,
    sidebar_selected: usize,
    explorer_selected: usize,
    command_selected: usize,
    buffer_selected: usize,
    symbol_selected: usize,
    problem_selected: usize,
    show_sidebar: bool,
    show_explorer: bool,
    show_problems: bool,
    show_terminal: bool,
    wrap_editor: bool,
    right_panel_mode: app_const.RightPanelMode,
    bottom_panel_mode: app_const.BottomPanelMode,
    palette_mode: palette_base.Mode,
    project_root: []u8,
    explorer_root: []u8,
    status_text: []u8,
    pane_buffers: [app_const.pane_slots]usize,
    recent_files: std.ArrayList([]const u8),
    project_history: std.ArrayList([]const u8),
    open_buffers: std.ArrayList([]const u8),
    pane_tree: ziggy.PaneTree.Snapshot,
    panels: ziggy.PanelHost.Snapshot,
    palette: ziggy.PaletteController.State.Snapshot,
    editor: ziggy.EditorViewState.Snapshot,
    location_history: LocationHistory.Snapshot,

    pub fn deinit(self: *Session, allocator: std.mem.Allocator) void {
        allocator.free(self.project_root);
        allocator.free(self.explorer_root);
        allocator.free(self.status_text);
        freeOwnedStrings(allocator, &self.recent_files);
        freeOwnedStrings(allocator, &self.project_history);
        freeOwnedStrings(allocator, &self.open_buffers);
        self.pane_tree.deinit(allocator);
        self.panels.deinit(allocator);
        self.palette.deinit(allocator);
        self.location_history.deinit(allocator);
    }
};

pub fn buildSavedSession(allocator: std.mem.Allocator) !Session {
    var temp_tree = try ziggy.PaneTree.State.initSingle(allocator, 1);
    defer temp_tree.deinit();
    _ = try temp_tree.splitFocused(.horizontal, 2);
    _ = try temp_tree.splitFocused(.vertical, 3);
    _ = temp_tree.focusPane(1);

    var temp_panels: ziggy.PanelHost.State = .{};
    defer temp_panels.deinit(allocator);
    try temp_panels.add(allocator, "explorer", .right, 26, true);
    try temp_panels.add(allocator, "utility", .right, 32, true);
    try temp_panels.add(allocator, "problems", .bottom, 8, true);
    try temp_panels.add(allocator, "terminal", .bottom, 8, false);

    var temp_palette = try ziggy.PaletteController.State.init(allocator, "toggle");
    defer temp_palette.deinit(allocator);
    const entries = try command_registry.buildPaletteEntries(allocator);
    defer {
        for (entries) |entry| {
            allocator.free(entry.label);
            if (entry.value) |value| allocator.free(value);
            if (entry.detail) |detail| allocator.free(detail);
        }
        allocator.free(entries);
    }
    try temp_palette.refresh(allocator, entries);
    temp_palette.selected = 2;

    return .{
        .active_tab = 2,
        .sidebar_selected = 2,
        .explorer_selected = 0,
        .command_selected = 0,
        .buffer_selected = 2,
        .symbol_selected = 0,
        .problem_selected = 0,
        .show_sidebar = true,
        .show_explorer = true,
        .show_problems = true,
        .show_terminal = false,
        .wrap_editor = false,
        .right_panel_mode = .explorer,
        .bottom_panel_mode = .problems,
        .palette_mode = .commands,
        .project_root = try std.fs.cwd().realpathAlloc(allocator, "."),
        .explorer_root = try std.fs.cwd().realpathAlloc(allocator, "."),
        .status_text = try allocator.dupe(u8, "Session restored"),
        .pane_buffers = .{ 0, 1, 2 },
        .recent_files = .{},
        .project_history = .{},
        .open_buffers = .{},
        .pane_tree = try temp_tree.snapshot(allocator),
        .panels = try temp_panels.snapshot(allocator),
        .palette = try temp_palette.snapshot(allocator),
        .editor = .{
            .cursor = 48,
            .selection_anchor = null,
            .viewport = .{
                .offset_line = 0,
                .offset_column = 0,
                .width = 64,
                .height = 16,
                .scroll_margin = 1,
            },
        },
        .location_history = .{},
    };
}

pub fn captureSession(comptime Model: type, model: *const Model, allocator: std.mem.Allocator) !Session {
    var recent_files: std.ArrayList([]const u8) = .{};
    errdefer freeOwnedStrings(allocator, &recent_files);
    for (model.workspace.buffers.recent_files.items) |path| {
        try recent_files.append(allocator, try allocator.dupe(u8, path));
    }

    var open_buffers: std.ArrayList([]const u8) = .{};
    errdefer freeOwnedStrings(allocator, &open_buffers);
    for (model.workspace.buffers.items.items) |buffer| {
        try open_buffers.append(allocator, try allocator.dupe(u8, buffer.path));
    }

    var project_history: std.ArrayList([]const u8) = .{};
    errdefer freeOwnedStrings(allocator, &project_history);
    for (model.workspace.project_history.items) |path| {
        try project_history.append(allocator, try allocator.dupe(u8, path));
    }

    return .{
        .active_tab = model.workspace.active_tab,
        .sidebar_selected = model.workspace.sidebar_selected,
        .explorer_selected = model.workspace.explorer_selected,
        .command_selected = model.workspace.command_selected,
        .buffer_selected = model.workspace.buffer_selected,
        .symbol_selected = model.workspace.symbol_selected,
        .problem_selected = model.workspace.problem_selected,
        .show_sidebar = model.workspace.show_sidebar,
        .show_explorer = model.workspace.show_explorer,
        .show_problems = model.workspace.show_problems,
        .show_terminal = model.workspace.show_terminal,
        .wrap_editor = model.workspace.wrap_editor,
        .right_panel_mode = model.workspace.right_panel_mode,
        .bottom_panel_mode = model.workspace.bottom_panel_mode,
        .palette_mode = model.workspace.palette_mode,
        .project_root = try allocator.dupe(u8, model.workspace.project_root),
        .explorer_root = try allocator.dupe(u8, model.workspace.explorer_entries.root_path),
        .status_text = try allocator.dupe(u8, model.workspace.status_text),
        .pane_buffers = model.workspace.buffers.pane_buffers,
        .recent_files = recent_files,
        .project_history = project_history,
        .open_buffers = open_buffers,
        .pane_tree = try model.pane_tree.snapshot(allocator),
        .panels = try model.panel_host.snapshot(allocator),
        .palette = try model.palette.snapshot(allocator),
        .editor = ziggy.EditorViewState.capture(&model.workspace.editor, model.workspace.viewport),
        .location_history = try model.workspace.history.snapshot(allocator),
    };
}

pub fn restoreSavedSession(
    comptime Model: type,
    model: *Model,
    allocator: std.mem.Allocator,
    session: *const Session,
) !void {
    model.pane_tree.deinit();
    model.pane_tree = try ziggy.PaneTree.State.restore(allocator, session.pane_tree);
    try model.panel_host.restore(allocator, session.panels);
    model.workspace.setPaletteMode(session.palette_mode);
    try model.workspace.setProjectRoot(allocator, session.project_root);
    try model.workspace.restoreExplorerRoot(allocator, session.explorer_root);
    for (session.open_buffers.items) |path| _ = model.workspace.openFileBuffer(allocator, path) catch {};
    try model.workspace.restoreRecentFiles(allocator, session.recent_files.items);
    try model.workspace.restoreProjectHistory(allocator, session.project_history.items);
    model.workspace.buffers.pane_buffers = session.pane_buffers;
    try model.workspace.refreshPaletteEntries(allocator);
    try model.palette.restore(allocator, session.palette, model.workspace.palette_entries.items);
    ziggy.EditorViewState.restore(&model.workspace.editor, session.editor);
    model.workspace.viewport = session.editor.viewport;
    try model.workspace.history.restore(allocator, session.location_history);
    model.workspace.active_tab = session.active_tab;
    model.workspace.buffer_selected = session.active_tab;
    model.workspace.sidebar_selected = session.sidebar_selected;
    model.workspace.explorer_selected = session.explorer_selected;
    model.workspace.command_selected = session.command_selected;
    model.workspace.buffer_selected = session.buffer_selected;
    model.workspace.symbol_selected = session.symbol_selected;
    model.workspace.problem_selected = session.problem_selected;
    model.workspace.show_sidebar = session.show_sidebar;
    model.workspace.show_explorer = session.show_explorer;
    model.workspace.show_problems = session.show_problems;
    model.workspace.show_terminal = session.show_terminal;
    model.workspace.wrap_editor = session.wrap_editor;
    model.workspace.right_panel_mode = session.right_panel_mode;
    model.workspace.bottom_panel_mode = session.bottom_panel_mode;
    try model.workspace.reloadExplorerEntries(allocator);
    try model.workspace.switchToPaneBuffer(allocator, model.pane_tree.focused);
    try model.workspace.reloadSymbolEntries(allocator);
    try model.workspace.reloadProblemEntries(allocator);
    try model.workspace.reloadTerminalLines(allocator);
    try model.workspace.setStatusText(allocator, session.status_text);
    try model.workspace.rememberCurrentLocation(allocator);
}

test "session types compile" {
    _ = Scope.workspace;
    _ = Action.quit;
    _ = WorkspaceState;
}

fn freeOwnedStrings(allocator: std.mem.Allocator, items: *std.ArrayList([]const u8)) void {
    for (items.items) |item| allocator.free(item);
    items.deinit(allocator);
    items.* = .{};
}

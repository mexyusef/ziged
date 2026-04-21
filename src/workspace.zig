const std = @import("std");
const ziggy = @import("ziggy");
const app_const = @import("constants.zig");
const BufferManager = @import("buffer_manager.zig");
const DiagnosticsState = @import("diagnostics.zig").State;
const FileTree = @import("file_tree.zig");
const StatusBar = @import("status_bar.zig");
const symbol_index = @import("symbols.zig");
const TaskRunnerState = @import("task_runner.zig").State;
const TaskId = @import("task_runner.zig").TaskId;
const TerminalState = @import("terminal_state.zig").State;
const LocationHistory = @import("location_history.zig");
const GitStatus = @import("git_status.zig");
const palette_base = @import("palette/base.zig");
const command_palette = @import("palette/command_palette.zig");
const buffer_palette = @import("palette/buffer_palette.zig");
const clipboard_palette = @import("palette/clipboard_palette.zig");
const file_palette = @import("palette/file_palette.zig");
const recent_project_palette = @import("palette/recent_project_palette.zig");
const recent_file_palette = @import("palette/recent_file_palette.zig");
const search_result_palette = @import("palette/search_result_palette.zig");
const symbol_palette = @import("palette/symbol_palette.zig");
const task_palette = @import("palette/task_palette.zig");
const app_theme = @import("theme.zig");
const theme_palette = @import("palette/theme_palette.zig");
const vcs_palette = @import("palette/vcs_palette.zig");
const search = @import("search.zig");
const app_actions = @import("actions.zig");
const MiniMode = @import("mini_mode.zig");

const WorkspaceState = @This();

editor: ziggy.Editor,
viewport: ziggy.TextArea.Viewport = .{ .scroll_margin = 1 },
follow_editor_cursor: bool = true,
completion: ziggy.CompletionController.State = .{},
project_root: []u8,
explorer_entries: FileTree,
buffers: BufferManager = .{},
symbol_entries: std.ArrayList([]const u8) = .{},
diagnostics: DiagnosticsState = .{},
terminal: TerminalState = .{},
tasks: TaskRunnerState = .{},
history: LocationHistory.State = .{},
vcs: GitStatus.State = .{},
clipboard_history: std.ArrayList([]const u8) = .{},
project_history: std.ArrayList([]const u8) = .{},
vcs_entries: std.ArrayList([]const u8) = .{},
palette_mode: palette_base.Mode = .commands,
palette_query: []u8,
palette_entries: std.ArrayList(ziggy.PaletteController.Entry) = .{},
active_tab: usize = 0,
sidebar_selected: usize = 0,
explorer_selected: usize = 0,
command_selected: usize = 0,
buffer_selected: usize = 0,
symbol_selected: usize = 0,
problem_selected: usize = 0,
show_sidebar: bool = true,
show_explorer: bool = true,
show_problems: bool = true,
show_terminal: bool = false,
wrap_editor: bool = false,
right_panel_mode: app_const.RightPanelMode = .explorer,
bottom_panel_mode: app_const.BottomPanelMode = .problems,
status_text: []u8,
theme_name: app_theme.Name = .agent,
keymap_namespace: app_actions.Namespace = .default,
mini: MiniMode.State = .{},

pub fn init(allocator: std.mem.Allocator, initial: []const u8) !WorkspaceState {
    const cwd = try std.fs.cwd().realpathAlloc(allocator, ".");
    var state = WorkspaceState{
        .editor = try ziggy.Editor.init(allocator, initial),
        .project_root = cwd,
        .explorer_entries = try FileTree.init(allocator, cwd),
        .palette_query = try allocator.dupe(u8, ""),
        .status_text = try allocator.dupe(u8, "Ready"),
    };
    try state.captureClipboardText(allocator, "Ready");
    try state.captureProjectPath(allocator, cwd);
    try state.reloadSymbolEntries(allocator);
    try state.reloadProblemEntries(allocator);
    try state.reloadTerminalLines(allocator);
    try state.reloadVcsEntries(allocator);
    return state;
}

pub fn deinit(self: *WorkspaceState, allocator: std.mem.Allocator) void {
    allocator.free(self.project_root);
    allocator.free(self.palette_query);
    allocator.free(self.status_text);
    self.explorer_entries.deinit(allocator);
    self.buffers.deinit(allocator);
    clearOwnedStrings(allocator, &self.symbol_entries);
    clearOwnedStrings(allocator, &self.clipboard_history);
    clearOwnedStrings(allocator, &self.project_history);
    clearOwnedStrings(allocator, &self.vcs_entries);
    self.diagnostics.deinit(allocator);
    self.terminal.deinit(allocator);
    self.history.deinit(allocator);
    self.vcs.deinit(allocator);
    palette_base.clearOwnedEntries(allocator, &self.palette_entries);
    self.mini.deinit(allocator);
    self.editor.deinit(allocator);
    self.completion.deinit(allocator);
}

pub fn syncViewport(self: *WorkspaceState, width: usize, height: usize, prompt: []const u8) void {
    self.viewport.width = width;
    self.viewport.height = height;
    if (self.follow_editor_cursor) {
        self.viewport = if (self.wrap_editor)
            ziggy.TextArea.followCursorWrapped(&self.editor, prompt, self.viewport)
        else
            ziggy.TextArea.followCursor(&self.editor, prompt, self.viewport);
    } else {
        self.clampViewport();
    }
}

pub fn followCursor(self: *WorkspaceState, prompt: []const u8) void {
    self.follow_editor_cursor = true;
    self.viewport = if (self.wrap_editor)
        ziggy.TextArea.followCursorWrapped(&self.editor, prompt, self.viewport)
    else
        ziggy.TextArea.followCursor(&self.editor, prompt, self.viewport);
}

pub fn toggleWordWrap(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    self.wrap_editor = !self.wrap_editor;
    self.viewport.offset_column = 0;
    try self.setStatusFmt(allocator, "Word wrap {s}", .{if (self.wrap_editor) "on" else "off"});
}

pub fn scrollViewportLines(self: *WorkspaceState, delta: isize) void {
    self.follow_editor_cursor = false;
    if (delta >= 0) {
        self.viewport.offset_line = @min(
            self.viewport.offset_line + @as(usize, @intCast(delta)),
            self.maxViewportLineOffset(),
        );
    } else {
        self.viewport.offset_line -|= @as(usize, @intCast(-delta));
    }
}

pub fn setCursorFromScreenPoint(self: *WorkspaceState, rect: ziggy.Rect, prompt: []const u8, x: u16, y: u16) bool {
    const cursor = (if (self.wrap_editor)
        ziggy.TextArea.cursorFromWrappedRectPoint(rect, &self.editor, prompt, x, y, self.viewport)
    else
        ziggy.TextArea.cursorFromRectPoint(rect, &self.editor, prompt, x, y, self.viewport)) orelse return false;
    self.editor.setCursor(cursor);
    self.followCursor(prompt);
    return true;
}

pub fn bootstrapBuffers(self: *WorkspaceState, allocator: std.mem.Allocator, initial: []const u8) !void {
    try self.buffers.bootstrap(allocator, self.project_root, initial);
    self.active_tab = try self.buffers.loadBufferIntoEditor(allocator, &self.editor, &self.viewport, self.buffers.pane_buffers[0]);
    self.buffer_selected = self.active_tab;
    self.follow_editor_cursor = true;
}

pub fn saveEditorToPaneBuffer(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) !void {
    try self.buffers.saveEditorToPaneBuffer(allocator, focused_pane, &self.editor, self.viewport);
}

pub fn switchToPaneBuffer(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) !void {
    const clamped = try self.buffers.switchToPaneBuffer(allocator, &self.editor, &self.viewport, focused_pane);
    self.active_tab = clamped;
    self.buffer_selected = clamped;
    self.follow_editor_cursor = true;
}

pub fn assignBufferToFocusedPane(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize, buffer_index: usize) !void {
    const clamped = try self.buffers.assignBufferToFocusedPane(allocator, &self.editor, &self.viewport, focused_pane, buffer_index);
    self.active_tab = clamped;
    self.buffer_selected = clamped;
    self.follow_editor_cursor = true;
}

pub fn openFileBuffer(self: *WorkspaceState, allocator: std.mem.Allocator, path: []const u8) !usize {
    const index = try self.buffers.openFileBuffer(allocator, path, self.project_root);
    try self.terminal.appendFmt(allocator, "opened {s}", .{path});
    try self.reloadVcsEntries(allocator);
    return index;
}

pub fn tabLabels(self: *const WorkspaceState, allocator: std.mem.Allocator) ![][]const u8 {
    return self.buffers.tabLabels(allocator);
}

pub fn jumpToLine(self: *WorkspaceState, line: usize) void {
    const cursor = self.editor.cursorFromLineColumn(line, 0);
    self.editor.setCursor(cursor);
    self.followCursor("");
}

pub fn jumpToLineColumn(self: *WorkspaceState, line: usize, column: usize) void {
    const cursor = self.editor.cursorFromLineColumn(line, column);
    self.editor.setCursor(cursor);
    self.followCursor("");
}

pub fn setExplorerRoot(self: *WorkspaceState, allocator: std.mem.Allocator, path: []const u8) !void {
    try self.explorer_entries.setRoot(allocator, path);
}

pub fn restoreExplorerRoot(self: *WorkspaceState, allocator: std.mem.Allocator, path: []const u8) !void {
    self.setExplorerRoot(allocator, path) catch |err| switch (err) {
        error.FileNotFound => try self.setExplorerRoot(allocator, self.project_root),
        else => return err,
    };
}

pub fn setProjectRoot(self: *WorkspaceState, allocator: std.mem.Allocator, path: []const u8) !void {
    allocator.free(self.project_root);
    self.project_root = try allocator.dupe(u8, path);
    try self.captureProjectPath(allocator, path);
}

pub fn switchProject(self: *WorkspaceState, allocator: std.mem.Allocator, path: []const u8) !void {
    const absolute = if (std.fs.path.isAbsolute(path))
        try allocator.dupe(u8, path)
    else
        try std.fs.cwd().realpathAlloc(allocator, path);
    defer allocator.free(absolute);

    try self.setProjectRoot(allocator, absolute);
    try self.setExplorerRoot(allocator, absolute);
    self.history.deinit(allocator);
    try self.terminal.reset(allocator, absolute);
    try self.bootstrapProjectBuffers(allocator);
    try self.reloadExplorerEntries(allocator);
    try self.reloadSymbolEntries(allocator);
    try self.reloadProblemEntries(allocator);
    try self.reloadVcsEntries(allocator);
    try self.setStatusFmt(allocator, "Project {s}", .{absolute});
}

pub fn reloadExplorerEntries(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    try self.explorer_entries.reload(allocator);
    self.explorer_selected = app_const.clampIndex(self.explorer_selected, self.explorer_entries.items.items.len);
}

pub fn reloadSymbolEntries(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    clearOwnedStrings(allocator, &self.symbol_entries);

    var extracted = try symbol_index.extract(allocator, self.editor.value);
    defer symbol_index.deinitEntries(allocator, &extracted);
    for (extracted.items) |entry| {
        try appendOwnedLine(&self.symbol_entries, allocator, entry.label);
    }

    if (self.symbol_entries.items.len == 0) {
        for (app_const.symbol_items) |item| try appendOwnedLine(&self.symbol_entries, allocator, item);
    }
    self.symbol_selected = app_const.clampIndex(self.symbol_selected, self.symbol_entries.items.len);
}

pub fn reloadProblemEntries(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    const buffer_title = if (self.buffers.items.items.len > 0) self.buffers.items.items[self.active_tab].title else null;
    const buffer_dirty = if (self.buffers.items.items.len > 0) self.buffers.items.items[self.active_tab].dirty else false;
    try self.diagnostics.refresh(
        allocator,
        &self.editor,
        buffer_title,
        buffer_dirty,
        self.explorer_entries.items.items.len,
        self.buffers.items.items.len,
    );
    self.problem_selected = app_const.clampIndex(self.problem_selected, self.diagnostics.entries.items.len);
    self.diagnostics.selected = self.problem_selected;
}

pub fn reloadTerminalLines(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    if (self.terminal.lines.items.len == 0) {
        try self.terminal.reset(allocator, self.explorer_entries.root_path);
    }
}

pub fn reloadVcsEntries(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    clearOwnedStrings(allocator, &self.vcs_entries);
    self.vcs.deinit(allocator);
    self.vcs = GitStatus.load(allocator, self.project_root) catch .{};
    if (self.vcs.entries.items.len > 0) {
        for (self.vcs.entries.items) |entry| {
            try appendOwnedFmt(&self.vcs_entries, allocator, "{c}{c} {s}", .{ entry.code[0], entry.code[1], entry.path });
        }
        return;
    }
    for (self.buffers.items.items) |buffer| {
        if (buffer.dirty) try appendOwnedFmt(&self.vcs_entries, allocator, "M  {s}", .{buffer.path});
    }
    if (self.vcs_entries.items.len == 0) try appendOwnedLine(&self.vcs_entries, allocator, "working tree clean");
}

pub fn refreshPaletteEntries(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    palette_base.clearOwnedEntries(allocator, &self.palette_entries);
    const generated = switch (self.palette_mode) {
        .commands => try command_palette.buildEntries(allocator),
        .buffers => try buffer_palette.buildEntries(allocator, self),
        .files => try file_palette.buildEntries(allocator, self),
        .symbols => try symbol_palette.buildEntries(allocator, self),
        .recent_files => try recent_file_palette.buildEntries(allocator, self),
        .search_results => try search_result_palette.buildEntries(allocator, self),
        .clipboard => try clipboard_palette.buildEntries(allocator, self),
        .recent_projects => try recent_project_palette.buildEntries(allocator, self),
        .themes => try theme_palette.buildEntries(allocator),
        .tasks => try task_palette.buildEntries(allocator),
        .vcs => try vcs_palette.buildEntries(allocator, self),
    };
    try self.palette_entries.appendSlice(allocator, generated);
    allocator.free(generated);
}

pub fn setPaletteMode(self: *WorkspaceState, mode: palette_base.Mode) void {
    self.palette_mode = mode;
}

pub fn setPaletteQuery(self: *WorkspaceState, allocator: std.mem.Allocator, query: []const u8) !void {
    allocator.free(self.palette_query);
    self.palette_query = try allocator.dupe(u8, query);
}

pub fn setStatusText(self: *WorkspaceState, allocator: std.mem.Allocator, text: []const u8) !void {
    allocator.free(self.status_text);
    self.status_text = try allocator.dupe(u8, text);
}

pub fn setStatusFmt(self: *WorkspaceState, allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
    allocator.free(self.status_text);
    self.status_text = try std.fmt.allocPrint(allocator, fmt, args);
}

pub fn runTask(self: *WorkspaceState, allocator: std.mem.Allocator, task_id: TaskId) !void {
    const label = try self.tasks.run(allocator, &self.terminal, task_id, self.explorer_entries.root_path);
    try self.captureClipboardText(allocator, label);
    try self.setStatusFmt(allocator, "{s} completed", .{label});
    self.show_terminal = true;
    self.bottom_panel_mode = .terminal;
}

pub fn saveActiveBuffer(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) ![]const u8 {
    try self.saveEditorToPaneBuffer(allocator, focused_pane);
    const index = self.buffers.currentBufferIndex(focused_pane);
    _ = try self.buffers.saveBuffer(allocator, index, self.project_root);
    try self.reloadVcsEntries(allocator);
    return self.buffers.items.items[index].path;
}

pub fn saveAllBuffers(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) !usize {
    try self.saveEditorToPaneBuffer(allocator, focused_pane);
    const saved = try self.buffers.saveAll(allocator, self.project_root);
    try self.reloadVcsEntries(allocator);
    return saved;
}

pub fn reloadActiveBuffer(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) ![]const u8 {
    const index = self.buffers.currentBufferIndex(focused_pane);
    _ = try self.buffers.reloadBuffer(allocator, index, self.project_root);
    self.active_tab = try self.buffers.loadBufferIntoEditor(allocator, &self.editor, &self.viewport, index);
    self.buffer_selected = self.active_tab;
    try self.reloadSymbolEntries(allocator);
    try self.reloadProblemEntries(allocator);
    try self.reloadVcsEntries(allocator);
    return self.buffers.items.items[index].path;
}

pub fn reloadAllBuffers(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) !usize {
    const current = self.buffers.currentBufferIndex(focused_pane);
    const reloaded = try self.buffers.reloadAll(allocator, self.project_root);
    self.active_tab = try self.buffers.loadBufferIntoEditor(allocator, &self.editor, &self.viewport, current);
    self.buffer_selected = self.active_tab;
    try self.reloadSymbolEntries(allocator);
    try self.reloadProblemEntries(allocator);
    try self.reloadVcsEntries(allocator);
    return reloaded;
}

pub fn closeActiveBuffer(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) !?[]const u8 {
    if (self.buffers.items.items.len == 0) return null;
    const index = self.buffers.currentBufferIndex(focused_pane);
    return self.closeBufferAt(allocator, focused_pane, index);
}

pub fn closeBufferAt(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize, index: usize) !?[]const u8 {
    if (self.buffers.items.items.len == 0) return null;
    const clamped = app_const.clampIndex(index, self.buffers.items.items.len);
    const path = try allocator.dupe(u8, self.buffers.items.items[clamped].path);
    self.buffers.closeBuffer(allocator, clamped);
    if (self.buffers.items.items.len == 0) _ = try self.buffers.addBuffer(allocator, "untitled", "");
    self.active_tab = try self.buffers.switchToPaneBuffer(allocator, &self.editor, &self.viewport, focused_pane);
    self.buffer_selected = self.active_tab;
    try self.reloadSymbolEntries(allocator);
    try self.reloadProblemEntries(allocator);
    try self.reloadVcsEntries(allocator);
    return path;
}

pub fn closeOtherBuffers(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) !usize {
    if (self.buffers.items.items.len == 0) return 0;
    const index = self.buffers.currentBufferIndex(focused_pane);
    const kept = self.buffers.closeOtherBuffers(allocator, index);
    self.active_tab = try self.buffers.switchToPaneBuffer(allocator, &self.editor, &self.viewport, focused_pane);
    self.buffer_selected = self.active_tab;
    try self.reloadSymbolEntries(allocator);
    try self.reloadProblemEntries(allocator);
    try self.reloadVcsEntries(allocator);
    return kept;
}

pub fn restoreRecentFiles(self: *WorkspaceState, allocator: std.mem.Allocator, paths: []const []const u8) !void {
    try self.buffers.restoreRecentFiles(allocator, paths);
}

pub fn restoreProjectHistory(self: *WorkspaceState, allocator: std.mem.Allocator, paths: []const []const u8) !void {
    clearOwnedStrings(allocator, &self.project_history);
    for (paths) |path| try self.captureProjectPath(allocator, path);
}

pub fn statusBarState(self: *const WorkspaceState, focused_pane: usize, shell_focus: []const u8) StatusBar.State {
    const current_index = self.buffers.currentBufferIndex(focused_pane);
    const current_buffer = if (self.buffers.items.items.len > 0) self.buffers.items.items[current_index] else null;
    return .{
        .status_text = self.status_text,
        .project_name = std.fs.path.basename(self.project_root),
        .buffer_path = if (current_buffer) |buffer| buffer.path else "untitled",
        .buffer_dirty = if (current_buffer) |buffer| buffer.dirty else false,
        .keymap_namespace = @tagName(self.keymap_namespace),
        .mini_mode = if (self.mini.kind) |kind| @tagName(kind) else null,
        .pane_index = focused_pane,
        .shell_focus = shell_focus,
        .line = self.editor.currentLine() + 1,
        .column = self.editor.currentColumn() + 1,
        .line_count = self.editor.lineCount(),
        .selection_len = if (self.editor.selectedRange()) |range| range.end - range.start else null,
        .show_problems = self.show_problems,
        .show_terminal = self.show_terminal,
        .show_explorer = self.show_explorer,
        .right_panel_mode = @tagName(self.right_panel_mode),
        .bottom_panel_mode = @tagName(self.bottom_panel_mode),
        .branch = self.vcs.branch,
        .ahead = self.vcs.ahead,
        .behind = self.vcs.behind,
        .changed = self.vcs.changed,
        .untracked = self.vcs.untracked,
        .workspace_visible = self.show_sidebar,
        .explorer_visible = self.show_explorer,
        .problems_visible = self.show_problems,
        .wrap_editor = self.wrap_editor,
    };
}

pub fn captureClipboardText(self: *WorkspaceState, allocator: std.mem.Allocator, text: []const u8) !void {
    if (text.len == 0) return;
    for (self.clipboard_history.items, 0..) |item, index| {
        if (std.mem.eql(u8, item, text)) {
            allocator.free(self.clipboard_history.orderedRemove(index));
            break;
        }
    }
    try self.clipboard_history.insert(allocator, 0, try allocator.dupe(u8, text));
    while (self.clipboard_history.items.len > 8) allocator.free(self.clipboard_history.pop().?);
}

pub fn clearClipboardHistory(self: *WorkspaceState, allocator: std.mem.Allocator) void {
    clearOwnedStrings(allocator, &self.clipboard_history);
}

pub fn captureProjectPath(self: *WorkspaceState, allocator: std.mem.Allocator, path: []const u8) !void {
    if (path.len == 0) return;
    for (self.project_history.items, 0..) |item, index| {
        if (std.mem.eql(u8, item, path)) {
            allocator.free(self.project_history.orderedRemove(index));
            break;
        }
    }
    try self.project_history.insert(allocator, 0, try allocator.dupe(u8, path));
    while (self.project_history.items.len > 12) allocator.free(self.project_history.pop().?);
}

pub fn appendProcessOutput(self: *WorkspaceState, allocator: std.mem.Allocator, argv: []const []const u8) !void {
    const result = std.process.Child.run(.{
        .allocator = allocator,
        .argv = argv,
    }) catch |err| {
        try self.terminal.appendFmt(allocator, "process failed: {s}", .{@errorName(err)});
        return;
    };
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);

    if (result.stdout.len > 0) try self.appendTerminalBlock(allocator, result.stdout);
    if (result.stderr.len > 0) try self.appendTerminalBlock(allocator, result.stderr);
    switch (result.term) {
        .Exited => |code| try self.terminal.appendFmt(allocator, "exit code {d}", .{code}),
        else => try self.terminal.appendLine(allocator, "process terminated unexpectedly"),
    }
}

pub fn showGitDiffStat(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    try self.terminal.appendLine(allocator, "> git diff --stat");
    try self.appendProcessOutput(allocator, &.{ "git", "-C", self.project_root, "diff", "--stat" });
}

pub fn setThemeByName(self: *WorkspaceState, allocator: std.mem.Allocator, raw: []const u8) !void {
    self.theme_name = app_theme.parseName(raw) orelse .agent;
    try self.setStatusFmt(allocator, "Theme {s}", .{raw});
}

pub fn cycleKeymapNamespace(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    self.keymap_namespace = app_actions.nextNamespace(self.keymap_namespace);
    try self.setStatusFmt(allocator, "Keymap {s}", .{@tagName(self.keymap_namespace)});
}

pub fn saveBufferAs(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize, path: []const u8) ![]const u8 {
    try self.saveEditorToPaneBuffer(allocator, focused_pane);
    const index = self.buffers.currentBufferIndex(focused_pane);
    _ = try self.buffers.renameBuffer(allocator, index, path);
    _ = try self.buffers.saveBuffer(allocator, index, self.project_root);
    try self.buffers.addRecentFile(allocator, path);
    try self.reloadVcsEntries(allocator);
    return self.buffers.items.items[index].path;
}

pub fn replaceAllInEditor(self: *WorkspaceState, allocator: std.mem.Allocator, needle: []const u8, replacement: []const u8) !usize {
    if (needle.len == 0) return 0;
    var count: usize = 0;
    var search_start: usize = 0;
    while (search_start <= self.editor.value.len) {
        const index = std.mem.indexOf(u8, self.editor.value[search_start..], needle) orelse break;
        const absolute = search_start + index;
        try self.editor.replaceRange(allocator, absolute, absolute + needle.len, replacement);
        count += 1;
        search_start = absolute + replacement.len;
    }
    self.viewport = ziggy.TextArea.followCursor(&self.editor, "", self.viewport);
    return count;
}

pub fn previewFind(self: *WorkspaceState) bool {
    const query = std.mem.trim(u8, self.mini.input, " \t");
    if (query.len == 0) return false;
    const start = @min(self.mini.original_view.cursor, self.editor.value.len);
    const tail = self.editor.value[start..];
    const absolute = if (std.mem.indexOf(u8, tail, query)) |offset|
        start + offset
    else if (std.mem.indexOf(u8, self.editor.value, query)) |offset|
        offset
    else
        return false;
    self.editor.selection_anchor = absolute;
    self.editor.cursor = absolute + query.len;
    self.viewport = ziggy.TextArea.followCursor(&self.editor, "", self.viewport);
    return true;
}

pub fn restoreMiniOrigin(self: *WorkspaceState) void {
    self.viewport = self.mini.original_view.viewport;
    ziggy.EditorViewState.restore(&self.editor, self.mini.original_view);
}

pub fn currentLocation(self: *const WorkspaceState, allocator: std.mem.Allocator) !?LocationHistory.Entry {
    if (self.buffers.items.items.len == 0) return null;
    const index = app_const.clampIndex(self.active_tab, self.buffers.items.items.len);
    return .{
        .path = try allocator.dupe(u8, self.buffers.items.items[index].path),
        .view = ziggy.EditorViewState.capture(&self.editor, self.viewport),
    };
}

pub fn rememberCurrentLocation(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    const current = try self.currentLocation(allocator) orelse return;
    try self.history.replaceCurrent(allocator, current);
    var owned = current;
    owned.deinit(allocator);
}

pub fn navigateToPathLine(
    self: *WorkspaceState,
    allocator: std.mem.Allocator,
    focused_pane: usize,
    path: []const u8,
    line: ?usize,
    column: ?usize,
) !void {
    const from = try self.currentLocation(allocator);
    const buffer_index = try self.openFileBuffer(allocator, path);
    try self.assignBufferToFocusedPane(allocator, focused_pane, buffer_index);
    if (line) |target_line| self.jumpToLineColumn(target_line, column orelse 0);
    const to = try self.currentLocation(allocator);
    if (from != null and to != null) {
        try self.history.recordTransition(allocator, from.?, to.?);
    } else if (to) |entry| {
        try self.history.replaceCurrent(allocator, entry);
        var owned = entry;
        owned.deinit(allocator);
    }
}

pub fn navigateWithinCurrentBuffer(self: *WorkspaceState, allocator: std.mem.Allocator, line: usize, column: usize) !void {
    const from = try self.currentLocation(allocator) orelse return;
    self.jumpToLineColumn(line, column);
    const to = try self.currentLocation(allocator) orelse return;
    try self.history.recordTransition(allocator, from, to);
}

pub fn navigateBack(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) !bool {
    const current = try self.currentLocation(allocator) orelse return false;
    const target = try self.history.goBack(allocator, current) orelse return false;
    defer {
        var owned = target;
        owned.deinit(allocator);
    }
    try self.applyLocation(allocator, focused_pane, target);
    return true;
}

pub fn navigateForward(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize) !bool {
    const current = try self.currentLocation(allocator) orelse return false;
    const target = try self.history.goForward(allocator, current) orelse return false;
    defer {
        var owned = target;
        owned.deinit(allocator);
    }
    try self.applyLocation(allocator, focused_pane, target);
    return true;
}

pub fn handleEditorKey(
    self: *WorkspaceState,
    allocator: std.mem.Allocator,
    key: ziggy.Key,
    suggestions: []const ziggy.Completion.Item,
    visible_editor_height: usize,
) !bool {
    switch (key) {
        .char => |c| {
            try self.editor.insertChar(allocator, c);
            try self.completion.sync(allocator, &self.editor, suggestions);
        },
        .enter, .ctrl_j => {
            try self.editor.insertNewline(allocator);
            self.completion.clear(allocator);
        },
        .backspace => {
            try self.editor.backspace(allocator);
            try self.completion.sync(allocator, &self.editor, suggestions);
        },
        .delete, .ctrl_d => {
            try self.editor.deleteForward(allocator);
            try self.completion.sync(allocator, &self.editor, suggestions);
        },
        .left => {
            self.editor.moveLeft();
            try self.completion.sync(allocator, &self.editor, suggestions);
        },
        .right => {
            self.editor.moveRight();
            try self.completion.sync(allocator, &self.editor, suggestions);
        },
        .shift_left => {
            self.editor.selectLeft();
            self.completion.clear(allocator);
        },
        .shift_right => {
            self.editor.selectRight();
            self.completion.clear(allocator);
        },
        .up, .down, .page_up, .page_down, .tab, .escape => {
            if (try self.completion.handleKey(allocator, &self.editor, key, suggestions)) {} else switch (key) {
                .up => self.editor.moveUp(),
                .down => self.editor.moveDown(),
                .page_up => self.editor.pageUp(@max(visible_editor_height, 1)),
                .page_down => self.editor.pageDown(@max(visible_editor_height, 1)),
                .tab => try self.editor.insertText(allocator, "    "),
                .escape => self.completion.clear(allocator),
                else => unreachable,
            }
        },
        .word_left => {
            self.editor.moveWordLeft();
            self.completion.clear(allocator);
        },
        .word_right => {
            self.editor.moveWordRight();
            self.completion.clear(allocator);
        },
        .home, .ctrl_a => {
            self.editor.moveLineHome();
            self.completion.clear(allocator);
        },
        .end, .ctrl_e => {
            self.editor.moveLineEnd();
            self.completion.clear(allocator);
        },
        .ctrl_u => {
            try self.editor.deleteToStart(allocator);
            self.completion.clear(allocator);
        },
        .ctrl_k => {
            try self.editor.deleteToEnd(allocator);
            self.completion.clear(allocator);
        },
        .ctrl_w => {
            try self.editor.deletePreviousWord(allocator);
            self.completion.clear(allocator);
        },
        .ctrl_space => try self.completion.refresh(allocator, &self.editor, suggestions),
        else => return false,
    }

    self.followCursor("");
    return true;
}

fn clampViewport(self: *WorkspaceState) void {
    self.viewport.offset_line = @min(self.viewport.offset_line, self.maxViewportLineOffset());
    if (self.wrap_editor) self.viewport.offset_column = 0;
}

fn maxViewportLineOffset(self: *const WorkspaceState) usize {
    const total = if (self.wrap_editor)
        ziggy.TextArea.wrappedLineCount(&self.editor, "", self.viewport.width)
    else
        self.editor.lineCount();
    return total -| @max(self.viewport.height, 1);
}

fn appendOwnedLine(items: *std.ArrayList([]const u8), allocator: std.mem.Allocator, line: []const u8) !void {
    try items.append(allocator, try allocator.dupe(u8, line));
}

fn appendOwnedFmt(items: *std.ArrayList([]const u8), allocator: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
    try items.append(allocator, try std.fmt.allocPrint(allocator, fmt, args));
}

fn clearOwnedStrings(allocator: std.mem.Allocator, items: *std.ArrayList([]const u8)) void {
    for (items.items) |item| allocator.free(item);
    items.deinit(allocator);
    items.* = .{};
}

fn applyLocation(self: *WorkspaceState, allocator: std.mem.Allocator, focused_pane: usize, entry: LocationHistory.Entry) !void {
    const buffer_index = try self.openFileBuffer(allocator, entry.path);
    try self.assignBufferToFocusedPane(allocator, focused_pane, buffer_index);
    self.viewport = entry.view.viewport;
    ziggy.EditorViewState.restore(&self.editor, entry.view);
    self.follow_editor_cursor = true;
}

fn bootstrapProjectBuffers(self: *WorkspaceState, allocator: std.mem.Allocator) !void {
    self.buffers.clear(allocator);

    const preferred = [_][]const u8{ "src/main.zig", "src/app.zig", "build.zig", "README.md" };
    for (preferred) |path| {
        _ = self.openFileBuffer(allocator, path) catch {};
    }

    if (self.buffers.items.items.len == 0) {
        var files = try search.collectProjectFiles(allocator, self.project_root);
        defer {
            for (files.items) |file| allocator.free(file);
            files.deinit(allocator);
        }
        if (files.items.len > 0) _ = self.openFileBuffer(allocator, files.items[0]) catch {};
    }

    if (self.buffers.items.items.len == 0) {
        _ = try self.buffers.addBuffer(allocator, "untitled", "");
    }

    self.buffers.pane_buffers = .{
        0,
        app_const.clampIndex(1, self.buffers.items.items.len),
        app_const.clampIndex(2, self.buffers.items.items.len),
    };
    self.active_tab = try self.buffers.loadBufferIntoEditor(allocator, &self.editor, &self.viewport, self.buffers.pane_buffers[0]);
    self.buffer_selected = self.active_tab;
    self.follow_editor_cursor = true;
}

fn appendTerminalBlock(self: *WorkspaceState, allocator: std.mem.Allocator, output: []const u8) !void {
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        try self.terminal.appendLine(allocator, line);
    }
}

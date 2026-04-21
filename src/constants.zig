const ziggy = @import("ziggy");

pub const Msg = ziggy.Event;

pub const RightPanelMode = enum {
    explorer,
    commands,
    buffers,
    symbols,
};

pub const BottomPanelMode = enum {
    problems,
    terminal,
};

pub const PanelRegion = enum {
    none,
    header_tabs,
    sidebar,
    editor,
    right_panel,
    bottom_panel,
};

pub const pane_slots = 3;

pub const prompt = "> ";

pub fn clampIndex(index: usize, len: usize) usize {
    return if (len == 0) 0 else @min(index, len - 1);
}

pub const sidebar_items = [_][]const u8{
    "Explorer",
    "Search",
    "Symbols",
    "Diagnostics",
    "Buffers",
    "Commands",
};

pub const symbol_items = [_][]const u8{
    "main",
    "run",
    "viewNode",
    "handleMouse",
    "handleEditorKey",
    "restoreSavedSession",
};

pub const problem_items = [_][]const u8{
    "info: workspace session restored",
    "todo: file tree integration",
    "todo: command routing polish",
};

pub const task_items = [_][]const u8{
    "Run Build",
    "Run Tests",
    "Restore Session",
};

pub const footer_hints = [_][]const u8{
    "Ctrl+P Palette",
    "Ctrl+Space Complete",
    "Shift+Tab Prev Panel",
    "Shift+Left/Right Panel",
    "Ctrl+N Next Pane",
    "Ctrl+R Prev Pane",
    "Ctrl+D Right Panel",
    "Ctrl+K Bottom Panel",
};

pub const palette_commands = [_]ziggy.PaletteController.Entry{
    .{ .label = "Open File", .detail = "open a workspace file into the focused pane" },
    .{ .label = "Switch Buffer", .detail = "change the active tab or open buffer" },
    .{ .label = "Toggle Sidebar", .detail = "show or hide the navigation sidebar" },
    .{ .label = "Toggle Explorer", .detail = "show or hide the right explorer panel" },
    .{ .label = "Show Diagnostics", .detail = "open the bottom diagnostics panel" },
    .{ .label = "Toggle Terminal", .detail = "show or hide the terminal dock" },
    .{ .label = "Format Document", .detail = "run a formatter against the current buffer" },
};

pub const completion_items = [_]ziggy.Completion.Item{
    .{ .label = "const", .value = "const ", .detail = "immutable binding" },
    .{ .label = "var", .value = "var ", .detail = "mutable binding" },
    .{ .label = "pub fn", .value = "pub fn ", .detail = "public function" },
    .{ .label = "try", .value = "try ", .detail = "error propagation" },
    .{ .label = "defer", .value = "defer ", .detail = "cleanup" },
    .{ .label = "switch", .value = "switch ", .detail = "branch by value" },
};

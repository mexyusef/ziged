const std = @import("std");
const ziggy = @import("ziggy");
const runtime = @import("runtime.zig");
const app_actions = @import("actions.zig");
const app_const = @import("constants.zig");
const app_layout = @import("layout.zig");
const command_registry = @import("command_registry.zig");
const completion_logic = @import("completion.zig");
const completion_dropdown = @import("completion_dropdown.zig");
const navigation = @import("navigation.zig");
const palette_base = @import("palette/base.zig");
const app_session = @import("session.zig");
const project_state = @import("project_state.zig");
const status_bar = @import("status_bar.zig");
const app_theme = @import("theme.zig");
const WorkspaceState = @import("workspace.zig");
const widget_ids = @import("widget_ids.zig");
const MiniMode = @import("mini_mode.zig");

const Msg = app_const.Msg;
const Scope = app_actions.Scope;
const Action = app_actions.Action;
const RightPanelMode = app_const.RightPanelMode;
const BottomPanelMode = app_const.BottomPanelMode;
const PanelRegion = app_const.PanelRegion;
const clampIndex = app_const.clampIndex;
const completion_items = app_const.completion_items;
const sidebar_items = app_const.sidebar_items;

const tabs = [_][]const u8{
    "main.zig",
    "build.zig",
    "src/session.zig",
    "README.md",
};
const help_doc_relative_path = "docs/help.md";

pub const Model = struct {
    workspace: WorkspaceState,
    pane_tree: ziggy.PaneTree.State,
    panel_host: ziggy.PanelHost.State,
    palette: ziggy.PaletteController.State,
    actions: ziggy.ActionRouter(Scope, Action),
    hover: ziggy.InteractionRuntime.HoverTracker = .{},
    mouse: ziggy.InteractionRuntime.MouseTracker = .{},
    shell_focus: ShellFocus = .center,
    help_open: bool = false,
    help_scroll: usize = 0,
    help_content: []const u8 = "",
    help_content_owned: bool = false,

    pub fn init(self: *@This(), ctx: *ziggy.Context) ziggy.Command(Msg) {
        _ = self;
        ctx.requestRedraw();
        return .none;
    }

    pub fn update(self: *@This(), event: Msg, ctx: *ziggy.Context) ziggy.Command(Msg) {
        switch (event) {
            .key => |key| {
                if (self.help_open) {
                    self.handleHelpKey(key, ctx);
                    return .none;
                }
                if (self.handleActionKey(key, ctx)) |cmd| return cmd;
                if (self.palette.open) {
                    self.handlePaletteTextKey(ctx, key);
                } else if (self.workspace.mini.isActive()) {
                    self.handleMiniModeTextKey(ctx, key);
                } else if (self.handleShellFocusKey(key, ctx.persistent_allocator)) {
                    ctx.requestRedraw();
                } else if (completion_logic.handleEditorKey(&self.workspace, ctx.persistent_allocator, key, &completion_items, 16) catch false) {
                    self.workspace.saveEditorToPaneBuffer(ctx.persistent_allocator, self.pane_tree.focused) catch {};
                    self.workspace.reloadSymbolEntries(ctx.persistent_allocator) catch {};
                    self.workspace.reloadProblemEntries(ctx.persistent_allocator) catch {};
                    self.workspace.reloadTerminalLines(ctx.persistent_allocator) catch {};
                    self.workspace.reloadVcsEntries(ctx.persistent_allocator) catch {};
                    self.workspace.setStatusText(ctx.persistent_allocator, "Editing") catch {};
                    ctx.requestRedraw();
                }
            },
            .mouse => |mouse| if (!self.help_open) self.handleMouse(mouse, ctx),
            else => {},
        }
        return .none;
    }

    const ShellFocus = enum {
        tabs,
        sidebar,
        center,
        right,
        bottom,
    };

    const VisibleShellOrder = struct {
        items: [5]ShellFocus,
        count: usize,
    };

    fn activeScopes(self: *const @This()) [3]Scope {
        return .{
            if (self.workspace.completion.popup.visible) .completion else .workspace,
            if (self.workspace.mini.isActive()) .mini_mode else .workspace,
            if (self.palette.open) .palette else .workspace,
        };
    }

    fn handleHelpKey(self: *@This(), key: ziggy.Key, ctx: *ziggy.Context) void {
        const viewport_lines = self.helpViewportLines(ctx.size.height);
        switch (key) {
            .escape, .ctrl_h => {
                self.help_open = false;
                self.workspace.setStatusText(ctx.persistent_allocator, "Help closed") catch {};
            },
            .up => self.help_scroll -|= 1,
            .down => self.help_scroll = @min(self.help_scroll + 1, self.maxHelpScroll(viewport_lines)),
            .page_up => self.help_scroll -|= viewport_lines,
            .page_down => self.help_scroll = @min(self.help_scroll + viewport_lines, self.maxHelpScroll(viewport_lines)),
            .home => self.help_scroll = 0,
            .end => self.help_scroll = self.maxHelpScroll(viewport_lines),
            else => return,
        }
        ctx.requestRedraw();
    }

    fn handleShellFocusKey(self: *@This(), key: ziggy.Key, allocator: std.mem.Allocator) bool {
        switch (self.shell_focus) {
            .tabs => switch (key) {
                .left => {
                    self.moveHeaderTab(false, allocator);
                    return true;
                },
                .right => {
                    self.moveHeaderTab(true, allocator);
                    return true;
                },
                .down, .enter => {
                    self.shell_focus = .center;
                    self.workspace.setStatusText(allocator, self.currentBufferTitle()) catch {};
                    return true;
                },
                else => return false,
            },
            .center => return false,
            .sidebar => switch (key) {
                .up => {
                    self.workspace.sidebar_selected -|= 1;
                    self.workspace.setStatusText(allocator, sidebar_items[self.workspace.sidebar_selected]) catch {};
                    return true;
                },
                .down => {
                    self.workspace.sidebar_selected = @min(self.workspace.sidebar_selected + 1, sidebar_items.len - 1);
                    self.workspace.setStatusText(allocator, sidebar_items[self.workspace.sidebar_selected]) catch {};
                    return true;
                },
                .enter => {
                    self.activateSidebarSelection(allocator);
                    return true;
                },
                .left => {
                    self.moveShellFocus(false, allocator);
                    return true;
                },
                .right => {
                    self.moveShellFocus(true, allocator);
                    return true;
                },
                else => return false,
            },
            .right => switch (key) {
                .up => {
                    self.moveRightPanelSelection(false, allocator);
                    return true;
                },
                .down => {
                    self.moveRightPanelSelection(true, allocator);
                    return true;
                },
                .enter => {
                    self.activateCurrentRightPanelSelection(allocator);
                    return true;
                },
                .backspace => {
                    if (self.workspace.right_panel_mode == .explorer) {
                        self.activateExplorerParent(allocator);
                        return true;
                    }
                    return false;
                },
                .left => {
                    self.moveShellFocus(false, allocator);
                    return true;
                },
                .right => {
                    self.moveShellFocus(true, allocator);
                    return true;
                },
                else => return false,
            },
            .bottom => switch (key) {
                .up => {
                    self.moveBottomPanelSelection(false, allocator);
                    return true;
                },
                .down => {
                    self.moveBottomPanelSelection(true, allocator);
                    return true;
                },
                .enter => {
                    self.activateCurrentBottomPanelSelection(allocator);
                    return true;
                },
                .left, .right => {
                    self.moveShellFocus(key == .right, allocator);
                    return true;
                },
                else => return false,
            },
        }
    }

    fn moveShellFocus(self: *@This(), forward: bool, allocator: std.mem.Allocator) void {
        const order = self.visibleShellFocusOrder();
        var current_index: usize = 0;
        for (order.items[0..order.count], 0..) |item, index| {
            if (item == self.shell_focus) {
                current_index = index;
                break;
            }
        }
        const next_index = if (forward)
            (current_index + 1) % order.count
        else
            (current_index + order.count - 1) % order.count;
        self.shell_focus = order.items[next_index];
        self.workspace.setStatusFmt(allocator, "Focus {s}", .{@tagName(self.shell_focus)}) catch {};
    }

    fn visibleShellFocusOrder(self: *const @This()) VisibleShellOrder {
        var order = VisibleShellOrder{
            .items = .{ .center, .center, .center, .center, .center },
            .count = 0,
        };
        var count: usize = 0;
        if (self.workspace.show_sidebar) {
            order.items[count] = .sidebar;
            count += 1;
        }
        order.items[count] = .tabs;
        count += 1;
        order.items[count] = .center;
        count += 1;
        if (self.workspace.show_explorer) {
            order.items[count] = .right;
            count += 1;
        }
        if (self.workspace.show_problems or self.workspace.show_terminal) {
            order.items[count] = .bottom;
            count += 1;
        }
        order.count = count;
        return order;
    }

    fn handleActionKey(self: *@This(), key: ziggy.Key, ctx: *ziggy.Context) ?ziggy.Command(Msg) {
        var event: ziggy.InputRuntime.KeyEvent = .{ .key = key };
        const resolved = self.actions.handleKey(&event, &self.activeScopes()) orelse return null;
        switch (resolved.action) {
            .quit => return .quit,
            .open_palette => {
                self.workspace.setPaletteMode(.commands);
                self.palette.query.setText(ctx.persistent_allocator, "", 0) catch {};
                self.workspace.setPaletteQuery(ctx.persistent_allocator, "") catch {};
                self.palette.open = !self.palette.open;
                self.palette.selected = 0;
                self.palette.offset = 0;
                if (self.palette.open) {
                    self.workspace.refreshPaletteEntries(ctx.persistent_allocator) catch {};
                    self.palette.refresh(ctx.persistent_allocator, self.workspace.palette_entries.items) catch {};
                    self.workspace.setStatusText(ctx.persistent_allocator, "Palette opened") catch {};
                }
                ctx.requestRedraw();
            },
            .close_overlay => {
                if (self.help_open) {
                    self.help_open = false;
                    self.workspace.setStatusText(ctx.persistent_allocator, "Help closed") catch {};
                } else if (self.palette.open) {
                    self.palette.clear();
                    self.workspace.setPaletteQuery(ctx.persistent_allocator, "") catch {};
                    self.workspace.setStatusText(ctx.persistent_allocator, "Palette closed") catch {};
                } else if (self.workspace.mini.isActive()) {
                    self.cancelMiniMode(ctx.persistent_allocator);
                } else {
                    self.workspace.completion.clear(ctx.persistent_allocator);
                }
                ctx.requestRedraw();
            },
            .palette_next => {
                if (self.workspace.mini.isActive()) {
                    self.workspace.mini.historyPrevious();
                    self.workspace.mini.applySelectedHistory(ctx.persistent_allocator) catch {};
                    self.previewMiniMode();
                } else {
                    self.palette.moveNext();
                }
                ctx.requestRedraw();
            },
            .palette_previous => {
                if (self.workspace.mini.isActive()) {
                    self.workspace.mini.historyNext();
                    self.workspace.mini.applySelectedHistory(ctx.persistent_allocator) catch {};
                    self.previewMiniMode();
                } else {
                    self.palette.movePrevious();
                }
                ctx.requestRedraw();
            },
            .palette_page_up => {
                if (!self.workspace.mini.isActive()) self.palette.pageUp();
                ctx.requestRedraw();
            },
            .palette_page_down => {
                if (!self.workspace.mini.isActive()) self.palette.pageDown();
                ctx.requestRedraw();
            },
            .palette_accept => {
                if (self.workspace.mini.isActive()) {
                    self.acceptMiniMode(ctx.persistent_allocator);
                } else {
                    self.acceptPalette(ctx);
                }
            },
            .navigate_back => {
                if (self.workspace.navigateBack(ctx.persistent_allocator, self.pane_tree.focused) catch false) {
                    self.workspace.reloadSymbolEntries(ctx.persistent_allocator) catch {};
                    self.workspace.reloadProblemEntries(ctx.persistent_allocator) catch {};
                    self.workspace.setStatusText(ctx.persistent_allocator, "History back") catch {};
                    ctx.requestRedraw();
                }
            },
            .navigate_forward => {
                if (self.workspace.navigateForward(ctx.persistent_allocator, self.pane_tree.focused) catch false) {
                    self.workspace.reloadSymbolEntries(ctx.persistent_allocator) catch {};
                    self.workspace.reloadProblemEntries(ctx.persistent_allocator) catch {};
                    self.workspace.setStatusText(ctx.persistent_allocator, "History forward") catch {};
                    ctx.requestRedraw();
                }
            },
            .open_file_search => {
                self.openPaletteMode(.files, "File search", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_buffer_switcher => {
                self.openPaletteMode(.buffers, "Buffer switcher", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .search_project_text => {
                self.openPaletteMode(.search_results, "Project text search", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_symbol_search => {
                self.openPaletteMode(.symbols, "Symbol search", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_recent_projects => {
                self.openPaletteMode(.recent_projects, "Recent projects", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_tasks => {
                self.openPaletteMode(.tasks, "Tasks", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_vcs => {
                self.openPaletteMode(.vcs, "VCS", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .save_document => {
                const path = self.workspace.saveActiveBuffer(ctx.persistent_allocator, self.pane_tree.focused) catch {
                    self.workspace.setStatusText(ctx.persistent_allocator, "Save failed") catch {};
                    ctx.requestRedraw();
                    return .none;
                };
                self.workspace.setStatusFmt(ctx.persistent_allocator, "Saved {s}", .{path}) catch {};
                ctx.requestRedraw();
            },
            .save_all => {
                const count = self.workspace.saveAllBuffers(ctx.persistent_allocator, self.pane_tree.focused) catch {
                    self.workspace.setStatusText(ctx.persistent_allocator, "Save all failed") catch {};
                    ctx.requestRedraw();
                    return .none;
                };
                self.workspace.setStatusFmt(ctx.persistent_allocator, "Saved {d} buffers", .{count}) catch {};
                ctx.requestRedraw();
            },
            .reload_document => {
                const path = self.workspace.reloadActiveBuffer(ctx.persistent_allocator, self.pane_tree.focused) catch {
                    self.workspace.setStatusText(ctx.persistent_allocator, "Reload failed") catch {};
                    ctx.requestRedraw();
                    return .none;
                };
                self.workspace.setStatusFmt(ctx.persistent_allocator, "Reloaded {s}", .{path}) catch {};
                ctx.requestRedraw();
            },
            .reload_all => {
                const count = self.workspace.reloadAllBuffers(ctx.persistent_allocator, self.pane_tree.focused) catch {
                    self.workspace.setStatusText(ctx.persistent_allocator, "Reload all failed") catch {};
                    ctx.requestRedraw();
                    return .none;
                };
                self.workspace.setStatusFmt(ctx.persistent_allocator, "Reloaded {d} buffers", .{count}) catch {};
                ctx.requestRedraw();
            },
            .close_buffer => {
                const path = self.workspace.closeActiveBuffer(ctx.persistent_allocator, self.pane_tree.focused) catch {
                    self.workspace.setStatusText(ctx.persistent_allocator, "Close buffer failed") catch {};
                    ctx.requestRedraw();
                    return .none;
                };
                if (path) |value| {
                    defer ctx.persistent_allocator.free(value);
                    self.workspace.setStatusFmt(ctx.persistent_allocator, "Closed {s}", .{value}) catch {};
                }
                ctx.requestRedraw();
            },
            .close_other_buffers => {
                const kept = self.workspace.closeOtherBuffers(ctx.persistent_allocator, self.pane_tree.focused) catch {
                    self.workspace.setStatusText(ctx.persistent_allocator, "Close other buffers failed") catch {};
                    ctx.requestRedraw();
                    return .none;
                };
                self.workspace.setStatusFmt(ctx.persistent_allocator, "Kept {d} buffer", .{kept}) catch {};
                ctx.requestRedraw();
            },
            .open_find => {
                self.openMiniMode(.find, "", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_goto => {
                const seed = tryCurrentCursorSeed(&self.workspace, ctx.persistent_allocator) catch "";
                defer if (seed.len > 0) ctx.persistent_allocator.free(seed);
                self.openMiniMode(.goto_line, seed, ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_replace => {
                self.openMiniMode(.replace, "", ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_save_as => {
                const current = self.currentBufferPath();
                self.openMiniMode(.save_as, current, ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .open_project_switch => {
                self.openMiniMode(.open_project, self.workspace.project_root, ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .switch_keymap_namespace => {
                self.workspace.cycleKeymapNamespace(ctx.persistent_allocator) catch {};
                self.rebindActions(ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .completion_open => {
                self.workspace.completion.refresh(ctx.persistent_allocator, &self.workspace.editor, &completion_items) catch {};
                ctx.requestRedraw();
            },
            .completion_accept => {
                _ = self.workspace.completion.handleKey(ctx.persistent_allocator, &self.workspace.editor, .tab, &completion_items) catch false;
                self.workspace.setStatusText(ctx.persistent_allocator, "Completion accepted") catch {};
                ctx.requestRedraw();
            },
            .completion_next => {
                _ = self.workspace.completion.handleKey(ctx.persistent_allocator, &self.workspace.editor, .down, &completion_items) catch false;
                ctx.requestRedraw();
            },
            .completion_previous => {
                _ = self.workspace.completion.handleKey(ctx.persistent_allocator, &self.workspace.editor, .up, &completion_items) catch false;
                ctx.requestRedraw();
            },
            .completion_page_up => {
                _ = self.workspace.completion.handleKey(ctx.persistent_allocator, &self.workspace.editor, .page_up, &completion_items) catch false;
                ctx.requestRedraw();
            },
            .completion_page_down => {
                _ = self.workspace.completion.handleKey(ctx.persistent_allocator, &self.workspace.editor, .page_down, &completion_items) catch false;
                ctx.requestRedraw();
            },
            .focus_next_panel => {
                self.moveShellFocus(true, ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .focus_previous_panel => {
                self.moveShellFocus(false, ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .focus_next_pane => {
                self.shell_focus = .center;
                self.workspace.saveEditorToPaneBuffer(ctx.persistent_allocator, self.pane_tree.focused) catch {};
                self.pane_tree.focusNext();
                self.workspace.switchToPaneBuffer(ctx.persistent_allocator, self.pane_tree.focused) catch {};
                self.workspace.setStatusText(ctx.persistent_allocator, "Focused next editor pane") catch {};
                ctx.requestRedraw();
            },
            .focus_previous_pane => {
                self.shell_focus = .center;
                self.workspace.saveEditorToPaneBuffer(ctx.persistent_allocator, self.pane_tree.focused) catch {};
                self.pane_tree.focusPrevious();
                self.workspace.switchToPaneBuffer(ctx.persistent_allocator, self.pane_tree.focused) catch {};
                self.workspace.setStatusText(ctx.persistent_allocator, "Focused previous editor pane") catch {};
                ctx.requestRedraw();
            },
            .toggle_sidebar => {
                self.workspace.show_sidebar = !self.workspace.show_sidebar;
                if (!self.workspace.show_sidebar and self.shell_focus == .sidebar) self.shell_focus = .center;
                self.workspace.setStatusText(ctx.persistent_allocator, if (self.workspace.show_sidebar) "Sidebar shown" else "Sidebar hidden") catch {};
                ctx.requestRedraw();
            },
            .toggle_problems => {
                self.workspace.show_problems = !self.workspace.show_problems;
                if (self.workspace.show_problems) {
                    self.workspace.bottom_panel_mode = .problems;
                } else if (self.workspace.bottom_panel_mode == .problems and self.workspace.show_terminal) {
                    self.workspace.bottom_panel_mode = .terminal;
                }
                if (!self.workspace.show_problems and !self.workspace.show_terminal and self.shell_focus == .bottom) self.shell_focus = .center;
                self.workspace.setStatusText(ctx.persistent_allocator, if (self.workspace.show_problems) "Problems shown" else "Problems hidden") catch {};
                ctx.requestRedraw();
            },
            .toggle_terminal => {
                self.workspace.show_terminal = !self.workspace.show_terminal;
                if (self.workspace.show_terminal) {
                    self.workspace.bottom_panel_mode = .terminal;
                } else if (self.workspace.bottom_panel_mode == .terminal and self.workspace.show_problems) {
                    self.workspace.bottom_panel_mode = .problems;
                }
                if (!self.workspace.show_problems and !self.workspace.show_terminal and self.shell_focus == .bottom) self.shell_focus = .center;
                self.workspace.setStatusText(ctx.persistent_allocator, if (self.workspace.show_terminal) "Terminal shown" else "Terminal hidden") catch {};
                ctx.requestRedraw();
            },
            .toggle_explorer => {
                self.workspace.show_explorer = !self.workspace.show_explorer;
                if (!self.workspace.show_explorer and self.shell_focus == .right) self.shell_focus = .center;
                self.workspace.setStatusText(ctx.persistent_allocator, if (self.workspace.show_explorer) "Explorer shown" else "Explorer hidden") catch {};
                ctx.requestRedraw();
            },
            .open_help => {
                self.toggleHelp(ctx.persistent_allocator);
                ctx.requestRedraw();
            },
            .toggle_word_wrap => {
                self.workspace.toggleWordWrap(ctx.persistent_allocator) catch {};
                ctx.requestRedraw();
            },
            .cycle_right_panel => {
                self.workspace.right_panel_mode = switch (self.workspace.right_panel_mode) {
                    .explorer => .commands,
                    .commands => .buffers,
                    .buffers => .symbols,
                    .symbols => .explorer,
                };
                self.workspace.show_explorer = true;
                self.workspace.setStatusText(ctx.persistent_allocator, "Cycled right panel") catch {};
                ctx.requestRedraw();
            },
            .cycle_bottom_panel => {
                self.workspace.bottom_panel_mode = switch (self.workspace.bottom_panel_mode) {
                    .problems => .terminal,
                    .terminal => .problems,
                };
                self.workspace.show_problems = true;
                self.workspace.show_terminal = true;
                self.workspace.setStatusText(ctx.persistent_allocator, "Cycled bottom panel") catch {};
                ctx.requestRedraw();
            },
        }
        return .none;
    }

    fn handlePaletteTextKey(self: *@This(), ctx: *ziggy.Context, key: ziggy.Key) void {
        switch (key) {
            .backspace => {
                self.palette.query.backspace(ctx.persistent_allocator) catch {};
                self.workspace.setPaletteQuery(ctx.persistent_allocator, self.palette.query.value) catch {};
                self.workspace.refreshPaletteEntries(ctx.persistent_allocator) catch {};
                self.palette.refresh(ctx.persistent_allocator, self.workspace.palette_entries.items) catch {};
            },
            .char => |c| {
                self.palette.query.insertChar(ctx.persistent_allocator, c) catch {};
                self.workspace.setPaletteQuery(ctx.persistent_allocator, self.palette.query.value) catch {};
                self.workspace.refreshPaletteEntries(ctx.persistent_allocator) catch {};
                self.palette.refresh(ctx.persistent_allocator, self.workspace.palette_entries.items) catch {};
            },
            .left => self.palette.query.moveLeft(),
            .right => self.palette.query.moveRight(),
            .home, .ctrl_a => self.palette.query.moveHome(),
            .end, .ctrl_e => self.palette.query.moveEnd(),
            else => {},
        }
        ctx.requestRedraw();
    }

    fn handleMiniModeTextKey(self: *@This(), ctx: *ziggy.Context, key: ziggy.Key) void {
        switch (key) {
            .backspace => self.workspace.mini.backspace(ctx.persistent_allocator) catch {},
            .delete => self.workspace.mini.deleteForward(ctx.persistent_allocator) catch {},
            .char => |c| self.workspace.mini.insertChar(ctx.persistent_allocator, c) catch {},
            .left => self.workspace.mini.moveLeft(),
            .right => self.workspace.mini.moveRight(),
            .home, .ctrl_a => self.workspace.mini.moveHome(),
            .end => self.workspace.mini.moveEnd(),
            else => return,
        }
        self.previewMiniMode();
        ctx.requestRedraw();
    }

    fn acceptPalette(self: *@This(), ctx: *ziggy.Context) void {
        const current = self.palette.current(self.workspace.palette_entries.items) orelse return;
        self.executeWorkspaceCommand(current.label, ctx.persistent_allocator);
        self.palette.clear();
        ctx.requestRedraw();
    }

    fn openMiniMode(self: *@This(), kind: MiniMode.Kind, seed: []const u8, allocator: std.mem.Allocator) void {
        const current_path = self.currentBufferPathOrNull();
        const current_view = ziggy.EditorViewState.capture(&self.workspace.editor, self.workspace.viewport);
        self.workspace.mini.open(allocator, kind, current_view, current_path, seed) catch return;
        self.workspace.setStatusText(allocator, self.workspace.mini.title()) catch {};
        self.previewMiniMode();
    }

    fn previewMiniMode(self: *@This()) void {
        const kind = self.workspace.mini.kind orelse return;
        switch (kind) {
            .find => {
                if (!self.workspace.previewFind()) {
                    self.workspace.restoreMiniOrigin();
                }
            },
            .goto_line => {
                self.workspace.restoreMiniOrigin();
                if (MiniMode.parseGoto(self.workspace.mini.input)) |location| self.workspace.jumpToLineColumn(location.line -| 1, location.column -| 1);
            },
            .replace => {
                self.workspace.restoreMiniOrigin();
                if (MiniMode.parseReplace(self.workspace.mini.input)) |parts| {
                    if (std.mem.indexOf(u8, self.workspace.editor.value, parts.needle)) |index| {
                        self.workspace.editor.selection_anchor = index;
                        self.workspace.editor.cursor = index + parts.needle.len;
                        self.workspace.viewport = ziggy.TextArea.followCursor(&self.workspace.editor, "", self.workspace.viewport);
                    }
                }
            },
            .save_as, .open_project => {},
        }
    }

    fn cancelMiniMode(self: *@This(), allocator: std.mem.Allocator) void {
        self.workspace.restoreMiniOrigin();
        self.workspace.mini.close(allocator);
        self.workspace.setStatusText(allocator, "Mini mode cancelled") catch {};
    }

    fn acceptMiniMode(self: *@This(), allocator: std.mem.Allocator) void {
        const kind = self.workspace.mini.kind orelse return;
        const input = std.mem.trim(u8, self.workspace.mini.input, " \t\r\n");
        switch (kind) {
            .find => {
                _ = self.workspace.previewFind();
                self.workspace.mini.rememberInput(allocator) catch {};
                self.workspace.setStatusFmt(allocator, "Find {s}", .{input}) catch {};
            },
            .goto_line => {
                if (MiniMode.parseGoto(input)) |location| {
                    self.workspace.navigateWithinCurrentBuffer(allocator, location.line -| 1, location.column -| 1) catch {};
                    self.workspace.mini.rememberInput(allocator) catch {};
                    self.workspace.setStatusFmt(allocator, "Goto {d}:{d}", .{ location.line, location.column }) catch {};
                }
            },
            .replace => {
                if (MiniMode.parseReplace(input)) |parts| {
                    const replaced = self.workspace.replaceAllInEditor(allocator, parts.needle, parts.replacement) catch 0;
                    self.workspace.saveEditorToPaneBuffer(allocator, self.pane_tree.focused) catch {};
                    self.workspace.mini.rememberInput(allocator) catch {};
                    self.workspace.setStatusFmt(allocator, "Replaced {d} matches", .{replaced}) catch {};
                }
            },
            .save_as => {
                const path = self.workspace.saveBufferAs(allocator, self.pane_tree.focused, input) catch return;
                self.workspace.mini.rememberInput(allocator) catch {};
                self.workspace.setStatusFmt(allocator, "Saved as {s}", .{path}) catch {};
            },
            .open_project => {
                self.switchProjectWithState(input, allocator);
                self.workspace.mini.rememberInput(allocator) catch {};
            },
        }
        self.workspace.mini.close(allocator);
        self.workspace.reloadSymbolEntries(allocator) catch {};
        self.workspace.reloadProblemEntries(allocator) catch {};
        self.workspace.reloadTerminalLines(allocator) catch {};
        self.workspace.reloadVcsEntries(allocator) catch {};
    }

    fn openPaletteMode(self: *@This(), mode: palette_base.Mode, status_text: []const u8, allocator: std.mem.Allocator) void {
        self.workspace.setPaletteMode(mode);
        self.palette.open = true;
        self.palette.selected = 0;
        self.palette.offset = 0;
        self.palette.query.setText(allocator, "", 0) catch {};
        self.workspace.setPaletteQuery(allocator, "") catch {};
        self.workspace.refreshPaletteEntries(allocator) catch {};
        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
        self.workspace.setStatusText(allocator, status_text) catch {};
    }

    fn toggleHelp(self: *@This(), allocator: std.mem.Allocator) void {
        if (self.help_open) {
            self.help_open = false;
            self.workspace.setStatusText(allocator, "Help closed") catch {};
            return;
        }
        self.reloadHelpContent(allocator);
        self.help_open = true;
        self.help_scroll = 0;
        self.workspace.setStatusText(allocator, "Help opened") catch {};
    }

    fn reloadHelpContent(self: *@This(), allocator: std.mem.Allocator) void {
        const path = std.fs.path.join(allocator, &.{ self.workspace.project_root, help_doc_relative_path }) catch return;
        defer allocator.free(path);
        const next = blk: {
            var file = std.fs.openFileAbsolute(path, .{}) catch |err| switch (err) {
                error.FileNotFound => break :blk allocator.dupe(u8, "Missing docs/help.md\n\nCreate or edit that file to control this help dialog.") catch return,
                else => break :blk allocator.dupe(u8, "Failed to load docs/help.md") catch return,
            };
            defer file.close();
            break :blk file.readToEndAlloc(allocator, 256 * 1024) catch allocator.dupe(u8, "Failed to read docs/help.md") catch return;
        };
        if (self.help_content_owned) allocator.free(self.help_content);
        self.help_content = next;
        self.help_content_owned = true;
    }

    fn rebindActions(self: *@This(), allocator: std.mem.Allocator) void {
        self.actions.clearBindings();
        app_actions.bindActions(&self.actions, self.workspace.keymap_namespace) catch {};
        self.workspace.setStatusFmt(allocator, "Keymap {s}", .{@tagName(self.workspace.keymap_namespace)}) catch {};
    }

    fn switchProjectWithState(self: *@This(), path: []const u8, allocator: std.mem.Allocator) void {
        project_state.save(&self.workspace, allocator) catch {};
        self.workspace.switchProject(allocator, path) catch return;
        if (project_state.load(allocator, self.workspace.project_root) catch null) |saved| {
            defer {
                var owned = saved;
                owned.deinit(allocator);
            }
            project_state.restoreIntoWorkspace(&self.workspace, allocator, &saved) catch {};
        }
        self.rebindActions(allocator);
        self.workspace.switchToPaneBuffer(allocator, self.pane_tree.focused) catch {};
        self.workspace.rememberCurrentLocation(allocator) catch {};
        self.workspace.setStatusFmt(allocator, "Project {s}", .{self.workspace.project_root}) catch {};
    }

    fn currentBufferPath(self: *const @This()) []const u8 {
        return self.currentBufferPathOrNull() orelse "";
    }

    fn currentBufferTitle(self: *const @This()) []const u8 {
        if (self.workspace.buffers.items.items.len == 0) return "untitled";
        return self.workspace.buffers.items.items[self.workspace.active_tab].title;
    }

    fn displayBufferTitle(self: *const @This(), allocator: std.mem.Allocator, index: usize) ![]const u8 {
        if (self.workspace.buffers.items.items.len == 0) return allocator.dupe(u8, "untitled");
        const clamped = clampIndex(index, self.workspace.buffers.items.items.len);
        const buffer = self.workspace.buffers.items.items[clamped];
        return if (buffer.dirty)
            std.fmt.allocPrint(allocator, "{s}*", .{buffer.title})
        else
            allocator.dupe(u8, buffer.title);
    }

    fn currentBufferPathOrNull(self: *const @This()) ?[]const u8 {
        if (self.workspace.buffers.items.items.len == 0) return null;
        return self.workspace.buffers.items.items[self.workspace.active_tab].path;
    }

    fn moveHeaderTab(self: *@This(), forward: bool, allocator: std.mem.Allocator) void {
        if (self.workspace.buffers.items.items.len == 0) return;
        const count = self.workspace.buffers.items.items.len;
        const next = if (forward)
            (self.workspace.active_tab + 1) % count
        else
            (self.workspace.active_tab + count - 1) % count;
        self.switchToHeaderTab(allocator, next);
    }

    fn switchToHeaderTab(self: *@This(), allocator: std.mem.Allocator, tab_index: usize) void {
        if (self.workspace.buffers.items.items.len == 0) return;
        self.workspace.assignBufferToFocusedPane(allocator, self.pane_tree.focused, tab_index) catch return;
        self.workspace.followCursor("");
        self.workspace.reloadSymbolEntries(allocator) catch {};
        self.workspace.reloadProblemEntries(allocator) catch {};
        self.workspace.reloadVcsEntries(allocator) catch {};
        self.workspace.setStatusText(allocator, self.currentBufferTitle()) catch {};
    }

    fn closeHeaderTab(self: *@This(), allocator: std.mem.Allocator, tab_index: usize) void {
        const path = self.workspace.closeBufferAt(allocator, self.pane_tree.focused, tab_index) catch return;
        if (path) |value| {
            defer allocator.free(value);
            self.workspace.setStatusFmt(allocator, "Closed {s}", .{value}) catch {};
        }
    }

    fn executeWorkspaceCommand(self: *@This(), label: []const u8, allocator: std.mem.Allocator) void {
        self.workspace.setStatusText(allocator, label) catch {};
        const current = self.palette.current(self.workspace.palette_entries.items);
        switch (self.workspace.palette_mode) {
            .commands => {
                const raw_id = current orelse return;
                const command_id = command_registry.parseId(raw_id.value orelse raw_id.label) orelse return;
                switch (command_id) {
                    .navigate_back => {
                        if (self.workspace.navigateBack(allocator, self.pane_tree.focused) catch false) {
                            self.workspace.reloadSymbolEntries(allocator) catch {};
                            self.workspace.reloadProblemEntries(allocator) catch {};
                            self.workspace.setStatusText(allocator, "History back") catch {};
                        }
                    },
                    .navigate_forward => {
                        if (self.workspace.navigateForward(allocator, self.pane_tree.focused) catch false) {
                            self.workspace.reloadSymbolEntries(allocator) catch {};
                            self.workspace.reloadProblemEntries(allocator) catch {};
                            self.workspace.setStatusText(allocator, "History forward") catch {};
                        }
                    },
                    .open_file => if (self.workspace.explorer_entries.items.items.len > 0) self.activateExplorerEntry(allocator, self.workspace.explorer_selected),
                    .switch_buffer => {
                        self.workspace.setPaletteMode(.buffers);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .search_recent_files => {
                        self.workspace.setPaletteMode(.recent_files);
                        self.workspace.setPaletteQuery(allocator, "") catch {};
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .search_project_text => {
                        self.workspace.setPaletteMode(.search_results);
                        self.workspace.setPaletteQuery(allocator, self.palette.query.value) catch {};
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .show_clipboard => {
                        self.workspace.setPaletteMode(.clipboard);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .show_recent_projects => {
                        self.workspace.setPaletteMode(.recent_projects);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .show_themes => {
                        self.workspace.setPaletteMode(.themes);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .show_tasks => {
                        self.workspace.setPaletteMode(.tasks);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .show_vcs => {
                        self.workspace.setPaletteMode(.vcs);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .toggle_sidebar => self.workspace.show_sidebar = !self.workspace.show_sidebar,
                    .toggle_explorer => {
                        self.workspace.show_explorer = !self.workspace.show_explorer;
                        self.workspace.right_panel_mode = .explorer;
                    },
                    .show_diagnostics => {
                        self.workspace.show_problems = !self.workspace.show_problems;
                        self.workspace.bottom_panel_mode = .problems;
                    },
                    .toggle_terminal => {
                        self.workspace.show_terminal = !self.workspace.show_terminal;
                        self.workspace.bottom_panel_mode = .terminal;
                    },
                    .save_document => {
                        const path = self.workspace.saveActiveBuffer(allocator, self.pane_tree.focused) catch return;
                        self.workspace.setStatusFmt(allocator, "Saved {s}", .{path}) catch {};
                    },
                    .save_all => {
                        const count = self.workspace.saveAllBuffers(allocator, self.pane_tree.focused) catch return;
                        self.workspace.setStatusFmt(allocator, "Saved {d} buffers", .{count}) catch {};
                    },
                    .reload_document => {
                        const path = self.workspace.reloadActiveBuffer(allocator, self.pane_tree.focused) catch return;
                        self.workspace.setStatusFmt(allocator, "Reloaded {s}", .{path}) catch {};
                    },
                    .reload_all => {
                        const count = self.workspace.reloadAllBuffers(allocator, self.pane_tree.focused) catch return;
                        self.workspace.setStatusFmt(allocator, "Reloaded {d} buffers", .{count}) catch {};
                    },
                    .close_buffer => {
                        const path = self.workspace.closeActiveBuffer(allocator, self.pane_tree.focused) catch return;
                        if (path) |value| {
                            defer allocator.free(value);
                            self.workspace.setStatusFmt(allocator, "Closed {s}", .{value}) catch {};
                        }
                    },
                    .close_other_buffers => {
                        const kept = self.workspace.closeOtherBuffers(allocator, self.pane_tree.focused) catch return;
                        self.workspace.setStatusFmt(allocator, "Kept {d} buffer", .{kept}) catch {};
                    },
                    .find_in_buffer => self.openMiniMode(.find, "", allocator),
                    .goto_line => {
                        const seed = tryCurrentCursorSeed(&self.workspace, allocator) catch "";
                        defer if (seed.len > 0) allocator.free(seed);
                        self.openMiniMode(.goto_line, seed, allocator);
                    },
                    .replace_in_buffer => self.openMiniMode(.replace, "", allocator),
                    .save_document_as => self.openMiniMode(.save_as, self.currentBufferPath(), allocator),
                    .open_project => self.openMiniMode(.open_project, self.workspace.project_root, allocator),
                    .cycle_keymap => {
                        self.workspace.cycleKeymapNamespace(allocator) catch {};
                        self.rebindActions(allocator);
                    },
                    .format_document => self.workspace.setStatusText(allocator, "Format pending") catch {},
                    .search_files => {
                        self.workspace.setPaletteMode(.files);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .search_symbols => {
                        self.workspace.setPaletteMode(.symbols);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .search_commands => {
                        self.workspace.setPaletteMode(.commands);
                        self.workspace.refreshPaletteEntries(allocator) catch {};
                        self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                    },
                    .run_build_task => self.workspace.runTask(allocator, .build) catch {},
                    .run_test_task => self.workspace.runTask(allocator, .tests) catch {},
                    .restore_session_task => self.workspace.runTask(allocator, .restore_session) catch {},
                }
            },
            .buffers => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                if (self.workspace.buffers.bufferIndexByPath(value)) |index| {
                    self.workspace.assignBufferToFocusedPane(allocator, self.pane_tree.focused, index) catch {};
                    self.palette.clear();
                }
            },
            .recent_files => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                self.workspace.navigateToPathLine(allocator, self.pane_tree.focused, value, null, null) catch return;
                self.workspace.reloadSymbolEntries(allocator) catch {};
                self.palette.clear();
            },
            .search_results => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                const location = navigation.parseFileLocation(value) orelse return;
                self.workspace.navigateToPathLine(allocator, self.pane_tree.focused, location.path, location.line -| 1, location.column -| 1) catch return;
                self.palette.clear();
            },
            .clipboard => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                if (std.mem.eql(u8, value, "__clear__")) {
                    self.workspace.clearClipboardHistory(allocator);
                    self.workspace.setStatusText(allocator, "Clipboard history cleared") catch {};
                } else {
                    self.workspace.editor.insertText(allocator, value) catch {};
                    self.workspace.captureClipboardText(allocator, value) catch {};
                }
                self.palette.clear();
            },
            .recent_projects => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                self.switchProjectWithState(value, allocator);
                self.palette.clear();
            },
            .themes => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                self.workspace.setThemeByName(allocator, value) catch {};
                self.palette.clear();
            },
            .tasks => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                const task_id = @import("task_runner.zig").parseId(value) orelse return;
                self.workspace.runTask(allocator, task_id) catch {};
                self.palette.clear();
            },
            .vcs => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                if (std.mem.eql(u8, value, "__refresh__")) {
                    self.workspace.reloadVcsEntries(allocator) catch {};
                    self.workspace.setStatusText(allocator, "VCS refreshed") catch {};
                } else if (std.mem.eql(u8, value, "__diff_stat__")) {
                    self.workspace.show_terminal = true;
                    self.workspace.bottom_panel_mode = .terminal;
                    self.workspace.showGitDiffStat(allocator) catch {};
                    self.workspace.setStatusText(allocator, "Git diff stat") catch {};
                } else if (std.mem.eql(u8, value, "__project_root__")) {
                    self.workspace.setStatusText(allocator, self.workspace.project_root) catch {};
                } else if (value.len > 3 and value[2] == ' ') {
                    self.workspace.navigateToPathLine(allocator, self.pane_tree.focused, std.mem.trimLeft(u8, value[3..], " "), null, null) catch return;
                }
                self.palette.clear();
            },
            .files => {
                const entry = current orelse return;
                const value = entry.value orelse return;
                self.workspace.navigateToPathLine(allocator, self.pane_tree.focused, value, null, null) catch return;
                self.workspace.reloadSymbolEntries(allocator) catch {};
                self.workspace.reloadProblemEntries(allocator) catch {};
                self.palette.clear();
            },
            .symbols => {
                const entry = current orelse return;
                const value = entry.value orelse entry.label;
                if (navigation.lineFromSymbolLabel(value)) |line| self.workspace.navigateWithinCurrentBuffer(allocator, line -| 1, 0) catch {};
                self.workspace.setStatusText(allocator, value) catch {};
                self.palette.clear();
            },
        }
        self.workspace.reloadProblemEntries(allocator) catch {};
        self.workspace.reloadTerminalLines(allocator) catch {};
        self.workspace.reloadVcsEntries(allocator) catch {};
    }

    fn handleMouse(self: *@This(), mouse: ziggy.Mouse, ctx: *ziggy.Context) void {
        const summary = self.mouse.observe(mouse, ctx.now_ms);
        const layout = self.computeLayout(ctx.size);
        const region = self.regionAt(mouse, layout);
        if (summary.wheel_y != 0) {
            if (self.palette.open) {
                if (summary.wheel_y > 0) self.palette.moveNext() else self.palette.movePrevious();
                ctx.requestRedraw();
                return;
            }
            if (self.workspace.completion.popup.visible) {
                _ = self.workspace.completion.handleKey(
                    ctx.persistent_allocator,
                    &self.workspace.editor,
                    if (summary.wheel_y > 0) .down else .up,
                    &completion_items,
                ) catch false;
                ctx.requestRedraw();
                return;
            }
            self.applyWheel(summary.wheel_y, region, ctx.persistent_allocator);
            self.workspace.reloadProblemEntries(ctx.persistent_allocator) catch {};
            ctx.requestRedraw();
            return;
        }

        if (!mouse.pressed) return;

        self.shell_focus = switch (region) {
            .header_tabs => .tabs,
            .sidebar => .sidebar,
            .editor => .center,
            .right_panel => .right,
            .bottom_panel => .bottom,
            .none => self.shell_focus,
        };

        const hovered = switch (region) {
            .header_tabs => "tabs",
            .sidebar => "sidebar",
            .editor => "editor",
            .right_panel => "right-panel",
            .bottom_panel => "bottom-panel",
            .none => "workspace",
        };
        if (self.hover.update(hovered, ctx.now_ms)) {
            self.workspace.setStatusText(ctx.persistent_allocator, hovered) catch {};
        }

        if (region == .header_tabs and (mouse.button == .middle or mouse.button == .right)) {
            if (self.hitTestHeaderTab(mouse, layout)) |selected| self.closeHeaderTab(ctx.persistent_allocator, selected);
            ctx.requestRedraw();
            return;
        }

        if (mouse.button != .left) {
            ctx.requestRedraw();
            return;
        }

        switch (region) {
            .header_tabs => {
                if (self.hitTestHeaderTab(mouse, layout)) |selected| {
                    self.switchToHeaderTab(ctx.persistent_allocator, selected);
                }
            },
            .sidebar => {
                if (self.hitTestSidebar(mouse, layout)) |selected| {
                    self.workspace.show_sidebar = true;
                    self.workspace.sidebar_selected = selected;
                    switch (self.workspace.sidebar_selected) {
                        0 => self.workspace.right_panel_mode = .explorer,
                        2 => self.workspace.right_panel_mode = .symbols,
                        3 => self.workspace.bottom_panel_mode = .problems,
                        4 => self.workspace.right_panel_mode = .buffers,
                        5 => self.workspace.right_panel_mode = .commands,
                        else => {},
                    }
                    self.workspace.setStatusText(ctx.persistent_allocator, sidebar_items[self.workspace.sidebar_selected]) catch {};
                }
            },
            .editor => {
                self.applyEditorMouse(summary.click_count, mouse, layout);
                self.workspace.reloadSymbolEntries(ctx.persistent_allocator) catch {};
                self.workspace.reloadProblemEntries(ctx.persistent_allocator) catch {};
                self.workspace.setStatusText(ctx.persistent_allocator, if (summary.click_count >= 3) "Editor line selected" else if (summary.click_count == 2) "Editor token selected" else "Editor cursor moved") catch {};
            },
            .right_panel => self.handleRightPanelClick(summary.click_count, mouse, layout, ctx.persistent_allocator),
            .bottom_panel => self.handleBottomPanelClick(mouse, layout, ctx.persistent_allocator),
            .none => {},
        }
        ctx.requestRedraw();
    }

    pub fn viewNode(self: *@This(), ctx: *ziggy.Context) !*const ziggy.Node {
        const theme = app_theme.agentTheme(self.workspace.theme_name);
        const layout = self.computeLayout(ctx.size);
        self.workspace.syncViewport(layout.editor_width, layout.editor_height, "");
        const tab_labels = try self.workspace.tabLabels(ctx.allocator);
        const sidebar_active = self.shell_focus == .sidebar;
        const editor_active = self.shell_focus == .center and self.pane_tree.focused == 1;
        const outline_active = self.shell_focus == .center and self.pane_tree.focused == 2;
        const preview_active = self.shell_focus == .center and self.pane_tree.focused == 3;

        const header = try ziggy.HeaderBar.build(ctx.allocator, app_theme.AppTitle, .{
            .subtitle = if (app_theme.AppSubtitle.len == 0) null else app_theme.AppSubtitle,
            .right_text = if (self.workspace.buffers.items.items.len > 0) self.workspace.buffers.items.items[self.workspace.active_tab].path else "no buffer",
            .tabs = tab_labels,
            .selected_tab = self.workspace.active_tab,
            .style = theme.pane,
            .title_style = theme.pane_active,
            .subtitle_style = theme.status_idle,
            .right_style = theme.selected_alt,
            .tab_style = theme.pane,
            .tab_selected_style = if (self.shell_focus == .tabs) theme.pane_active else theme.selected,
            .border_style = theme.border_style,
        });

        const editor_pane = try ziggy.EditorPane.build(ctx.allocator, &self.workspace.editor, .{
            .title = if (self.workspace.buffers.items.items.len > 0)
                try activeTitle(ctx.allocator, try self.displayBufferTitle(ctx.allocator, self.workspace.active_tab), editor_active)
            else
                try activeTitle(ctx.allocator, "untitled", editor_active),
            .viewport = self.workspace.viewport,
            .theme = themedPane(theme, editor_active),
            .viewport_height = layout.editor_height,
            .wrap_lines = self.workspace.wrap_editor,
            .border_style = theme.border_style,
        });

        const sidebar_list = try ziggy.List.build(ctx.allocator, &sidebar_items, .{
            .selected = self.workspace.sidebar_selected,
            .marker = "> ",
            .unselected_marker = "  ",
            .style = theme.pane,
            .selected_style = theme.selected,
        });
        const sidebar_text = try std.fmt.allocPrint(
            ctx.allocator,
            "section: {s}\nfocus: {s}\nShift+Tab panel cycle\nEnter opens the selected section",
            .{ sidebar_items[self.workspace.sidebar_selected], @tagName(self.shell_focus) },
        );
        const sidebar_note = try ziggy.Card.build(ctx.allocator, "Tips", .{
            .body = sidebar_text,
            .style = theme.pane,
            .border_style = theme.border_style,
        });
        const sidebar_body = try ziggy.VStack.buildWithWeights(ctx.allocator, &.{ sidebar_list, sidebar_note }, 1, &.{ 4, 2 });
        const sidebar_panel = try ziggy.Box.buildWithOptions(ctx.allocator, try activeTitle(ctx.allocator, "Workspace", sidebar_active), sidebar_body, .{
            .style = themedPane(theme, sidebar_active).pane,
            .border_style = theme.border_style,
            .padding_left = 1,
            .padding_right = 1,
            .padding_top = 1,
            .padding_bottom = 1,
        });

        const utility_panel = if (self.palette.open) blk: {
            const labels = try self.palette.labels(ctx.allocator, self.workspace.palette_entries.items);
            break :blk try ziggy.CommandDialog.build(ctx.allocator, "Command Palette", self.palette.query.value, labels, .{
                .selected = self.palette.selected,
                .offset = self.palette.offset,
                .cursor = self.palette.query.cursor,
                .hint = "Ctrl+P toggles, arrows move, Enter accepts",
                .style = theme.pane,
                .selected_style = theme.selected,
                .box_style = theme.pane,
                .border_style = theme.border_style,
            });
        } else if (self.workspace.mini.isActive()) blk: {
            const labels = try self.workspace.mini.labels(ctx.allocator);
            break :blk try ziggy.CommandDialog.build(ctx.allocator, self.workspace.mini.title(), self.workspace.mini.input, labels, .{
                .selected = 0,
                .offset = 0,
                .cursor = self.workspace.mini.cursor,
                .hint = self.workspace.mini.hint(),
                .style = theme.pane,
                .selected_style = theme.selected,
                .box_style = theme.pane,
                .border_style = theme.border_style,
            });
        } else if (self.workspace.completion.popup.visible) blk: {
            break :blk (try completion_dropdown.build(ctx.allocator, &self.workspace.completion.popup, theme)) orelse try ziggy.Card.build(ctx.allocator, try activeTitle(ctx.allocator, "Inspector", false), .{
                .subtitle = "completion state",
                .body = "completion popup hidden",
                .style = theme.pane,
                .border_style = theme.border_style,
            });
        } else blk: {
            const task = if (self.workspace.tasks.last_run) |last_run|
                @import("task_runner.zig").find(last_run)
            else
                null;
            const repo_body = try std.fmt.allocPrint(
                ctx.allocator,
                "project: {s}\nbranch: {s}\nchanges: {d} modified, {d} untracked\nahead/behind: {d}/{d}\nlast task: {s}\nterminal: {s}\n\nPanels\n- F8 workspace {s}\n- F9 explorer {s}\n- F10 problems {s}\n- Ctrl+H opens docs/help.md\n\nEditor\n- Ctrl+S saves current file\n- Ctrl+W closes current file\n- Alt+Z toggles word wrap\n- Mouse wheel scrolls file\n- Click tab to switch buffer\n- Middle/right click tab closes it\n\nExplorer\n- single click selects\n- double click file opens\n- click folder enters it\n- Backspace goes parent",
                .{
                    std.fs.path.basename(self.workspace.project_root),
                    self.workspace.vcs.branch orelse "detached",
                    self.workspace.vcs.changed,
                    self.workspace.vcs.untracked,
                    self.workspace.vcs.ahead,
                    self.workspace.vcs.behind,
                    if (task) |value| value.label else "none",
                    if (self.workspace.terminal.lines.items.len > 0) self.workspace.terminal.lines.items[self.workspace.terminal.selected] else "idle",
                    if (self.workspace.show_sidebar) "on" else "off",
                    if (self.workspace.show_explorer) "on" else "off",
                    if (self.workspace.show_problems) "on" else "off",
                },
            );
            break :blk try ziggy.Card.build(ctx.allocator, try activeTitle(ctx.allocator, "Details", self.shell_focus == .right), .{
                .subtitle = "repo, task, terminal, controls",
                .body = repo_body,
                .style = themedPane(theme, self.shell_focus == .right).pane,
                .border_style = theme.border_style,
            });
        };

        const outline_list = try ziggy.List.build(ctx.allocator, self.workspace.symbol_entries.items, .{
            .selected = clampIndex(self.workspace.symbol_selected, self.workspace.symbol_entries.items.len),
            .offset = ziggy.SelectionModel.windowOffset(self.workspace.symbol_selected, self.workspace.symbol_entries.items.len, widget_ids.right_panel_visible_rows, 0),
            .marker = "> ",
            .unselected_marker = "  ",
            .style = theme.pane,
            .selected_style = theme.selected_alt,
        });
        const outline_panel = try ziggy.Box.buildWithOptions(ctx.allocator, try activeTitle(ctx.allocator, "Symbols", outline_active), outline_list, .{
            .style = themedPane(theme, outline_active).pane,
            .border_style = theme.border_style,
            .padding_left = 1,
            .padding_right = 1,
            .padding_top = 1,
            .padding_bottom = 1,
        });
        const preview_body = try std.fmt.allocPrint(
            ctx.allocator,
            "Project:\n- root: {s}\n- explorer items: {d}\n- vcs entries: {d}\n- terminal lines: {d}\n- bottom mode: {s}\n- right mode: {s}",
            .{
                self.workspace.project_root,
                self.workspace.explorer_entries.items.items.len,
                self.workspace.vcs_entries.items.len,
                self.workspace.terminal.lines.items.len,
                @tagName(self.workspace.bottom_panel_mode),
                @tagName(self.workspace.right_panel_mode),
            },
        );
        const preview_panel = try ziggy.Card.build(ctx.allocator, try activeTitle(ctx.allocator, "Preview", preview_active), .{
            .subtitle = "workspace state",
            .body = preview_body,
            .style = themedPane(theme, preview_active).pane,
            .border_style = theme.border_style,
        });

        const center_panes = try self.pane_tree.build(ctx.allocator, .{
            .width = layout.center_width,
            .height = layout.center_height,
        }, &.{
            .{ .id = 1, .node = editor_pane },
            .{ .id = 2, .node = outline_panel },
            .{ .id = 3, .node = preview_panel },
        });

        const right_top = if (self.workspace.show_explorer) try self.buildRightPanel(ctx.allocator, theme) else null;

        const problems_panel = try self.buildProblemsPanel(ctx.allocator, theme);
        const terminal_panel = try self.buildTerminalPanel(ctx.allocator, theme);

        const active_bottom = blk: {
            if (self.workspace.bottom_panel_mode == .problems and self.workspace.show_problems) break :blk problems_panel;
            if (self.workspace.bottom_panel_mode == .terminal and self.workspace.show_terminal) break :blk terminal_panel;
            if (self.workspace.show_problems) break :blk problems_panel;
            break :blk terminal_panel;
        };

        const body = try ziggy.DockShell.build(ctx.allocator, .{
            .layout = layout,
            .center = center_panes,
            .sidebar = if (self.workspace.show_sidebar) .{
                .node = sidebar_panel,
                .width = layout.sidebar_width,
            } else null,
            .right = if (self.workspace.show_explorer) .{
                .top = right_top.?,
                .bottom = utility_panel,
                .width = layout.right_width,
            } else null,
            .bottom = if (self.workspace.show_problems or self.workspace.show_terminal) active_bottom else null,
        });

        const footer = try status_bar.build(ctx.allocator, theme, self.workspace.statusBarState(self.pane_tree.focused, @tagName(self.shell_focus)));
        const root = try ziggy.VStack.buildWithWeights(ctx.allocator, &.{ header, body, footer }, 1, &.{ layout.header_height, layout.body_height, layout.footer_height });
        if (!self.help_open) return root;

        const help_viewport = self.helpViewportLines(ctx.size.height);
        const help_body = try self.visibleHelpBody(ctx.allocator, help_viewport);
        const help_text = try ziggy.Text.buildWithOptions(ctx.allocator, help_body, .{
            .style = theme.pane_active,
            .wrap = .wrap,
        });
        const help_scroll = try ziggy.ScrollContainer.build(ctx.allocator, help_text, .{
            .offset = self.help_scroll,
            .viewport = help_viewport,
            .total = self.helpLineCount(),
            .style = theme.pane_active,
            .scrollbar_style = theme.pane_active,
            .thumb_style = theme.selected_alt,
            .border_style = theme.border_style,
            .show_box = false,
        });
        const modal = try ziggy.Modal.buildNodeWithOptions(ctx.allocator, "Help", help_scroll, .{
            .style = theme.pane_active,
            .border_style = theme.border_style,
        });
        return try ziggy.allocNode(ctx.allocator, .{ .overlay = .{ .base = root, .overlay = modal } });
    }

    fn computeLayout(self: *const @This(), size: ziggy.Size) app_layout.Layout {
        return app_layout.computeWithPanels(
            self.workspace.show_sidebar,
            self.workspace.show_explorer,
            self.workspace.show_problems,
            self.workspace.show_terminal,
            size,
        );
    }

    fn buildRightPanel(self: *const @This(), allocator: std.mem.Allocator, theme: ziggy.AgentTheme) !*const ziggy.Node {
        const active_theme = themedPane(theme, self.shell_focus == .right);
        return switch (self.workspace.right_panel_mode) {
            .explorer => blk: {
                const item_count = self.workspace.explorer_entries.items.items.len;
                const offset = ziggy.SelectionModel.windowOffset(self.workspace.explorer_selected, item_count, widget_ids.right_panel_visible_rows, 0);
                const list = try ziggy.List.build(allocator, self.workspace.explorer_entries.items.items, .{
                    .selected = clampIndex(self.workspace.explorer_selected, self.workspace.explorer_entries.items.items.len),
                    .offset = offset,
                    .marker = "> ",
                    .unselected_marker = "  ",
                    .style = theme.pane,
                    .selected_style = theme.selected,
                });
                break :blk try ziggy.ScrollContainer.build(allocator, list, .{
                    .title = if (self.shell_focus == .right) "Explorer [Active]" else "Explorer",
                    .offset = offset,
                    .viewport = widget_ids.right_panel_visible_rows,
                    .total = item_count,
                    .style = active_theme.pane,
                    .scrollbar_style = theme.pane,
                    .thumb_style = theme.selected_alt,
                    .border_style = theme.border_style,
                });
            },
            .commands => blk: {
                const labels = try allocator.alloc([]const u8, command_registry.all.len);
                for (command_registry.all, 0..) |command, index| labels[index] = command.label;
                const offset = ziggy.SelectionModel.windowOffset(self.workspace.command_selected, labels.len, widget_ids.right_panel_visible_rows, 0);
                const list = try ziggy.List.build(allocator, labels, .{
                    .selected = @min(self.workspace.command_selected, labels.len -| 1),
                    .offset = offset,
                    .marker = "> ",
                    .unselected_marker = "  ",
                    .style = theme.pane,
                    .selected_style = theme.selected,
                });
                break :blk try ziggy.ScrollContainer.build(allocator, list, .{
                    .title = if (self.shell_focus == .right) "Commands [Active]" else "Commands",
                    .offset = offset,
                    .viewport = widget_ids.right_panel_visible_rows,
                    .total = labels.len,
                    .style = active_theme.pane,
                    .scrollbar_style = theme.pane,
                    .thumb_style = theme.selected_alt,
                    .border_style = theme.border_style,
                });
            },
            .buffers => blk: {
                const labels = try self.workspace.tabLabels(allocator);
                const offset = ziggy.SelectionModel.windowOffset(self.workspace.buffer_selected, labels.len, widget_ids.right_panel_visible_rows, 0);
                const list = try ziggy.List.build(allocator, labels, .{
                    .selected = clampIndex(self.workspace.buffer_selected, labels.len),
                    .offset = offset,
                    .marker = "> ",
                    .unselected_marker = "  ",
                    .style = theme.pane,
                    .selected_style = theme.selected,
                });
                break :blk try ziggy.ScrollContainer.build(allocator, list, .{
                    .title = if (self.shell_focus == .right) "Buffers [Active]" else "Buffers",
                    .offset = offset,
                    .viewport = widget_ids.right_panel_visible_rows,
                    .total = labels.len,
                    .style = active_theme.pane,
                    .scrollbar_style = theme.pane,
                    .thumb_style = theme.selected_alt,
                    .border_style = theme.border_style,
                });
            },
            .symbols => blk: {
                const offset = ziggy.SelectionModel.windowOffset(self.workspace.symbol_selected, self.workspace.symbol_entries.items.len, widget_ids.right_panel_visible_rows, 0);
                const list = try ziggy.List.build(allocator, self.workspace.symbol_entries.items, .{
                    .selected = clampIndex(self.workspace.symbol_selected, self.workspace.symbol_entries.items.len),
                    .offset = offset,
                    .marker = "> ",
                    .unselected_marker = "  ",
                    .style = theme.pane,
                    .selected_style = theme.selected,
                });
                break :blk try ziggy.ScrollContainer.build(allocator, list, .{
                    .title = if (self.shell_focus == .right) "Symbols [Active]" else "Symbols",
                    .offset = offset,
                    .viewport = widget_ids.right_panel_visible_rows,
                    .total = self.workspace.symbol_entries.items.len,
                    .style = active_theme.pane,
                    .scrollbar_style = theme.pane,
                    .thumb_style = theme.selected_alt,
                    .border_style = theme.border_style,
                });
            },
        };
    }

    fn buildProblemsPanel(self: *const @This(), allocator: std.mem.Allocator, theme: ziggy.AgentTheme) !*const ziggy.Node {
        const active_theme = themedPane(theme, self.shell_focus == .bottom and self.workspace.bottom_panel_mode == .problems);
        const offset = ziggy.SelectionModel.windowOffset(self.workspace.problem_selected, self.workspace.diagnostics.display.items.len, widget_ids.bottom_panel_visible_rows, 0);
        const list = try ziggy.List.build(allocator, self.workspace.diagnostics.display.items, .{
            .selected = clampIndex(self.workspace.problem_selected, self.workspace.diagnostics.display.items.len),
            .offset = offset,
            .marker = "> ",
            .unselected_marker = "  ",
            .style = theme.pane,
            .selected_style = theme.selected,
        });
        return try ziggy.ScrollContainer.build(allocator, list, .{
            .title = if (self.shell_focus == .bottom and self.workspace.bottom_panel_mode == .problems) "Problems [Active]" else "Problems",
            .offset = offset,
            .viewport = widget_ids.bottom_panel_visible_rows,
            .total = self.workspace.diagnostics.display.items.len,
            .style = active_theme.pane,
            .scrollbar_style = theme.pane,
            .thumb_style = theme.selected_alt,
            .border_style = theme.border_style,
        });
    }

    fn buildTerminalPanel(self: *const @This(), allocator: std.mem.Allocator, theme: ziggy.AgentTheme) !*const ziggy.Node {
        const active_theme = themedPane(theme, self.shell_focus == .bottom and self.workspace.bottom_panel_mode == .terminal);
        const offset = ziggy.SelectionModel.windowOffset(self.workspace.terminal.selected, self.workspace.terminal.lines.items.len, widget_ids.bottom_panel_visible_rows, 0);
        const list = try ziggy.List.build(allocator, self.workspace.terminal.lines.items, .{
            .selected = clampIndex(self.workspace.terminal.selected, self.workspace.terminal.lines.items.len),
            .offset = offset,
            .marker = "  ",
            .unselected_marker = "  ",
            .style = theme.pane,
            .selected_style = theme.pane,
        });
        return try ziggy.ScrollContainer.build(allocator, list, .{
            .title = if (self.shell_focus == .bottom and self.workspace.bottom_panel_mode == .terminal) "Terminal [Active]" else "Terminal",
            .offset = offset,
            .viewport = widget_ids.bottom_panel_visible_rows,
            .total = self.workspace.terminal.lines.items.len,
            .style = active_theme.pane,
            .scrollbar_style = theme.pane,
            .thumb_style = theme.selected_alt,
            .border_style = theme.border_style,
        });
    }

    fn applyEditorMouse(self: *@This(), click_count: u8, mouse: ziggy.Mouse, layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) void {
        self.shell_focus = .center;
        _ = self.pane_tree.focusPane(1);
        const rect = self.editorTextRect(layout) orelse return;
        if (!self.workspace.setCursorFromScreenPoint(rect, "", mouse.x, mouse.y)) return;
        switch (click_count) {
            2 => {
                if (self.workspace.editor.tokenRangeAtCursor()) |range| {
                    self.workspace.editor.selection_anchor = range.start;
                    self.workspace.editor.cursor = range.end;
                }
            },
            3...255 => {
                const current_line = self.workspace.editor.currentLine();
                const start = self.workspace.editor.cursorFromLineColumn(current_line, 0);
                const end = self.workspace.editor.cursorFromLineColumn(current_line, 4096);
                self.workspace.editor.selection_anchor = start;
                self.workspace.editor.cursor = end;
            },
            else => {},
        }
    }

    fn regionAt(self: *const @This(), mouse: ziggy.Mouse, layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) PanelRegion {
        if (self.hitTestHeaderTab(mouse, layout) != null) return .header_tabs;
        if (self.hitTestSidebar(mouse, layout) != null) return .sidebar;
        if (layout.bottomRect()) |rect| {
            if (rect.contains(mouse.x, mouse.y)) return .bottom_panel;
        }
        if (layout.rightRect()) |rect| {
            if (rect.contains(mouse.x, mouse.y)) return .right_panel;
        }
        if (layout.centerRect().contains(mouse.x, mouse.y)) return .editor;
        return .none;
    }

    fn applyWheel(self: *@This(), wheel_y: i16, region: PanelRegion, allocator: std.mem.Allocator) void {
        const direction_next = wheel_y > 0;
        switch (region) {
            .header_tabs => {},
            .sidebar => {
                if (direction_next) {
                    self.workspace.sidebar_selected = @min(self.workspace.sidebar_selected + 1, sidebar_items.len - 1);
                } else {
                    self.workspace.sidebar_selected -|= 1;
                }
                self.workspace.setStatusText(allocator, sidebar_items[self.workspace.sidebar_selected]) catch {};
            },
            .editor => {
                self.workspace.scrollViewportLines(if (direction_next) 3 else -3);
                self.workspace.setStatusText(allocator, "Editor scrolled") catch {};
            },
            .right_panel => {
                self.moveRightPanelSelection(direction_next, allocator);
            },
            .bottom_panel => {
                if (self.workspace.diagnostics.entries.items.len > 0) {
                    if (direction_next) {
                        self.workspace.problem_selected = @min(self.workspace.problem_selected + 1, self.workspace.diagnostics.entries.items.len - 1);
                    } else {
                        self.workspace.problem_selected -|= 1;
                    }
                }
                self.workspace.diagnostics.selected = self.workspace.problem_selected;
                self.workspace.setStatusText(allocator, @tagName(self.workspace.bottom_panel_mode)) catch {};
            },
            .none => {},
        }
    }

    fn moveRightPanelSelection(self: *@This(), direction_next: bool, allocator: std.mem.Allocator) void {
        switch (self.workspace.right_panel_mode) {
            .explorer => {
                if (self.workspace.explorer_entries.items.items.len == 0) return;
                if (direction_next) {
                    self.workspace.explorer_selected = @min(self.workspace.explorer_selected + 1, self.workspace.explorer_entries.items.items.len - 1);
                } else {
                    self.workspace.explorer_selected -|= 1;
                }
                self.workspace.setStatusText(allocator, "Explorer moved") catch {};
            },
            .commands => {
                if (direction_next) {
                    self.workspace.command_selected = @min(self.workspace.command_selected + 1, command_registry.all.len - 1);
                } else {
                    self.workspace.command_selected -|= 1;
                }
                self.workspace.setStatusText(allocator, command_registry.all[self.workspace.command_selected].label) catch {};
            },
            .buffers => {
                if (self.workspace.buffers.items.items.len == 0) return;
                if (direction_next) {
                    self.workspace.buffer_selected = @min(self.workspace.buffer_selected + 1, self.workspace.buffers.items.items.len - 1);
                } else {
                    self.workspace.buffer_selected -|= 1;
                }
                self.workspace.setStatusText(allocator, self.workspace.buffers.items.items[self.workspace.buffer_selected].title) catch {};
            },
            .symbols => {
                if (self.workspace.symbol_entries.items.len == 0) return;
                if (direction_next) {
                    self.workspace.symbol_selected = @min(self.workspace.symbol_selected + 1, self.workspace.symbol_entries.items.len - 1);
                } else {
                    self.workspace.symbol_selected -|= 1;
                }
                self.workspace.setStatusText(allocator, "Symbol moved") catch {};
            },
        }
    }

    fn moveBottomPanelSelection(self: *@This(), direction_next: bool, allocator: std.mem.Allocator) void {
        switch (self.workspace.bottom_panel_mode) {
            .problems => {
                if (self.workspace.diagnostics.entries.items.len > 0) {
                    if (direction_next) {
                        self.workspace.problem_selected = @min(self.workspace.problem_selected + 1, self.workspace.diagnostics.entries.items.len - 1);
                    } else {
                        self.workspace.problem_selected -|= 1;
                    }
                }
                self.workspace.diagnostics.selected = self.workspace.problem_selected;
                self.workspace.setStatusText(allocator, "Problems focused") catch {};
            },
            .terminal => {
                if (self.workspace.terminal.lines.items.len > 0) {
                    if (direction_next) {
                        self.workspace.terminal.selected = @min(self.workspace.terminal.selected + 1, self.workspace.terminal.lines.items.len - 1);
                    } else {
                        self.workspace.terminal.selected -|= 1;
                    }
                }
                self.workspace.setStatusText(allocator, "Terminal focused") catch {};
            },
        }
    }

    fn activateSidebarSelection(self: *@This(), allocator: std.mem.Allocator) void {
        switch (self.workspace.sidebar_selected) {
            0 => {
                self.workspace.show_explorer = true;
                self.workspace.right_panel_mode = .explorer;
                self.shell_focus = .right;
            },
            1 => self.openPaletteMode(.search_results, "Project text search", allocator),
            2 => {
                self.workspace.right_panel_mode = .symbols;
                self.shell_focus = .right;
            },
            3 => {
                self.workspace.show_problems = true;
                self.workspace.bottom_panel_mode = .problems;
                self.shell_focus = .bottom;
            },
            4 => {
                self.workspace.right_panel_mode = .buffers;
                self.shell_focus = .right;
            },
            5 => {
                self.workspace.right_panel_mode = .commands;
                self.shell_focus = .right;
            },
            else => {},
        }
        self.workspace.setStatusText(allocator, sidebar_items[self.workspace.sidebar_selected]) catch {};
    }

    fn activateCurrentRightPanelSelection(self: *@This(), allocator: std.mem.Allocator) void {
        switch (self.workspace.right_panel_mode) {
            .explorer => self.activateExplorerEntry(allocator, self.workspace.explorer_selected),
            .commands => {
                const command = command_registry.all[self.workspace.command_selected];
                self.executeWorkspaceCommand(command.label, allocator);
            },
            .buffers => {
                self.workspace.assignBufferToFocusedPane(allocator, self.pane_tree.focused, self.workspace.buffer_selected) catch {};
                self.shell_focus = .center;
            },
            .symbols => {
                self.activateSymbolEntry(allocator);
                self.shell_focus = .center;
            },
        }
    }

    fn activateCurrentBottomPanelSelection(self: *@This(), allocator: std.mem.Allocator) void {
        switch (self.workspace.bottom_panel_mode) {
            .problems => {
                self.activateProblemEntry(allocator);
                self.shell_focus = .center;
            },
            .terminal => {
                self.workspace.setStatusText(allocator, "Terminal panel active") catch {};
            },
        }
    }

    fn handleRightPanelClick(self: *@This(), click_count: u8, mouse: ziggy.Mouse, layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 })), allocator: std.mem.Allocator) void {
        switch (self.workspace.right_panel_mode) {
            .explorer => {
                const selected = self.hitTestRightPanelSelectable(mouse, layout, self.workspace.explorer_entries.items.items.len, self.rightPanelOffset(.explorer)) orelse return;
                self.workspace.explorer_selected = selected;
                if (self.workspace.explorer_entries.isDirAt(selected) or self.workspace.explorer_entries.isParentAt(selected) or click_count >= 2) {
                    self.activateExplorerEntry(allocator, self.workspace.explorer_selected);
                } else {
                    self.workspace.setStatusText(allocator, self.workspace.explorer_entries.labelAt(selected)) catch {};
                }
            },
            .commands => {
                const selected = self.hitTestRightPanelSelectable(mouse, layout, command_registry.all.len, self.rightPanelOffset(.commands)) orelse return;
                self.workspace.command_selected = selected;
                self.workspace.setPaletteMode(.commands);
                self.workspace.refreshPaletteEntries(allocator) catch {};
                self.palette.refresh(allocator, self.workspace.palette_entries.items) catch {};
                const command = command_registry.all[self.workspace.command_selected];
                self.workspace.setStatusText(allocator, command.label) catch {};
                self.executeWorkspaceCommand(command.label, allocator);
            },
            .buffers => {
                const selected = self.hitTestRightPanelSelectable(mouse, layout, self.workspace.buffers.items.items.len, self.rightPanelOffset(.buffers)) orelse return;
                self.workspace.buffer_selected = selected;
                if (click_count >= 2) {
                    self.workspace.assignBufferToFocusedPane(allocator, self.pane_tree.focused, self.workspace.buffer_selected) catch {};
                    self.workspace.setStatusText(allocator, self.workspace.buffers.items.items[self.workspace.active_tab].title) catch {};
                } else {
                    self.workspace.setStatusText(allocator, self.workspace.buffers.items.items[self.workspace.buffer_selected].title) catch {};
                }
            },
            .symbols => {
                const selected = self.hitTestRightPanelSelectable(mouse, layout, self.workspace.symbol_entries.items.len, self.rightPanelOffset(.symbols)) orelse return;
                self.workspace.symbol_selected = selected;
                if (click_count >= 2) {
                    self.activateSymbolEntry(allocator);
                } else {
                    self.workspace.setStatusText(allocator, self.workspace.symbol_entries.items[self.workspace.symbol_selected]) catch {};
                }
            },
        }
    }

    fn handleBottomPanelClick(self: *@This(), mouse: ziggy.Mouse, layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 })), allocator: std.mem.Allocator) void {
        switch (self.workspace.bottom_panel_mode) {
            .problems => {
                const rect = self.bottomPanelListRect(layout) orelse return;
                const selected = ziggy.Pane.hitTestSelectableList(
                    rect,
                    self.workspace.diagnostics.entries.items.len,
                    ziggy.SelectionModel.windowOffset(self.workspace.problem_selected, self.workspace.diagnostics.display.items.len, widget_ids.bottom_panel_visible_rows, 0),
                    mouse.x,
                    mouse.y,
                ) orelse return;
                self.workspace.problem_selected = selected;
                self.workspace.diagnostics.selected = self.workspace.problem_selected;
                self.activateProblemEntry(allocator);
            },
            .terminal => {
                self.workspace.setStatusText(allocator, "Terminal focused") catch {};
            },
        }
    }

    fn activateExplorerEntry(self: *@This(), allocator: std.mem.Allocator, selected: usize) void {
        if (self.workspace.explorer_entries.items.items.len == 0) return;
        const index = clampIndex(selected, self.workspace.explorer_entries.items.items.len);
        if (self.workspace.explorer_entries.isParentAt(index)) {
            self.activateExplorerParent(allocator);
            return;
        }
        const entry_path = self.workspace.explorer_entries.pathAt(index);
        if (self.workspace.explorer_entries.isDirAt(index)) {
            self.workspace.setExplorerRoot(allocator, entry_path) catch return;
            self.workspace.reloadExplorerEntries(allocator) catch {};
            self.workspace.reloadTerminalLines(allocator) catch {};
            self.workspace.setStatusFmt(allocator, "Explorer {s}", .{entry_path}) catch {};
            return;
        }
        const relative = std.fs.path.relative(allocator, self.workspace.project_root, entry_path) catch return;
        defer allocator.free(relative);
        self.workspace.navigateToPathLine(allocator, self.pane_tree.focused, relative, null, null) catch {
            self.workspace.setStatusText(allocator, "Open failed") catch {};
            return;
        };
        self.workspace.reloadSymbolEntries(allocator) catch {};
        self.workspace.reloadProblemEntries(allocator) catch {};
        self.workspace.reloadVcsEntries(allocator) catch {};
        self.workspace.setStatusText(allocator, self.workspace.buffers.items.items[self.workspace.active_tab].path) catch {};
    }

    fn activateExplorerParent(self: *@This(), allocator: std.mem.Allocator) void {
        const parent_candidate = std.fs.path.dirname(self.workspace.explorer_entries.root_path) orelse self.workspace.explorer_entries.root_path;
        const parent = if (std.fs.path.isAbsolute(parent_candidate))
            parent_candidate
        else
            self.workspace.explorer_entries.root_path;
        self.workspace.setExplorerRoot(allocator, parent) catch return;
        self.workspace.reloadExplorerEntries(allocator) catch {};
        self.workspace.reloadTerminalLines(allocator) catch {};
        self.workspace.setStatusFmt(allocator, "Explorer {s}", .{self.workspace.explorer_entries.root_path}) catch {};
    }

    fn activateSymbolEntry(self: *@This(), allocator: std.mem.Allocator) void {
        if (self.workspace.symbol_entries.items.len == 0) return;
        const entry = self.workspace.symbol_entries.items[self.workspace.symbol_selected];
        const colon = std.mem.indexOfScalar(u8, entry, ':') orelse {
            self.workspace.setStatusText(allocator, entry) catch {};
            return;
        };
        const line = std.fmt.parseInt(usize, std.mem.trim(u8, entry[0..colon], " "), 10) catch return;
        self.workspace.navigateWithinCurrentBuffer(allocator, line -| 1, 0) catch {};
        self.workspace.setStatusText(allocator, entry) catch {};
    }

    fn activateProblemEntry(self: *@This(), allocator: std.mem.Allocator) void {
        if (self.workspace.diagnostics.entries.items.len == 0) return;
        self.workspace.diagnostics.selected = self.workspace.problem_selected;
        if (self.workspace.diagnostics.selectedLine()) |line| self.workspace.navigateWithinCurrentBuffer(allocator, line -| 1, 0) catch {};
        const entry = self.workspace.diagnostics.entries.items[self.workspace.problem_selected].message;
        self.workspace.setStatusText(allocator, entry) catch {};
    }

    fn mainRowHeight(self: *const @This(), layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) u16 {
        return layout.mainRowHeight();
    }

    fn headerTabsRect(self: *const @This(), layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) ?ziggy.Rect {
        if (layout.header_height < 4) return null;
        return .{
            .x = 1,
            .y = layout.header_height - 2,
            .width = layout.center_width + layout.right_width + layout.sidebar_width + @as(u16, if (layout.hasSidebar()) 1 else 0),
            .height = 1,
        };
    }

    fn editorTextRect(self: *const @This(), layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) ?ziggy.Rect {
        const rect = layout.centerRect();
        if (rect.width <= 10 or rect.height <= 4) return null;
        return .{
            .x = rect.x + 6,
            .y = rect.y + 2,
            .width = rect.width -| 8,
            .height = rect.height -| 4,
        };
    }

    fn sidebarListRect(self: *const @This(), layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) ?ziggy.Rect {
        if (!self.workspace.show_sidebar) return null;
        const rect = layout.sidebarRect() orelse return null;
        if (rect.height <= 4) return null;
        return .{
            .x = rect.x + 1,
            .y = rect.y + 2,
            .width = rect.width -| 2,
            .height = @min(@as(u16, @intCast(sidebar_items.len)), rect.height -| 4),
        };
    }

    fn bottomPanelListRect(self: *const @This(), layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) ?ziggy.Rect {
        return layout.bottomRect();
    }

    fn rightPanelListRect(self: *const @This(), layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) ?ziggy.Rect {
        return layout.rightTopRect();
    }

    fn hitTestSidebar(self: *const @This(), mouse: ziggy.Mouse, layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) ?usize {
        const rect = self.sidebarListRect(layout) orelse return null;
        const local = rect.localPoint(mouse.x, mouse.y) orelse return null;
        if (local.y >= sidebar_items.len) return null;
        return @as(usize, local.y);
    }

    fn hitTestHeaderTab(self: *const @This(), mouse: ziggy.Mouse, layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 }))) ?usize {
        const rect = self.headerTabsRect(layout) orelse return null;
        _ = rect.localPoint(mouse.x, mouse.y) orelse return null;

        var x = rect.x;
        for (self.workspace.buffers.items.items, 0..) |buffer, index| {
            if (index > 0) x += 2;
            const width: u16 = @intCast(buffer.title.len + 2);
            if (mouse.x >= x and mouse.x < x + width) return index;
            x += width;
        }
        return null;
    }

    fn rightPanelOffset(self: *const @This(), mode: RightPanelMode) usize {
        return switch (mode) {
            .explorer => ziggy.SelectionModel.windowOffset(self.workspace.explorer_selected, self.workspace.explorer_entries.items.items.len, widget_ids.right_panel_visible_rows, 0),
            .commands => ziggy.SelectionModel.windowOffset(self.workspace.command_selected, command_registry.all.len, widget_ids.right_panel_visible_rows, 0),
            .buffers => ziggy.SelectionModel.windowOffset(self.workspace.buffer_selected, self.workspace.buffers.items.items.len, widget_ids.right_panel_visible_rows, 0),
            .symbols => ziggy.SelectionModel.windowOffset(self.workspace.symbol_selected, self.workspace.symbol_entries.items.len, widget_ids.right_panel_visible_rows, 0),
        };
    }

    fn hitTestRightPanelSelectable(
        self: *const @This(),
        mouse: ziggy.Mouse,
        layout: @TypeOf(self.computeLayout(.{ .width = 1, .height = 1 })),
        item_count: usize,
        offset: usize,
    ) ?usize {
        const rect = self.rightPanelListRect(layout) orelse return null;
        return ziggy.Pane.hitTestSelectableList(rect, item_count, offset, mouse.x, mouse.y);
    }

    fn activeTitle(allocator: std.mem.Allocator, title: []const u8, active: bool) ![]const u8 {
        return if (active)
            std.fmt.allocPrint(allocator, "[Active] {s}", .{title})
        else
            allocator.dupe(u8, title);
    }

    fn themedPane(theme: ziggy.AgentTheme, active: bool) ziggy.AgentTheme {
        if (!active) return theme;
        var copy = theme;
        copy.pane = theme.pane_active;
        copy.selected_alt = theme.selected;
        copy.input_active = theme.input_active;
        return copy;
    }

    fn helpLineCount(self: *const @This()) usize {
        if (self.help_content.len == 0) return 1;
        var count: usize = 1;
        for (self.help_content) |char| {
            if (char == '\n') count += 1;
        }
        return count;
    }

    fn maxHelpScroll(self: *const @This(), viewport_lines: usize) usize {
        return self.helpLineCount() -| viewport_lines;
    }

    fn helpViewportLines(self: *const @This(), screen_height: u16) usize {
        _ = self;
        const modal_height: u16 = @min(screen_height -| 4, @max(screen_height * 2 / 3, 10));
        const content_height: u16 = modal_height -| 4;
        return @max(@as(usize, content_height), 6);
    }

    fn visibleHelpBody(self: *const @This(), allocator: std.mem.Allocator, viewport_lines: usize) ![]const u8 {
        const start_line = self.help_scroll;
        const end_line = start_line + viewport_lines;
        var line_index: usize = 0;
        var start_byte: usize = 0;
        var end_byte: usize = self.help_content.len;

        for (self.help_content, 0..) |char, index| {
            if (line_index == start_line) {
                start_byte = index;
                break;
            }
            if (char == '\n') line_index += 1;
        }

        line_index = start_line;
        for (self.help_content[start_byte..], start_byte..) |char, index| {
            if (line_index >= end_line) {
                end_byte = index;
                break;
            }
            if (char == '\n') line_index += 1;
        }

        return allocator.dupe(u8, std.mem.trim(u8, self.help_content[start_byte..end_byte], "\n"));
    }
};

pub fn run(allocator: std.mem.Allocator) !void {
    const initial =
        \\const std = @import("std");
        \\const ui = @import("ziggy");
        \\
        \\pub fn main() !void {
        \\    std.debug.print("hello from ziged\\n", .{});
        \\    _ = ui.Version.string;
        \\}
    ;

    var model: Model = .{
        .workspace = try WorkspaceState.init(allocator, initial),
        .pane_tree = try ziggy.PaneTree.State.initSingle(allocator, 1),
        .panel_host = .{},
        .palette = try ziggy.PaletteController.State.init(allocator, ""),
        .actions = ziggy.ActionRouter(Scope, Action).init(allocator),
    };
    defer model.workspace.deinit(allocator);
    defer model.pane_tree.deinit();
    defer model.panel_host.deinit(allocator);
    defer model.palette.deinit(allocator);
    defer model.actions.deinit();
    defer if (model.help_content_owned) allocator.free(model.help_content);

    try model.workspace.bootstrapBuffers(allocator, initial);
    try app_actions.bindActions(&model.actions, model.workspace.keymap_namespace);
    var session = try app_session.captureSession(Model, &model, allocator);
    defer session.deinit(allocator);
    try app_session.restoreSavedSession(Model, &model, allocator, &session);
    if (try project_state.load(allocator, model.workspace.project_root)) |saved| {
        defer {
            var owned = saved;
            owned.deinit(allocator);
        }
        try project_state.restoreIntoWorkspace(&model.workspace, allocator, &saved);
        model.rebindActions(allocator);
        try model.workspace.switchToPaneBuffer(allocator, model.pane_tree.focused);
        try model.workspace.reloadExplorerEntries(allocator);
        try model.workspace.reloadSymbolEntries(allocator);
        try model.workspace.reloadProblemEntries(allocator);
        try model.workspace.reloadVcsEntries(allocator);
    }
    try model.workspace.rememberCurrentLocation(allocator);
    defer project_state.save(&model.workspace, allocator) catch {};

    try runtime.runInteractiveProgram(Model, Msg, allocator, &model, .{
        .title = "ziged",
        .tick_interval_ms = 0,
    });
}

test "handleEditorKey updates multiline editor and viewport" {
    var state = try WorkspaceState.init(std.testing.allocator, "one\ntwo");
    defer state.deinit(std.testing.allocator);

    try std.testing.expect(try state.handleEditorKey(std.testing.allocator, .enter, &.{}, 4));
    try std.testing.expectEqual(@as(usize, "one\ntwo\n".len), state.editor.value.len);
    try std.testing.expectEqual(@as(u8, '\n'), state.editor.value[state.editor.value.len - 1]);
    try std.testing.expectEqual(state.editor.value.len, state.editor.cursor);
}

test "restoreSavedSession restores shell state" {
    var model: Model = .{
        .workspace = try WorkspaceState.init(std.testing.allocator, "abc"),
        .pane_tree = try ziggy.PaneTree.State.initSingle(std.testing.allocator, 1),
        .panel_host = .{},
        .palette = try ziggy.PaletteController.State.init(std.testing.allocator, ""),
        .actions = ziggy.ActionRouter(Scope, Action).init(std.testing.allocator),
    };
    defer model.workspace.deinit(std.testing.allocator);
    defer model.pane_tree.deinit();
    defer model.panel_host.deinit(std.testing.allocator);
    defer model.palette.deinit(std.testing.allocator);
    defer model.actions.deinit();

    try model.workspace.bootstrapBuffers(std.testing.allocator, "abc");
    var session = try app_session.captureSession(Model, &model, std.testing.allocator);
    defer session.deinit(std.testing.allocator);

    session.active_tab = @min(@as(usize, 2), model.workspace.buffers.items.items.len - 1);
    session.sidebar_selected = 2;

    try app_session.restoreSavedSession(Model, &model, std.testing.allocator, &session);
    try std.testing.expect(model.workspace.show_sidebar);
    try std.testing.expectEqual(@as(usize, 2), model.workspace.sidebar_selected);
    try std.testing.expect(model.workspace.buffers.items.items.len > 0);
    try std.testing.expectEqualStrings(session.status_text, model.workspace.status_text);
    try std.testing.expect(!model.workspace.history.canGoBack());
}

test "clampIndex handles empty and bounded selections" {
    try std.testing.expectEqual(@as(usize, 0), clampIndex(3, 0));
    try std.testing.expectEqual(@as(usize, 0), clampIndex(3, 1));
    try std.testing.expectEqual(@as(usize, 2), clampIndex(5, 3));
}

test "viewNode renders footer without right-segment clipping" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var model: Model = .{
        .workspace = try WorkspaceState.init(allocator, "abc"),
        .pane_tree = try ziggy.PaneTree.State.initSingle(allocator, 1),
        .panel_host = .{},
        .palette = try ziggy.PaletteController.State.init(allocator, ""),
        .actions = ziggy.ActionRouter(Scope, Action).init(allocator),
    };
    defer model.workspace.deinit(allocator);
    defer model.pane_tree.deinit();
    defer model.panel_host.deinit(allocator);
    defer model.palette.deinit(allocator);
    defer model.actions.deinit();

    try model.workspace.bootstrapBuffers(allocator, "abc");
    try app_actions.bindActions(&model.actions, model.workspace.keymap_namespace);

    var ctx: ziggy.Context = .{
        .allocator = allocator,
        .persistent_allocator = allocator,
        .size = .{ .width = 120, .height = 40 },
    };

    _ = try model.viewNode(&ctx);
}

test "right panel hit testing ignores utility pane and maps visible rows" {
    var model: Model = .{
        .workspace = try WorkspaceState.init(std.testing.allocator, "abc"),
        .pane_tree = try ziggy.PaneTree.State.initSingle(std.testing.allocator, 1),
        .panel_host = .{},
        .palette = try ziggy.PaletteController.State.init(std.testing.allocator, ""),
        .actions = ziggy.ActionRouter(Scope, Action).init(std.testing.allocator),
    };
    defer model.workspace.deinit(std.testing.allocator);
    defer model.pane_tree.deinit();
    defer model.panel_host.deinit(std.testing.allocator);
    defer model.palette.deinit(std.testing.allocator);
    defer model.actions.deinit();

    const layout = model.computeLayout(.{ .width = 120, .height = 40 });
    const list_rect = model.rightPanelListRect(layout).?;

    try std.testing.expectEqual(
        @as(?usize, 0),
        model.hitTestRightPanelSelectable(.{ .x = list_rect.x + 1, .y = list_rect.y + 1, .button = .left, .pressed = true }, layout, model.workspace.explorer_entries.items.items.len, 0),
    );

    const utility_click: ziggy.Mouse = .{
        .x = layout.right_panel_x + 2,
        .y = layout.header_height + model.mainRowHeight(layout) - 2,
        .button = .left,
        .pressed = true,
    };
    try std.testing.expectEqual(@as(?usize, null), model.hitTestRightPanelSelectable(utility_click, layout, model.workspace.explorer_entries.items.items.len, 0));
}

test "sidebar hit testing ignores status area below list" {
    var model: Model = .{
        .workspace = try WorkspaceState.init(std.testing.allocator, "abc"),
        .pane_tree = try ziggy.PaneTree.State.initSingle(std.testing.allocator, 1),
        .panel_host = .{},
        .palette = try ziggy.PaletteController.State.init(std.testing.allocator, ""),
        .actions = ziggy.ActionRouter(Scope, Action).init(std.testing.allocator),
    };
    defer model.workspace.deinit(std.testing.allocator);
    defer model.pane_tree.deinit();
    defer model.panel_host.deinit(std.testing.allocator);
    defer model.palette.deinit(std.testing.allocator);
    defer model.actions.deinit();

    const layout = model.computeLayout(.{ .width = 120, .height = 40 });
    const rect = model.sidebarListRect(layout).?;
    try std.testing.expectEqual(@as(?usize, 0), model.hitTestSidebar(.{ .x = rect.x, .y = rect.y, .button = .left, .pressed = true }, layout));
    try std.testing.expectEqual(@as(?usize, null), model.hitTestSidebar(.{ .x = rect.x, .y = rect.y + rect.height, .button = .left, .pressed = true }, layout));
}

test "workspace location history navigates back after in-buffer jump" {
    var model: Model = .{
        .workspace = try WorkspaceState.init(std.testing.allocator, "one\ntwo\nthree"),
        .pane_tree = try ziggy.PaneTree.State.initSingle(std.testing.allocator, 1),
        .panel_host = .{},
        .palette = try ziggy.PaletteController.State.init(std.testing.allocator, ""),
        .actions = ziggy.ActionRouter(Scope, Action).init(std.testing.allocator),
    };
    defer model.workspace.deinit(std.testing.allocator);
    defer model.pane_tree.deinit();
    defer model.panel_host.deinit(std.testing.allocator);
    defer model.palette.deinit(std.testing.allocator);
    defer model.actions.deinit();

    try model.workspace.bootstrapBuffers(std.testing.allocator, "one\ntwo\nthree");
    try model.workspace.rememberCurrentLocation(std.testing.allocator);
    try model.workspace.navigateWithinCurrentBuffer(std.testing.allocator, 2, 0);
    try std.testing.expect(model.workspace.history.canGoBack());
    try std.testing.expect(try model.workspace.navigateBack(std.testing.allocator, model.pane_tree.focused));
    try std.testing.expectEqual(@as(usize, 0), model.workspace.editor.currentLine());
}

fn tryCurrentCursorSeed(workspace: *const WorkspaceState, allocator: std.mem.Allocator) ![]u8 {
    return std.fmt.allocPrint(allocator, "{d}:{d}", .{
        workspace.editor.currentLine() + 1,
        workspace.editor.currentColumn() + 1,
    });
}

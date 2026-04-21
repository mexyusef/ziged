const std = @import("std");
const ziggy = @import("ziggy");

pub const Scope = enum {
    workspace,
    palette,
    completion,
    mini_mode,
};

pub const Namespace = enum {
    default,
    helix,
    vim,
    emacs,
};

pub const Action = enum {
    quit,
    open_palette,
    close_overlay,
    palette_next,
    palette_previous,
    palette_page_up,
    palette_page_down,
    palette_accept,
    navigate_back,
    navigate_forward,
    open_file_search,
    open_buffer_switcher,
    search_project_text,
    open_symbol_search,
    open_recent_projects,
    open_tasks,
    open_vcs,
    save_document,
    save_all,
    reload_document,
    reload_all,
    close_buffer,
    close_other_buffers,
    open_find,
    open_goto,
    open_replace,
    open_save_as,
    open_project_switch,
    switch_keymap_namespace,
    completion_open,
    completion_accept,
    completion_next,
    completion_previous,
    completion_page_up,
    completion_page_down,
    focus_next_panel,
    focus_previous_panel,
    focus_next_pane,
    focus_previous_pane,
    toggle_sidebar,
    toggle_problems,
    toggle_terminal,
    toggle_explorer,
    open_help,
    toggle_word_wrap,
    cycle_right_panel,
    cycle_bottom_panel,
};

pub fn parseNamespace(raw: []const u8) ?Namespace {
    inline for (@typeInfo(Namespace).@"enum".fields) |field| {
        if (std.mem.eql(u8, raw, field.name)) return @enumFromInt(field.value);
    }
    return null;
}

pub fn nextNamespace(namespace: Namespace) Namespace {
    return switch (namespace) {
        .default => .helix,
        .helix => .vim,
        .vim => .emacs,
        .emacs => .default,
    };
}

pub fn bindActions(actions: *ziggy.ActionRouter(Scope, Action), namespace: Namespace) !void {
    const Binding = ziggy.BindingSet.ScopedBindingSpec(Scope, Action);
    const shared = [_]Binding{
        .{ .key = .ctrl_c, .action = .quit },
        .{ .key = .ctrl_p, .action = .open_palette },
        .{ .key = .escape, .action = .close_overlay },
        .{ .scope = .workspace, .key = .ctrl_b, .action = .open_buffer_switcher },
        .{ .scope = .workspace, .key = .ctrl_f, .action = .search_project_text },
        .{ .scope = .workspace, .key = .ctrl_g, .action = .open_symbol_search },
        .{ .scope = .workspace, .key = .ctrl_l, .action = .navigate_forward },
        .{ .scope = .palette, .key = .down, .action = .palette_next },
        .{ .scope = .palette, .key = .up, .action = .palette_previous },
        .{ .scope = .palette, .key = .page_down, .action = .palette_page_down },
        .{ .scope = .palette, .key = .page_up, .action = .palette_page_up },
        .{ .scope = .palette, .key = .enter, .action = .palette_accept },
        .{ .scope = .mini_mode, .key = .escape, .action = .close_overlay },
        .{ .scope = .mini_mode, .key = .enter, .action = .palette_accept },
        .{ .scope = .mini_mode, .key = .up, .action = .palette_previous },
        .{ .scope = .mini_mode, .key = .down, .action = .palette_next },
        .{ .scope = .mini_mode, .key = .page_up, .action = .palette_page_up },
        .{ .scope = .mini_mode, .key = .page_down, .action = .palette_page_down },
        .{ .scope = .workspace, .key = .ctrl_space, .action = .completion_open },
        .{ .scope = .completion, .key = .tab, .action = .completion_accept },
        .{ .scope = .completion, .key = .enter, .action = .completion_accept },
        .{ .scope = .completion, .key = .down, .action = .completion_next },
        .{ .scope = .completion, .key = .up, .action = .completion_previous },
        .{ .scope = .completion, .key = .page_down, .action = .completion_page_down },
        .{ .scope = .completion, .key = .page_up, .action = .completion_page_up },
        .{ .scope = .workspace, .key = .back_tab, .action = .focus_previous_panel },
        .{ .scope = .workspace, .key = .shift_right, .action = .focus_next_panel },
        .{ .scope = .workspace, .key = .shift_left, .action = .focus_previous_panel },
        .{ .scope = .workspace, .key = .ctrl_n, .action = .focus_next_pane },
        .{ .scope = .workspace, .key = .ctrl_r, .action = .focus_previous_pane },
        .{ .scope = .workspace, .key = .ctrl_d, .action = .cycle_right_panel },
        .{ .scope = .workspace, .key = .ctrl_k, .action = .cycle_bottom_panel },
        .{ .scope = .workspace, .key = .ctrl_h, .action = .open_help },
        .{ .scope = .workspace, .key = .alt_z, .action = .toggle_word_wrap },
        .{ .scope = .workspace, .key = .f8, .action = .toggle_sidebar },
        .{ .scope = .workspace, .key = .f9, .action = .toggle_explorer },
        .{ .scope = .workspace, .key = .f10, .action = .toggle_problems },
    };
    try ziggy.BindingSet.bindRouter(Scope, Action, actions, &shared);

    switch (namespace) {
        .default => try ziggy.BindingSet.bindRouter(Scope, Action, actions, &[_]Binding{
            .{ .scope = .workspace, .key = .ctrl_o, .action = .open_file_search },
            .{ .scope = .workspace, .key = .ctrl_s, .action = .save_document },
            .{ .scope = .workspace, .key = .ctrl_w, .action = .close_buffer },
            .{ .scope = .workspace, .key = .ctrl_t, .action = .open_tasks },
            .{ .scope = .workspace, .key = .ctrl_v, .action = .open_vcs },
            .{ .scope = .workspace, .key = .ctrl_u, .action = .open_find },
            .{ .scope = .workspace, .key = .ctrl_j, .action = .open_goto },
            .{ .scope = .workspace, .key = .ctrl_y, .action = .open_replace },
            .{ .scope = .workspace, .key = .ctrl_q, .action = .open_project_switch },
            .{ .scope = .workspace, .key = .ctrl_x, .action = .open_save_as },
            .{ .scope = .workspace, .key = .ctrl_e, .action = .switch_keymap_namespace },
        }),
        .helix => try ziggy.BindingSet.bindRouter(Scope, Action, actions, &[_]Binding{
            .{ .scope = .workspace, .key = .ctrl_o, .action = .open_file_search },
            .{ .scope = .workspace, .key = .ctrl_s, .action = .save_document },
            .{ .scope = .workspace, .key = .ctrl_t, .action = .open_tasks },
            .{ .scope = .workspace, .key = .ctrl_v, .action = .open_vcs },
            .{ .scope = .workspace, .key = .ctrl_f, .action = .open_find },
            .{ .scope = .workspace, .key = .ctrl_g, .action = .open_goto },
            .{ .scope = .workspace, .key = .ctrl_r, .action = .open_replace },
            .{ .scope = .workspace, .key = .ctrl_q, .action = .open_project_switch },
            .{ .scope = .workspace, .key = .ctrl_w, .action = .close_buffer },
            .{ .scope = .workspace, .key = .ctrl_e, .action = .switch_keymap_namespace },
        }),
        .vim => try ziggy.BindingSet.bindRouter(Scope, Action, actions, &[_]Binding{
            .{ .scope = .workspace, .key = .ctrl_o, .action = .open_file_search },
            .{ .scope = .workspace, .key = .ctrl_s, .action = .save_document },
            .{ .scope = .workspace, .key = .ctrl_w, .action = .close_buffer },
            .{ .scope = .workspace, .key = .ctrl_t, .action = .open_tasks },
            .{ .scope = .workspace, .key = .ctrl_v, .action = .open_vcs },
            .{ .scope = .workspace, .key = .ctrl_u, .action = .open_find },
            .{ .scope = .workspace, .key = .ctrl_l, .action = .open_goto },
            .{ .scope = .workspace, .key = .ctrl_r, .action = .open_replace },
            .{ .scope = .workspace, .key = .ctrl_q, .action = .open_project_switch },
            .{ .scope = .workspace, .key = .ctrl_x, .action = .open_save_as },
            .{ .scope = .workspace, .key = .ctrl_e, .action = .switch_keymap_namespace },
        }),
        .emacs => try ziggy.BindingSet.bindRouter(Scope, Action, actions, &[_]Binding{
            .{ .scope = .workspace, .key = .ctrl_o, .action = .open_file_search },
            .{ .scope = .workspace, .key = .ctrl_s, .action = .open_find },
            .{ .scope = .workspace, .key = .ctrl_g, .action = .open_goto },
            .{ .scope = .workspace, .key = .ctrl_y, .action = .open_replace },
            .{ .scope = .workspace, .key = .ctrl_x, .action = .open_save_as },
            .{ .scope = .workspace, .key = .ctrl_q, .action = .open_project_switch },
            .{ .scope = .workspace, .key = .ctrl_t, .action = .open_tasks },
            .{ .scope = .workspace, .key = .ctrl_v, .action = .open_vcs },
            .{ .scope = .workspace, .key = .ctrl_w, .action = .save_document },
            .{ .scope = .workspace, .key = .ctrl_e, .action = .switch_keymap_namespace },
        }),
    }
}

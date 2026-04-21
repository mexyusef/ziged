const std = @import("std");
const ziggy = @import("ziggy");

pub const AppTitle = "ziged";
pub const AppSubtitle = "";

pub const Name = enum {
    agent,
    solar,
    ember,
};

pub fn themeNames() []const []const u8 {
    return &.{
        "agent",
        "solar",
        "ember",
    };
}

pub fn parseName(raw: []const u8) ?Name {
    inline for (@typeInfo(Name).@"enum".fields) |field| {
        if (std.mem.eql(u8, raw, field.name)) return @enumFromInt(field.value);
    }
    return null;
}

pub fn agentTheme(name: Name) ziggy.AgentTheme {
    return switch (name) {
        .agent => .{
            .pane = .{ .fg = .{ .ansi = 250 } },
            .pane_active = .{ .fg = .{ .ansi = 15 }, .bg = .{ .ansi = 24 }, .bold = true },
            .selected = .{ .fg = .{ .ansi = 15 }, .bg = .{ .ansi = 24 }, .bold = true },
            .selected_alt = .{ .fg = .{ .ansi = 81 }, .bold = true },
            .input = .{ .fg = .{ .ansi = 15 }, .bg = .{ .ansi = 17 } },
            .input_active = .{ .fg = .{ .ansi = 15 }, .bg = .{ .ansi = 24 }, .bold = true },
            .status_idle = .{ .fg = .{ .ansi = 245 } },
            .status_running = .{ .fg = .{ .ansi = 81 }, .bold = true },
            .status_error = .{ .fg = .{ .ansi = 203 }, .bold = true },
        },
        .solar => .{
            .pane = .{ .fg = .{ .ansi = 11 } },
            .pane_active = .{ .fg = .{ .ansi = 15 }, .bold = true },
            .selected = .{ .fg = .{ .ansi = 0 }, .bg = .{ .ansi = 11 }, .bold = true },
            .selected_alt = .{ .fg = .{ .ansi = 14 }, .bold = true },
            .input = .{ .fg = .{ .ansi = 15 }, .bg = .{ .ansi = 4 } },
            .input_active = .{ .fg = .{ .ansi = 0 }, .bg = .{ .ansi = 14 } },
            .status_idle = .{ .fg = .{ .ansi = 14 } },
            .status_running = .{ .fg = .{ .ansi = 11 }, .bold = true },
            .status_error = .{ .fg = .{ .ansi = 1 }, .bold = true },
        },
        .ember => .{
            .pane = .{ .fg = .{ .ansi = 209 } },
            .pane_active = .{ .fg = .{ .ansi = 15 }, .bold = true },
            .selected = .{ .fg = .{ .ansi = 15 }, .bg = .{ .ansi = 88 }, .bold = true },
            .selected_alt = .{ .fg = .{ .ansi = 203 }, .bold = true },
            .input = .{ .fg = .{ .ansi = 15 }, .bg = .{ .ansi = 52 } },
            .input_active = .{ .fg = .{ .ansi = 15 }, .bg = .{ .ansi = 88 } },
            .status_idle = .{ .fg = .{ .ansi = 209 } },
            .status_running = .{ .fg = .{ .ansi = 214 }, .bold = true },
            .status_error = .{ .fg = .{ .ansi = 196 }, .bold = true },
        },
    };
}

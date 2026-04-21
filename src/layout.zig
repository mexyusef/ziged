const ziggy = @import("ziggy");

pub const Layout = ziggy.DockLayout.Layout;

pub fn compute(show_sidebar: bool, show_problems: bool, show_terminal: bool, size: ziggy.Size) Layout {
    return computeWithPanels(show_sidebar, true, show_problems, show_terminal, size);
}

pub fn computeWithPanels(show_sidebar: bool, show_right: bool, show_problems: bool, show_terminal: bool, size: ziggy.Size) Layout {
    return ziggy.DockLayout.computeWithPanels(show_sidebar, show_right, show_problems or show_terminal, size);
}

# ziged

`ziged` is a terminal-first code editor written in Zig and built on top of [`ziggy`](https://github.com/mexyusef/ziggy).

It focuses on a structured multi-panel workspace, keyboard-driven navigation, mouse support, persistent project state, and a small but practical editing workflow for real Zig projects.

Repository: <https://github.com/mexyusef/ziged>

![ziged screenshot](docs/screenshot.png)

## Highlights

- Multi-panel workspace with editor, explorer, buffers, symbols, and problems
- Keyboard and mouse navigation across panels
- File tabs with close actions and dirty-state markers
- Persistent project state and session restore
- Built-in command palette and mini modes
- Editor word wrap toggle with `Alt+Z`
- Markdown-backed in-app help with `Ctrl+H`

## Keybindings

- `Ctrl+P`: command palette
- `Ctrl+S`: save current file
- `Ctrl+W`: close current file
- `Ctrl+H`: open help
- `Alt+Z`: toggle editor word wrap
- `F8`: toggle workspace panel
- `F9`: toggle explorer panel
- `F10`: toggle problems panel
- `Shift+Tab`: move backward between major panels
- `Shift+Left` / `Shift+Right`: move shell focus between panels

## Build

```powershell
zig build
```

## Run

```powershell
zig build run
```

## Test

```powershell
zig build test
```

## Project Layout

- `src/`: application code
- `docs/help.md`: editable in-app help content
- `docs/screenshot.png`: repository screenshot used in this README

## License

MIT License

Copyright (c) 2026 Yusef Ulum

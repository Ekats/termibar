# Termibar

![Termibar](assets/screenshot0.png)

KDE Plasma 6 plasmoid that pins TUI applications to your panel. Close the popup, the process keeps running. Reopen it, you're right where you left off.

## Features

- Multiple terminal tabs in a single widget
- Per-tab commands and working directory — run spotify_player, htop, or any TUI
- Processes survive popup close/open cycles
- Per-tab autostart with panel (the process starts without opening the popup, or optionally waits until the popup is first opened, e.g. for `sudo` prompts); optionally keep a shell open after the command exits so its output stays visible
- Optional transparent popup (settings → "Transparent popup"): the desktop shows through the terminal. Needs a Konsole profile whose color scheme has opacity below 100%; the desktop behind is blurred only if that color scheme has Blur enabled, as in Konsole. It hides an internal Plasma popup element, so if a Plasma update changes that, it falls back to an opaque popup
- The terminal is framed like a normal window: the gap to the popup edge follows the KWin window border size (System Settings → Window Decorations → Border size), live. The frame is drawn by the widget itself (rounded top corners, the terminal's background colour, so the terminal's square corners stay inside it), opaque, or at the terminal's opacity with a transparent popup; it replaces Plasma's popup frame, which is hidden for it
- Pin shortcut (default Ctrl+Alt+P, configurable in settings): typed in a terminal, it keeps the popup open when it loses focus; the frame outline turns the highlight colour while pinned. Press it again to unpin
- Native KDE icon picker in settings
- Live config updates without restart

## Dependencies

### Runtime

- KDE Plasma 6 (>= 6.0)
- Qt 6 (>= 6.8)
- Konsole KPart (`konsole-kpart` on Debian, `konsole-part` on Fedora, `konsole` on Arch)

### Build

```bash
# Debian/Ubuntu/KDE Neon
sudo apt install cmake qt6-base-dev qt6-declarative-dev extra-cmake-modules libkf6parts-dev libkf6config-dev libkf6coreaddons-dev libkf6windowsystem-dev

# Arch
sudo pacman -S cmake qt6-base qt6-declarative extra-cmake-modules kparts kconfig kcoreaddons kwindowsystem

# Fedora
sudo dnf install gcc-c++ cmake qt6-qtbase-devel qt6-qtdeclarative-devel extra-cmake-modules kf6-kparts-devel kf6-kconfig-devel kf6-kcoreaddons-devel kf6-kwindowsystem-devel
```

## Install

```bash
git clone https://github.com/ekats/termibar.git
cd termibar
./install.sh
```

The install script builds the C++ plugin, installs it to the system Qt QML path (requires sudo), installs the plasmoid, and restarts plasmashell.

After install, right-click your panel → Add Widgets → search "Termibar".

## Update

```bash
./install.sh
```

Same script handles updates.

## Known Limitations

- Terminal cursor renders hollow (Wayland focus model mismatch — typing works fine)
- Konsole KPart inherits Konsole's profiles and color schemes — font and colors are configured in Konsole, not here
- The popup opens at the size set in settings, so dragging its edge works but is not remembered (Plasma's saved popup size is overridden on every open)

## License

AGPL-3.0

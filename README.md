<div align="center">

# 🍎 MacShell

### macOS-Style Menu Bar, Magnifying Dock & Launchpad for Windows 10 / 11

**Zero Install · No Admin Required · Pure PowerShell + WPF · No Electron Bloat**

[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D6?style=for-the-badge&logo=windows)](https://github.com/amarkaleka49-star/MacShell)
[![Built With](https://img.shields.io/badge/Built%20With-PowerShell%20%2B%20WPF-5391FE?style=for-the-badge&logo=powershell)](https://github.com/amarkaleka49-star/MacShell)
[![License: MIT](https://img.shields.io/badge/License-MIT-22C55E?style=for-the-badge)](LICENSE)
[![Release](https://img.shields.io/github/v/release/amarkaleka49-star/MacShell?style=for-the-badge&color=F59E0B)](https://github.com/amarkaleka49-star/MacShell/releases)

*Give Windows the clean look and fluid feel of macOS — in a single lightweight script with zero background bloat.*

</div>

---

## ✨ Features

| Feature | What It Does |
| :--- | :--- |
| **Top Menu Bar** | Auto-hiding translucent macOS-style bar with active app info, live clock & calendar popup, and color-coded battery indicator. |
| **Built-in Wi-Fi & Bluetooth Panel** | Single-click to toggle Wi-Fi or Bluetooth, or double-click to open an instant glass options panel (even join Wi-Fi networks without opening Windows Settings!). |
| **Magnifying Glass Dock** | Smooth edge-triggered Dock with configurable icon size, magnification scale, glass tint & opacity, and hold-to-drag icon reordering. |
| **Full-Screen Launchpad** | Instant app drawer (`Ctrl + Alt + L`) — drag any app straight out of Launchpad onto the Dock and watch the gap animate open to pin it. |
| **Zero Install & Zero Bloat** | Runs directly on Windows' built-in PowerShell 5.1 + WPF. No Electron, no Node.js, no admin rights, and no permanent system file changes. |
| **Optional `.exe` Compiler** | Includes `Build-Exe.ps1` to package `MacShell.ps1` into a standalone `MacShell.exe` with the free `ps2exe` module. |
| **100% Taskbar-Safe** | Saves your original Windows taskbar state before hiding it and automatically restores it on Quit, Stop, Crash recovery, or Uninstall. |

---

## 🚀 Quick Start (10 Seconds)

1. Download the latest **`MacShell-v1.0.0.zip`** from [**Releases**](https://github.com/amarkaleka49-star/MacShell/releases) (or clone this repo) and unzip it anywhere.
2. Double-click **`MacShell.vbs`** to launch cleanly with no console window.
3. Move your mouse to the **top edge** for the Menu Bar, or the **bottom edge** for the Dock!

> **Optional — Build a standalone `.exe`:**
> ```powershell
> powershell -ExecutionPolicy Bypass -File .\Build-Exe.ps1
> ```

---

## ⌨️ Controls & Shortcuts

| Action | How |
| :--- | :--- |
| **Show Menu Bar** | Move cursor to the top screen edge |
| **Show Dock** | Move cursor to the bottom screen edge |
| **Open Launchpad** | `Ctrl + Alt + L` (or click Launchpad in the tray / Dock) |
| **Pin app from Launchpad** | Drag any app out of Launchpad onto the Dock and release |
| **Reorder Dock icons** | Press and hold a Dock icon, then drag left or right |
| **Wi-Fi / Bluetooth** | Click to toggle · Double-click to open the built-in panel |
| **Settings / Startup / Quit** | Right-click the MacShell system tray icon |
| **Emergency Quit & Restore Taskbar** | `Ctrl + Alt + Shift + Q` |

---

## 🛡️ Taskbar Safety

MacShell **never permanently modifies** Windows system files. Before hiding the native taskbar, it snapshots your original taskbar state to `%APPDATA%\MacShell\taskbar.state` and automatically restores it whenever you:
- Quit from the tray menu
- Press `Ctrl + Alt + Shift + Q`
- Run `Restore-Taskbar.cmd` or `Uninstall.cmd`
- Restart MacShell after an unexpected crash

---

## ⚙️ Configuration

Open **Settings** from the tray icon or edit `%APPDATA%\MacShell\config.json` directly:
- `AutoHideBar`, `AutoHideDock`, `HideTaskbar`
- `RevealDelayMs` (`75`), `HideDelayMs`, `AnimSpeed`
- `DockIconSize`, `DockMaxScale`, `GlassMode`, `DockTint`, `DockTintAlpha`
- `DockHoldMs`, `DoubleClickMs`, `Pins`

---

## 📁 Project Files

```text
MacShell/
├── MacShell.ps1          # Core application (PowerShell 5.1 + WPF + Win32 P/Invoke)
├── MacShell.vbs          # Silent double-click launcher (no terminal window)
├── Build-Exe.ps1         # Optional standalone .exe builder (uses ps2exe)
├── Restore-Taskbar.cmd   # Instant one-click Windows taskbar recovery
└── Uninstall.cmd         # Stops MacShell, restores taskbar & removes startup/settings
```

---

## 📄 License

Released under the [MIT License](LICENSE).

<div align="center">

**If MacShell made your Windows desktop cleaner, drop a ⭐ star to support the project!**

</div>

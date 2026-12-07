# Mac Desktop Namer & Switcher

Name your macOS desktops (Spaces) and switch between them from the menu bar.
No network, no download, no dependency: the app is built locally from a single Swift file you can read in a few minutes.

> The interface follows your system language: French or English. The app itself is called **Bureaux** ("desktops" in French).

![Menu bar menu and quick switcher, French interface (illustration)](docs/preview.svg)

## Features

- **Current desktop name in the menu bar**, updated as you switch.
- **Name overlay** shown briefly in the middle of the screen when you change desktop.
- **Quick switcher** (`⌃⌥B`): type a few letters or a number, press Enter, you're there.
- **Previous desktop** (`⌃⌥P`), **rename current desktop** (`⌃⌥R`, or `⌘R` in the switcher).
- **Menu**: jump to any desktop, rename any desktop, open at login.
- Works with multiple displays; full-screen apps are skipped.

## Install

Requires macOS 13 or later and Apple's Command Line Tools (the script offers to install them).

```bash
git clone https://github.com/charlesduvert/mac-desktop-namer.git
cd mac-desktop-namer
./install.sh
```

The app is installed in `~/Applications/Bureaux.app` and launched right away.

On first launch, macOS asks for **Accessibility** permission (System Settings → Privacy & Security → Accessibility). It is needed to send the desktop-switching keyboard shortcuts. Every rebuild resets this permission, so macOS will ask again.

Switching uses the system shortcuts *Switch to Desktop 1…16* (Mission Control), temporarily enabled if they are off. If one is unavailable, the app falls back to `⌃←` / `⌃→`, on the same display only.

## Uninstall

```bash
./install.sh --uninstall
```

Removes the app, its saved names and its Accessibility permission.

## How it works & limitations

macOS has no public API for Spaces. The app reads the desktop list through **private SkyLight functions** (`CopyManagedDisplaySpaces`, …) and switches desktops by simulating the system keyboard shortcuts. Consequences:

- It may break with a future macOS update. Tested on macOS 26.2.
- It can't be distributed on the Mac App Store, and no prebuilt binary is provided: building locally avoids Gatekeeper/notarization issues and lets you check exactly what runs.
- Names are tied to each desktop's internal identifier: if you delete a desktop and create a new one, it gets a default name again.

## License

[MIT](LICENSE)

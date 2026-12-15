# ScreenSmith

**ScreenSmith is a free, open-source macOS menu bar app for changing the screen resolution, refresh rate and rotation of every connected display, including HiDPI (Retina) scaled modes that System Settings hides.** It's a lightweight display manager and resolution switcher for MacBooks, external monitors and multi-monitor setups, on Apple silicon and Intel Macs.

▶️ [Watch the ScreenSmith demo on YouTube](https://youtu.be/ZIteqB0Rkoo)

![ScreenSmith's menu, showing three displays with their resolutions and a display's resolution and rotation options, next to the Settings window with a display's nickname, icon, current mode, rotation and details](Images/screenshot.png)

## Features

- **Every resolution, one click away:** switch any display between all of its Retina (HiDPI) and standard resolutions and refresh rates from the menu bar.
- **Native resolution, clearly marked:** see each panel's true native resolution and which modes are pixel-perfect (1:1 or Retina 2×).
- **MacBook Pro notch support:** on notched MacBooks, modes are split into full-panel (around the notch) and below-notch resolutions.
- **Display rotation:** rotate any display to 90°, 180° or 270° from its Settings page.
- **Presets:** save the resolution and rotation of all your monitors and restore the whole setup in one click, for example when docking a laptop.
- **Window snapping:** draw your own tiles on a picture of each display, then hold Shift while dragging a window and drop it on a tile. Set exact sizes and the gap between windows, and keep several named layouts per display to switch between from the menu.
- **Main display switching:** move the menu bar to any monitor without dragging it in System Settings.
- **Refresh rate filter:** hide modes below a refresh rate you choose, such as 60Hz or 120Hz.
- **Display details:** model, native resolution, size, max refresh rate, HDR support and serial number for each screen.
- **Nicknames and icons:** rename displays and give each one an emoji so they're easy to tell apart.

## Download

Get the latest **ScreenSmith-*.dmg** from the [Releases page](https://github.com/wesvasher/ScreenSmith/releases/latest). Requires macOS 26.1 or later, on Apple silicon or Intel.

## Install

1. Open the DMG and drag **ScreenSmith** into **Applications**.
2. Open ScreenSmith. macOS will say it can't verify the app, because ScreenSmith is a free utility that isn't notarized by Apple.
3. Go to **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to ScreenSmith.

ScreenSmith lives in the menu bar (the display icon) and has no Dock icon.

### Window snapping permission

Snapping resizes other apps' windows, so macOS asks you to allow ScreenSmith in **System Settings › Privacy & Security › Accessibility** when you save your first tiles. Everything else works without it. If snapping stops after an update, remove ScreenSmith from that list with the **–** button, then add it again.

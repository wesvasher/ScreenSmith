# ScreenSmith

macOS menu bar app (no Dock icon, `LSUIElement`) for switching display resolutions and rotation, with presets, Shift-drag window snapping and a Settings window. Started with Gemini; continued with Claude Code.

## Files

- `ScreenSmithApp.swift`: the `MenuBarExtra` menu and the Settings `Window` (suppressed at launch).
- `SettingsView.swift`: Settings sidebar and pages (general, presets, one per display), plus shared `ModePicker` / `RotationPicker`.
- `DisplayManager.swift`: CoreGraphics wrapper; displays, modes, names, icons, main display.
- `DisplayInfo.swift`: Details rows, native resolution, notch detection, emoji icons, refresh cutoff.
- `Presets.swift`: preset model, storage, capture and apply.
- `Rotation.swift`: rotation through the private MonitorPanel framework.
- `SnapTiles.swift`: snap tile model, no-overlap rules, storage.
- `SnapTileEditor.swift`: the Window Snapping section of a display's page: layouts, and the editor where tiles are drawn.
- `SnapLayoutPreview.swift`: the small layout pictures in the menu.
- `WindowSnapper.swift`: watches for Shift-drags, shows the tiles on screen, resizes the dropped window.
- `SandboxMigration.swift`: one-time import of settings from the old sandbox container.

No test target.

## Workflow

- `scripts/dev-run.sh` builds a signed Debug copy into `build/` and relaunches it when sources changed (`--force` always rebuilds). A Stop hook in `.claude/settings.json` runs it after every turn, and build errors are reported back. Don't launch the app another way.
- Release: bump `MARKETING_VERSION` by .01 (1.01, 1.02 … 1.10) and `CURRENT_PROJECT_VERSION` by 1, commit and push, then run `scripts/make-dmg.sh --publish`. It builds a universal, ad-hoc-signed (not notarized) DMG and creates the GitHub release.
- The user commits straight to `main` (solo project). Commit and push only when asked.

## Project settings

- macOS 26.1 deployment target; App Sandbox off since window snapping (Accessibility doesn't work in a sandbox). 1.02 and earlier were sandboxed.
- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`: use closures, not initializer references like `.map(DisplayMode.init)`.
- Member import visibility is on: each file imports what it uses (e.g. `Combine` for `ObservableObject`).
- File-system-synchronized groups: adding a file under `ScreenSmith/` needs no project edit.
- Settings live in `~/Library/Preferences/vasher.ScreenSmith.plist`. Read that file with `plutil -p`; `defaults read` may show the old sandbox container's copy instead.

## Non-obvious decisions

- **Displays are identified by hardware key** (`vendor-model-serial`), not `CGDirectDisplayID`, which changes across reboots. Names, icons and presets all use it.
- **Native resolution** comes from `kDisplayModeNativeFlag`, not the largest mode. macOS lists supersampled modes bigger than the panel.
- **Notch detection:** a built-in panel taller than 16:10 that also offers 16:10 modes. A looser rule misfired on a 2020 16" MacBook Pro.
- **Rotation** has no public setter. It uses `MPDisplay.setOrientation:` from MonitorPanel, which works in the sandbox. Rotation support is cached when displays change, because creating `MPDisplayMgr` while the menu is built is expensive.
- **Resolution changes are saved `.permanently`** in a configuration transaction. `CGDisplaySetDisplayMode` reverts when the app quits.
- **Main display** = the display at the global origin. `makeMainDisplay` shifts all displays in one configuration transaction, like System Settings.
- **The custom emoji field** must be a real, full-size text field: the system emoji picker types into the focused field, and a 1×1 hidden field didn't work. It's kept at 0.02 opacity with the emoji drawn on top, so its cursor never shows.
- **Edits:** on the Settings display and preset pages, edits are drafts until Apply Changes. Resolution, rotation and main-display changes on a display's page apply immediately.
- **Snap tiles** are whole units on a 9600×9600 grid (dragging uses 48 larger steps; the width and height fields reach every point) over the display's usable area (no menu bar or Dock), so "touching but not overlapping" is exact and layouts survive resolution changes. Portrait has its own layout.
- **Layouts:** each display (and orientation) has named layouts; the menu picks the active one, which replaced the menu's rotation options (rotation is still on the Settings page). Apply Changes saves the layouts but never the active choice, so it can't undo a pick made from the menu. 1.03's single layout is read from `ScreenSmithSnapLayouts` and left there.
- **Tiles that share an edge resize together**, like a divider, from both the size fields and the mouse; Option-dragging an edge resizes one tile alone.
- **Window drags** are detected by the window moving without changing size, not by finding its title bar, which varies by app.
- **The event tap** is listen-only and runs only while there are tiles and Accessibility is allowed. Accessibility is tied to the code signature, so ad-hoc release builds will probably need it granted again after each update.
- **Menu icons:** SwiftUI menus show `Label` icons only with `.labelStyle(.titleAndIcon)`, and only on the left. Right-aligning them would mean an AppKit rewrite, which was declined. Bold text in menu titles is stripped too.
- **Icons:** the HiDPI/standard markers are template SVGs in `Assets.xcassets` (`density.curve.*` in use; `ring` and `circle` pairs kept). The app icon is `ScreenSmith.icon`; edit it in Icon Composer.

## Known gaps

- If the menu ever opens with a gap below the menu bar in every third-party app, that's stale macOS state, not ScreenSmith. A restart fixes it.

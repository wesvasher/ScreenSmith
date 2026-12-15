import AppKit
import ApplicationServices
import Combine
import SwiftUI

/// Display rectangles in global display coordinates: origin at the main display's top left, y pointing down.
/// Mouse events, the window list and Accessibility all use these; only `NSScreen` and `NSWindow` don't.
enum DisplayArea {
    static func bounds(of displayID: CGDirectDisplayID) -> CGRect { CGDisplayBounds(displayID) }

    /// The part windows can use: below the menu bar and clear of the Dock.
    static func usable(on displayID: CGDirectDisplayID) -> CGRect {
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }
        return screen.map { flipped($0.visibleFrame) } ?? bounds(of: displayID)
    }

    /// Converts between AppKit's coordinates (y up from the main display's bottom) and display coordinates.
    static func flipped(_ rect: CGRect) -> CGRect {
        let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
        return CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func display(at point: CGPoint) -> CGDirectDisplayID? {
        var displayID = CGDirectDisplayID()
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &displayID, &count) == .success, count > 0 else { return nil }
        return displayID
    }
}

/// Snaps a window into a tile when it's dragged with Shift held and dropped there. Watches the mouse with a
/// listen-only event tap, which runs only while there are saved tiles and Accessibility is allowed.
final class WindowSnapper: ObservableObject {
    static let shared = WindowSnapper()

    @Published private(set) var isTrusted = AXIsProcessTrusted()

    /// The window under the pointer when the mouse button went down.
    private struct DraggedWindow {
        let id: CGWindowID
        let processID: pid_t
        let startFrame: CGRect
        /// Set once the window has moved without changing size, which tells a window drag from a resize,
        /// a text selection or any other drag, wherever in the window it started.
        var isMoving = false
    }

    private struct Target {
        let displayID: CGDirectDisplayID
        let layout: SnapLayout
        let tile: SnapTile?
    }

    private var eventTap: CFMachPort?
    private var eventSource: CFRunLoopSource?
    private var permissionTimer: Timer?
    private var layoutObserver: AnyCancellable?
    private var dragged: DraggedWindow?
    private let overlay = SnapOverlay()

    private init() {}

    func start() {
        guard layoutObserver == nil else { return }
        // @Published sends before the value changes, so wait a turn before reading it.
        layoutObserver = SnapLayoutStore.shared.$displays
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.update() }
    }

    /// Shows macOS's permission request, which links to System Settings. macOS doesn't always show it again
    /// after the first time, so the Allow button opens the settings page as well.
    func requestPermission(openingSettings: Bool) {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard !AXIsProcessTrustedWithOptions(options) else { return update() }
        if openingSettings,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        waitForPermission()
    }

    /// Starts or stops watching the mouse to match the saved tiles and the permission.
    private func update() {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted { isTrusted = trusted }
        guard SnapLayoutStore.shared.hasTiles else {
            permissionTimer?.invalidate()
            permissionTimer = nil
            return stopWatching()
        }
        if trusted {
            startWatching()
        } else {
            stopWatching()
            waitForPermission()
        }
    }

    /// macOS doesn't announce when the permission is granted, so check until it is.
    private func waitForPermission() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard AXIsProcessTrusted() else { return }
                let snapper = WindowSnapper.shared
                snapper.permissionTimer?.invalidate()
                snapper.permissionTimer = nil
                snapper.update()
            }
        }
    }

    // MARK: Mouse events

    private func startWatching() {
        guard eventTap == nil else { return }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: snapEventCallback, userInfo: nil),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        else {
            NSLog("ScreenSmith couldn't watch for window drags")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        eventTap = tap
        eventSource = source
    }

    private func stopWatching() {
        endDrag()
        if let eventSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), eventSource, .commonModes) }
        if let eventTap { CFMachPortInvalidate(eventTap) }
        eventSource = nil
        eventTap = nil
    }

    fileprivate func handle(_ type: CGEventType, at point: CGPoint, shift: Bool) {
        switch type {
        case .leftMouseDown:
            endDrag()
            dragged = Self.window(at: point)
        case .leftMouseDragged, .flagsChanged:
            followDrag(at: point, shift: shift)
        case .leftMouseUp:
            followDrag(at: point, shift: shift)
            if shift, let dragged, dragged.isMoving, let target = target(at: point), let tile = target.tile {
                let frame = tile.frame(in: DisplayArea.usable(on: target.displayID), gap: target.layout.gap)
                // Let the drag finish first, or the window's own app may put it back where it was dropped.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    Self.setFrame(frame, of: dragged)
                }
            }
            endDrag()
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            endDrag()
            if AXIsProcessTrusted(), let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            } else {
                update()
            }
        default:
            break
        }
    }

    private func followDrag(at point: CGPoint, shift: Bool) {
        guard dragged != nil else { return }
        guard shift else { return overlay.hide() }
        if dragged?.isMoving == false, let window = dragged, let frame = Self.frame(of: window.id) {
            dragged?.isMoving = frame.origin != window.startFrame.origin && frame.size == window.startFrame.size
        }
        guard dragged?.isMoving == true, let target = target(at: point) else { return overlay.hide() }
        overlay.show(target.layout, highlighting: target.tile?.id, on: target.displayID)
    }

    private func endDrag() {
        dragged = nil
        overlay.hide()
    }

    private func target(at point: CGPoint) -> Target? {
        guard let displayID = DisplayArea.display(at: point) else { return nil }
        guard let layout = SnapLayoutStore.shared.activeLayout(forKey: SnapLayoutStore.key(for: displayID)),
              !layout.tiles.isEmpty else { return nil }
        let usable = DisplayArea.usable(on: displayID)
        return Target(displayID: displayID, layout: layout,
                      tile: layout.tiles.first { $0.frame(in: usable).contains(point) })
    }

    // MARK: Windows

    private static func window(at point: CGPoint) -> DraggedWindow? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        // Front to back. Only ordinary windows are at layer 0, not menus, the Dock or the menu bar.
        for info in windows where info[kCGWindowLayer as String] as? Int == 0 {
            guard (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let frame = frame(from: info), frame.contains(point),
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let processID = info[kCGWindowOwnerPID as String] as? pid_t
            else { continue }
            return DraggedWindow(id: id, processID: processID, startFrame: frame)
        }
        return nil
    }

    private static func frame(of id: CGWindowID) -> CGRect? {
        (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first.flatMap { frame(from: $0) }
    }

    private static func frame(from info: [String: Any]) -> CGRect? {
        guard let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    private static func setFrame(_ frame: CGRect, of window: DraggedWindow) {
        // Accessibility is for other apps; ScreenSmith's own Settings window can be set directly.
        if window.processID == getpid() {
            NSApp.window(withWindowNumber: Int(window.id))?.setFrame(DisplayArea.flipped(frame), display: true)
            return
        }

        let app = AXUIElementCreateApplication(window.processID)
        // Don't hang for long if the app isn't responding.
        AXUIElementSetMessagingTimeout(app, 1)
        guard let element = accessibilityWindow(of: app, matching: window) else { return }

        // Set for assistive apps in some browsers, where it animates window changes and breaks the result.
        let enhanced = "AXEnhancedUserInterface" as CFString
        let wasEnhanced = attribute(enhanced, of: app) as? Bool == true
        if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanFalse) }

        // Size, position, size: macOS limits a window's size to the display it's on, so the first attempt
        // may be cut short until the window has moved.
        set(frame.size, on: element)
        set(frame.origin, on: element)
        set(frame.size, on: element)

        if wasEnhanced { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanTrue) }
    }

    /// Accessibility doesn't expose window IDs, so find the window by where it was dropped.
    private static func accessibilityWindow(of app: AXUIElement, matching window: DraggedWindow) -> AXUIElement? {
        guard let dropped = frame(of: window.id),
              let windows = attribute(kAXWindowsAttribute as CFString, of: app) as? [AXUIElement]
        else { return nil }
        return windows.first { element in
            guard let position = point(of: element), let size = size(of: element) else { return false }
            return abs(position.x - dropped.minX) <= 2 && abs(position.y - dropped.minY) <= 2
                && abs(size.width - dropped.width) <= 2 && abs(size.height - dropped.height) <= 2
        }
    }

    private static func attribute(_ name: CFString, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name, &value) == .success ? value : nil
    }

    private static func point(of element: AXUIElement) -> CGPoint? {
        guard let value = attribute(kAXPositionAttribute as CFString, of: element),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    private static func size(of element: AXUIElement) -> CGSize? {
        guard let value = attribute(kAXSizeAttribute as CFString, of: element),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    private static func set(_ origin: CGPoint, on element: AXUIElement) {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }

    private static func set(_ size: CGSize, on element: AXUIElement) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }
}

/// A plain C callback. The tap's source is on the main run loop, so this always runs on the main thread.
nonisolated private func snapEventCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                           userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let point = event.location
    let shift = event.flags.contains(.maskShift)
    MainActor.assumeIsolated {
        WindowSnapper.shared.handle(type, at: point, shift: shift)
    }
    return Unmanaged.passUnretained(event)
}

/// Shows a display's tiles on the display itself during a Shift-drag.
private final class SnapOverlay {
    private final class Model: ObservableObject {
        @Published var frames: [(id: UUID, frame: CGRect)] = []
        @Published var highlighted: UUID?
    }

    private struct TilesView: View {
        @ObservedObject var model: Model

        var body: some View {
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(model.frames, id: \.id) { tile in
                    let highlighted = tile.id == model.highlighted
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.accentColor.opacity(highlighted ? 0.4 : 0.12))
                        .strokeBorder(Color.accentColor.opacity(highlighted ? 1 : 0.6), lineWidth: highlighted ? 3 : 1.5)
                        .frame(width: max(tile.frame.width, 1), height: max(tile.frame.height, 1))
                        .offset(x: tile.frame.minX, y: tile.frame.minY)
                }
            }
            .ignoresSafeArea()
        }
    }

    private let model = Model()
    private var shownDisplay: CGDirectDisplayID?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: TilesView(model: model))
        return panel
    }()

    func show(_ layout: SnapLayout, highlighting tileID: UUID?, on displayID: CGDirectDisplayID) {
        if model.highlighted != tileID { model.highlighted = tileID }
        guard shownDisplay != displayID else { return }
        shownDisplay = displayID
        let bounds = DisplayArea.bounds(of: displayID)
        let usable = DisplayArea.usable(on: displayID).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        model.frames = layout.tiles.map { ($0.id, $0.frame(in: usable, gap: layout.gap)) }
        panel.setFrame(DisplayArea.flipped(bounds), display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        guard shownDisplay != nil else { return }
        shownDisplay = nil
        panel.orderOut(nil)
    }
}

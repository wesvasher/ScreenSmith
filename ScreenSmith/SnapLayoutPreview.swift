import AppKit

/// A small picture of a layout for the menu: the display's outline with its tiles filled in. It's a template
/// image, so the menu tints it to match the text, including when the item is highlighted.
enum SnapLayoutPreview {
    /// Menu icons are drawn at this height; the width follows the display's shape.
    private static let height: CGFloat = 16

    static func image(of layout: SnapLayout, on displayID: CGDirectDisplayID) -> NSImage {
        let screen = DisplayArea.bounds(of: displayID)
        let usable = DisplayArea.usable(on: displayID)
        let aspect = screen.width / max(screen.height, 1)
        let size = NSSize(width: (height * aspect).rounded().clamped(to: 10...30), height: height)

        let image = NSImage(size: size, flipped: true) { rect in
            let outline = rect.insetBy(dx: 0.5, dy: 0.5)
            let scale = CGSize(width: outline.width / screen.width, height: outline.height / screen.height)
            let area = CGRect(x: outline.minX + (usable.minX - screen.minX) * scale.width,
                              y: outline.minY + (usable.minY - screen.minY) * scale.height,
                              width: usable.width * scale.width, height: usable.height * scale.height)
            NSColor.black.setStroke()
            let frame = NSBezierPath(roundedRect: outline, xRadius: 2, yRadius: 2)
            frame.lineWidth = 1
            frame.stroke()
            // A small gap between tiles keeps neighbours apart at this size.
            NSColor.black.withAlphaComponent(0.6).setFill()
            for tile in layout.tiles {
                tile.frame(in: area.insetBy(dx: 1, dy: 1)).insetBy(dx: 0.75, dy: 0.75).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = layout.tiles.isEmpty ? "No tiles" : "\(layout.tiles.count) tiles"
        return image
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}

import SwiftUI
import AppKit

/// A scaled drawing of a display on which snap tiles are drawn, moved, resized and deleted.
struct SnapTileEditor: View {
    let displayID: CGDirectDisplayID
    @Binding var layout: SnapLayout
    @Binding var selection: UUID?

    @State private var hover: CGPoint?
    @State private var edit: Edit?

    /// What the current drag is doing.
    private struct Edit {
        enum Kind { case draw, move, resize(FrameResizePosition) }
        let kind: Kind
        /// The tile as it was when the drag began.
        let original: SnapTile
        var tile: SnapTile
        /// While resizing, the whole layout, since neighbours can change too.
        var resized: SnapLayout?
    }

    private static let maxHeight: CGFloat = 320
    /// How close to a tile's edge, in points, counts as grabbing that edge.
    private static let edgeReach: CGFloat = 7

    var body: some View {
        let screen = DisplayArea.bounds(of: displayID)
        GeometryReader { proxy in
            let scale = proxy.size.width / max(screen.width, 1)
            let usable = scaledUsableArea(in: screen, scale: scale)

            ZStack(alignment: .topLeading) {
                // The whole screen; whatever the usable area doesn't cover is the menu bar and Dock.
                Rectangle().fill(.quaternary)
                Rectangle().fill(.background)
                    .frame(width: usable.width, height: usable.height)
                    .offset(x: usable.minX, y: usable.minY)

                if layout.tiles.isEmpty && edit == nil {
                    Text("Drag here to draw a tile")
                        .foregroundStyle(.secondary)
                        .frame(width: usable.width, height: usable.height)
                        .offset(x: usable.minX, y: usable.minY)
                }

                ForEach(shownTiles) { tile in
                    tileView(tile, usable: usable, scale: scale)
                }
            }
            .contentShape(Rectangle())
            .pointerStyle(pointerStyle(in: usable))
            .onContinuousHover { phase in
                if case .active(let point) = phase { hover = point } else { hover = nil }
            }
            .gesture(dragGesture(in: usable))
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                selection = tile(at: tap.location, in: usable)?.id
            })
        }
        .aspectRatio(screen.width / max(screen.height, 1), contentMode: .fit)
        .frame(maxHeight: Self.maxHeight)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Snap tiles")
    }

    /// The saved tiles with the one being dragged in its new place.
    private var shownTiles: [SnapTile] {
        guard let edit else { return layout.tiles }
        if let resized = edit.resized { return resized.tiles }
        if case .draw = edit.kind { return layout.tiles + [edit.tile] }
        return layout.tiles.map { $0.id == edit.tile.id ? edit.tile : $0 }
    }

    private func scaledUsableArea(in screen: CGRect, scale: CGFloat) -> CGRect {
        let usable = DisplayArea.usable(on: displayID)
        return CGRect(x: (usable.minX - screen.minX) * scale, y: (usable.minY - screen.minY) * scale,
                      width: usable.width * scale, height: usable.height * scale)
    }

    private func tileView(_ tile: SnapTile, usable: CGRect, scale: CGFloat) -> some View {
        let frame = tile.frame(in: usable, gap: layout.gap * scale)
        let real = tile.frame(in: DisplayArea.usable(on: displayID), gap: layout.gap)
        let size = "\(Int(real.width)) × \(Int(real.height))"
        let selected = selection == tile.id
        let shape = RoundedRectangle(cornerRadius: 5)
        return shape
            .fill(Color.accentColor.opacity(selected ? 0.35 : 0.2))
            .strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 1)
            .overlay {
                Text(size)
                    .font(.caption)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(4)
            }
            .overlay(alignment: .topTrailing) {
                if edit == nil && (selected || isHovered(tile, in: usable)) {
                    Button { delete(tile) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.default)
                    .help("Delete this tile")
                    .accessibilityHidden(true)
                    .padding(5)
                }
            }
            .frame(width: max(frame.width, 1), height: max(frame.height, 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tile, \(size)")
            .accessibilityAction(named: "Delete") { delete(tile) }
            .offset(x: frame.minX, y: frame.minY)
    }

    private func delete(_ tile: SnapTile) {
        layout.tiles.removeAll { $0.id == tile.id }
        if selection == tile.id { selection = nil }
    }

    // MARK: Hit testing. Uses tiles without their gap, so there's no dead space between neighbours.

    private func tile(at point: CGPoint, in usable: CGRect) -> SnapTile? {
        layout.tiles.first { $0.frame(in: usable).contains(point) }
    }

    private func isHovered(_ tile: SnapTile, in usable: CGRect) -> Bool {
        hover.map { tile.frame(in: usable).contains($0) } ?? false
    }

    /// The edge or corner of `tile` within reach of `point`, or nil for its middle.
    private func resizePosition(of tile: SnapTile, at point: CGPoint, in usable: CGRect) -> FrameResizePosition? {
        let frame = tile.frame(in: usable)
        let reach = min(Self.edgeReach, frame.width / 4, frame.height / 4)
        let left = point.x - frame.minX < reach, right = frame.maxX - point.x < reach
        let top = point.y - frame.minY < reach, bottom = frame.maxY - point.y < reach
        switch (left, right, top, bottom) {
        case (true, _, true, _): return .topLeading
        case (true, _, _, true): return .bottomLeading
        case (_, true, true, _): return .topTrailing
        case (_, true, _, true): return .bottomTrailing
        case (true, _, _, _): return .leading
        case (_, true, _, _): return .trailing
        case (_, _, true, _): return .top
        case (_, _, _, true): return .bottom
        default: return nil
        }
    }

    private func pointerStyle(in usable: CGRect) -> PointerStyle? {
        if let edit {
            switch edit.kind {
            case .draw: return .rectSelection
            case .move: return .grabActive
            case .resize(let position): return .frameResize(position: position)
            }
        }
        guard let hover, usable.contains(hover) else { return nil }
        guard let tile = tile(at: hover, in: usable) else { return .rectSelection }
        return resizePosition(of: tile, at: hover, in: usable).map { .frameResize(position: $0) } ?? .grabIdle
    }

    // MARK: Dragging

    private func dragGesture(in usable: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { drag in
                guard var current = edit ?? begin(at: drag.startLocation, in: usable) else { return }
                let step = SnapTile.dragStep
                let columns = Int((drag.translation.width / usable.width * CGFloat(SnapTile.grid / step)).rounded()) * step
                let rows = Int((drag.translation.height / usable.height * CGFloat(SnapTile.grid / step)).rounded()) * step
                let original = current.original

                switch current.kind {
                case .draw:
                    // Cover every whole step from the one where the drag began to the one under the pointer.
                    var target = original
                    let end = unit(at: drag.location, in: usable)
                    target.left = min(original.left, end.column) / step * step
                    target.right = (max(original.left, end.column) / step + 1) * step
                    target.top = min(original.top, end.row) / step * step
                    target.bottom = (max(original.top, end.row) / step + 1) * step
                    current.tile = layout.stretch(original, toward: target)
                case .move:
                    current.tile = layout.move(current.tile, toLeft: original.left + columns, top: original.top + rows)
                case .resize(let position):
                    // Holding Option resizes just this tile, leaving its neighbours alone.
                    let alone = NSEvent.modifierFlags.contains(.option)
                    var resized = layout
                    func drag(_ edge: WritableKeyPath<SnapTile, Int>, _ axis: SnapAxis, by change: Int) {
                        guard change != 0 else { return }
                        // Land on a step even if the edge was fine-tuned to somewhere in between.
                        let position = Int((Double(original[keyPath: edge] + change) / Double(step)).rounded()) * step
                        resized = resized.movingEdge(edge, of: original.id, on: axis, to: position, alone: alone)
                    }
                    if [.leading, .topLeading, .bottomLeading].contains(position) { drag(\.left, .width, by: columns) }
                    if [.trailing, .topTrailing, .bottomTrailing].contains(position) { drag(\.right, .width, by: columns) }
                    if [.top, .topLeading, .topTrailing].contains(position) { drag(\.top, .height, by: rows) }
                    if [.bottom, .bottomLeading, .bottomTrailing].contains(position) { drag(\.bottom, .height, by: rows) }
                    current.resized = resized
                }
                edit = current
            }
            .onEnded { _ in
                defer { edit = nil }
                guard let edit else { return }
                if let resized = edit.resized {
                    layout = resized
                } else if case .draw = edit.kind {
                    // Too small to be useful, most likely an accidental drag.
                    guard edit.tile.isLargeEnough else { return }
                    layout.tiles.append(edit.tile)
                } else if let index = layout.tiles.firstIndex(where: { $0.id == edit.tile.id }) {
                    layout.tiles[index] = edit.tile
                }
                selection = edit.tile.id
            }
    }

    private func begin(at point: CGPoint, in usable: CGRect) -> Edit? {
        if let tile = tile(at: point, in: usable) {
            if let position = resizePosition(of: tile, at: point, in: usable) {
                return Edit(kind: .resize(position), original: tile, tile: tile)
            }
            return Edit(kind: .move, original: tile, tile: tile)
        }
        // Starting on the menu bar or Dock draws from the nearest usable spot.
        let unit = unit(at: point, in: usable)
        let start = SnapTile(left: unit.column, top: unit.row, right: unit.column + 1, bottom: unit.row + 1)
        return layout.hasRoom(for: start) ? Edit(kind: .draw, original: start, tile: start) : nil
    }

    private func unit(at point: CGPoint, in usable: CGRect) -> (column: Int, row: Int) {
        let column = Int(((point.x - usable.minX) / usable.width * CGFloat(SnapTile.grid)).rounded(.down))
        let row = Int(((point.y - usable.minY) / usable.height * CGFloat(SnapTile.grid)).rounded(.down))
        return (min(max(column, 0), SnapTile.grid - 1), min(max(row, 0), SnapTile.grid - 1))
    }
}

/// The Window Snapping part of a display's page: choosing, adding, renaming and removing layouts, above the
/// editor for the chosen one.
struct SnapLayoutsSection: View {
    let displayID: CGDirectDisplayID
    @Binding var layouts: [SnapLayout]
    @Binding var editedID: UUID?
    /// The saved active layout, which the menu changes.
    let activeID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Picker("Layout", selection: $editedID) {
                    ForEach(layouts) { layout in
                        Text(layout.id == activeID ? "\(layout.displayName) (in use)" : layout.displayName)
                            .tag(Optional(layout.id))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("The layout to edit. Choose the one windows snap to from the ScreenSmith menu.")

                if let index {
                    TextField("Layout name", text: $layouts[index].name, prompt: Text("Untitled Layout"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 220)
                        .help("Rename this layout")
                }
                Spacer(minLength: 0)
                Button(action: add) { Image(systemName: "plus").frame(width: 12, height: 14) }
                    .accessibilityLabel("Add Layout")
                    .help("Add a layout")
                Button(action: remove) { Image(systemName: "minus").frame(width: 12, height: 14) }
                    .accessibilityLabel("Remove Layout")
                    .disabled(layouts.count < 2)
                    .help(layouts.count < 2 ? "A display keeps at least one layout" : "Remove this layout")
            }

            if let index {
                SnapTilesSection(displayID: displayID, layout: $layouts[index])
                    // Start fresh for each layout, so a selected tile doesn't carry over.
                    .id(layouts[index].id)
            }
        }
        .onChange(of: layouts.map(\.id)) { _, ids in
            if editedID.map({ !ids.contains($0) }) ?? true { editedID = ids.first }
        }
    }

    private var index: Int? {
        layouts.firstIndex { $0.id == editedID } ?? (layouts.isEmpty ? nil : 0)
    }

    private func add() {
        let layout = SnapLayout(name: DisplaySnapLayouts(layouts: layouts).nextName)
        layouts.append(layout)
        editedID = layout.id
    }

    private func remove() {
        guard let index, layouts.count > 1 else { return }
        layouts.remove(at: index)
        editedID = layouts[min(index, layouts.count - 1)].id
    }
}

/// One layout's editor, gap setting and permission notice.
struct SnapTilesSection: View {
    @ObservedObject private var snapper = WindowSnapper.shared
    let displayID: CGDirectDisplayID
    @Binding var layout: SnapLayout
    @State private var selection: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SnapTileEditor(displayID: displayID, layout: $layout, selection: $selection)

            // Always takes up the same room, so nothing below jumps when a tile is selected.
            HStack {
                if let tile = layout.tiles.first(where: { $0.id == selection }) {
                    sizeControl("Width", .width, of: tile)
                    Spacer(minLength: 8)
                    sizeControl("Height", .height, of: tile)
                } else {
                    Text(layout.tiles.isEmpty ? " " : "Click a tile to fine-tune its size. Option-drag an edge to resize it alone.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 24)

            HStack {
                Text("Gap around windows").foregroundStyle(.secondary).fixedSize()
                stepButton("Decrease gap", "minus", disabled: layout.gap <= SnapLayout.gapRange.lowerBound) {
                    layout.gap -= 1
                }
                Text("\(Int(layout.gap)) pt")
                    .monospacedDigit()
                    // Wide enough for two digits, so the plus button doesn't shift as the number changes.
                    .frame(minWidth: 38)
                stepButton("Increase gap", "plus", disabled: layout.gap >= SnapLayout.gapRange.upperBound) {
                    layout.gap += 1
                }
                Spacer()
                Button("Remove All") { layout.tiles = [] }
                    .disabled(layout.tiles.isEmpty)
            }

            Text("Drag to draw tiles, then click Apply Changes. To snap a window, hold Shift while dragging it by its title bar and let go over a tile.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !snapper.isTrusted && !layout.tiles.isEmpty {
                HStack {
                    Label("Snapping needs Accessibility permission to resize windows.", systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button("Allow…") { snapper.requestPermission(openingSettings: true) }
                }
            }
        }
    }

    /// A width or height in points, typed or changed a point at a time. It's the size a snapped window gets,
    /// the same as the tile's label.
    private func sizeControl(_ title: String, _ axis: SnapAxis, of tile: SnapTile) -> some View {
        let area = DisplayArea.usable(on: displayID)
        let points = Int(axis.length(of: tile.frame(in: area, gap: layout.gap)))
        let smaller = layout.resizing(tile.id, axis, to: points - 1, in: area)
        let larger = layout.resizing(tile.id, axis, to: points + 1, in: area)
        return HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary).fixedSize()
            stepButton("Decrease \(title.lowercased())", "minus", disabled: smaller == layout) { layout = smaller }
            TextField(title, value: Binding(
                get: { points },
                set: { layout = layout.resizing(tile.id, axis, to: $0, in: area) }
            ), format: .number.grouping(.never))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .frame(width: 54)
                // A fresh field per tile, so a half-typed size can't end up on another one.
                .id(tile.id)
            stepButton("Increase \(title.lowercased())", "plus", disabled: larger == layout) { layout = larger }
        }
    }

    /// A small minus or plus button; holding it down repeats.
    private func stepButton(_ title: String, _ systemImage: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).frame(width: 12, height: 14)
        }
        .buttonRepeatBehavior(.enabled)
        .disabled(disabled)
        .help(title)
        .accessibilityLabel(title)
    }
}

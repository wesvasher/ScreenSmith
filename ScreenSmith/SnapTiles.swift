import Foundation
import CoreGraphics
import Combine

/// A snap area on a display, in whole grid units of the display's usable area (below the menu bar, clear of
/// the Dock) with the origin at the top left. Whole units make "touching but not overlapping" exact, and a
/// layout keeps its proportions when the resolution changes.
struct SnapTile: Codable, Identifiable, Hashable {
    /// Units across and down: fine enough that every point on a display can be reached.
    static let grid = 9600
    /// Dragging with the mouse moves in these larger steps, 48 across and down, so that halves, thirds,
    /// quarters, sixths and eighths are easy to hit.
    static let dragStep = grid / 48
    static let minimumSize = dragStep * 4

    var id = UUID()
    var left: Int
    var top: Int
    var right: Int
    var bottom: Int

    var isLargeEnough: Bool { right - left >= Self.minimumSize && bottom - top >= Self.minimumSize }

    func overlaps(_ other: SnapTile) -> Bool {
        left < other.right && other.left < right && top < other.bottom && other.top < bottom
    }

    /// The tile's rectangle inside `area`, for either the editor's drawing or the real screen.
    /// `gap` is the space between neighbouring tiles, and between tiles and the edges of the area.
    func frame(in area: CGRect, gap: CGFloat = 0) -> CGRect {
        let inner = area.insetBy(dx: gap / 2, dy: gap / 2)
        let unit = CGSize(width: inner.width / CGFloat(Self.grid), height: inner.height / CGFloat(Self.grid))
        // Round the edges, not the size, so neighbours always meet exactly.
        func x(_ value: Int) -> CGFloat { (inner.minX + CGFloat(value) * unit.width).rounded() }
        func y(_ value: Int) -> CGFloat { (inner.minY + CGFloat(value) * unit.height).rounded() }
        return CGRect(x: x(left), y: y(top), width: x(right) - x(left), height: y(bottom) - y(top))
            .insetBy(dx: gap / 2, dy: gap / 2)
    }
}

struct SnapLayout: Codable, Equatable, Identifiable {
    static let gapRange = 0.0...40.0

    var id = UUID()
    var name: String
    var tiles: [SnapTile]
    /// Points around snapped windows.
    var gap: Double

    init(name: String = "", tiles: [SnapTile] = [], gap: Double = 8) {
        self.name = name
        self.tiles = tiles
        self.gap = gap
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Layout" : trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, tiles, gap, grid
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // 1.03 had one unnamed layout per display.
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        tiles = try values.decode([SnapTile].self, forKey: .tiles)
        gap = try values.decode(Double.self, forKey: .gap)
        // The first layouts were on a 48-unit grid and didn't record it.
        let scale = SnapTile.grid / (try values.decodeIfPresent(Int.self, forKey: .grid) ?? 48)
        tiles = tiles.map {
            SnapTile(id: $0.id, left: $0.left * scale, top: $0.top * scale, right: $0.right * scale, bottom: $0.bottom * scale)
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(tiles, forKey: .tiles)
        try values.encode(gap, forKey: .gap)
        try values.encode(SnapTile.grid, forKey: .grid)
    }

    /// Whether `tile` fits on the display without covering another tile. Ignores the tile's own saved copy.
    func hasRoom(for tile: SnapTile) -> Bool {
        tile.left >= 0 && tile.top >= 0 && tile.right <= SnapTile.grid && tile.bottom <= SnapTile.grid
            && !tiles.contains { $0.id != tile.id && $0.overlaps(tile) }
    }

    /// Step sizes for closing in on another tile's edge. None is bigger than the smallest tile, so a moving
    /// tile can't jump over anything.
    private static let steps = [SnapTile.dragStep, 20, 1]

    /// Moves `start`'s edges toward `target` in small steps, each stopping where it meets another tile or
    /// the display's edge. Used for drawing.
    func stretch(_ start: SnapTile, toward target: SnapTile) -> SnapTile {
        var tile = start
        let edges: [WritableKeyPath<SnapTile, Int>] = [\.left, \.top, \.right, \.bottom]
        for step in Self.steps {
            var moved = true
            while moved {
                moved = false
                for edge in edges where tile[keyPath: edge] != target[keyPath: edge] {
                    var next = tile
                    next[keyPath: edge] += (target[keyPath: edge] - tile[keyPath: edge]).limited(to: step)
                    guard hasRoom(for: next) else { continue }
                    tile = next
                    moved = true
                }
            }
        }
        return tile
    }

    /// Moves `tile` so its top-left corner is at the given position, kept on the display. If another tile is
    /// in the way it slides up against it; it can still be dragged past to free space beyond.
    func move(_ tile: SnapTile, toLeft left: Int, top: Int) -> SnapTile {
        let targetLeft = min(max(left, 0), SnapTile.grid - (tile.right - tile.left))
        let targetTop = min(max(top, 0), SnapTile.grid - (tile.bottom - tile.top))
        let target = tile.offset(x: targetLeft - tile.left, y: targetTop - tile.top)
        if hasRoom(for: target) { return target }

        var current = tile
        for step in Self.steps {
            var moved = true
            while moved {
                moved = false
                for offset in [(x: (targetLeft - current.left).limited(to: step), y: 0),
                               (x: 0, y: (targetTop - current.top).limited(to: step))]
                where offset.x != 0 || offset.y != 0 {
                    let next = current.offset(x: offset.x, y: offset.y)
                    guard hasRoom(for: next) else { continue }
                    current = next
                    moved = true
                }
            }
        }
        return current
    }

    /// Moves one edge of a tile to `position`, or as near as the minimum size, other tiles and the display's
    /// edges allow. Unless `alone`, tiles touching that edge keep touching it, like a divider between them:
    /// widening one narrows the other.
    func movingEdge(_ edge: WritableKeyPath<SnapTile, Int>, of id: UUID, on axis: SnapAxis, to position: Int,
                    alone: Bool = false) -> SnapLayout {
        guard let tile = tiles.first(where: { $0.id == id }) else { return self }
        let members = alone ? [id: edge] : divider(at: edge, of: tile, on: axis)
        var result = self
        for step in Self.steps {
            while let current = result.tiles.first(where: { $0.id == id })?[keyPath: edge], current != position {
                let change = (position - current).limited(to: step)
                var next = result
                for index in next.tiles.indices {
                    guard let edge = members[next.tiles[index].id] else { continue }
                    next.tiles[index][keyPath: edge] += change
                }
                let fits = next.tiles.allSatisfy { members[$0.id] == nil || ($0.isLargeEnough && next.hasRoom(for: $0)) }
                guard fits else { break }
                result = next
            }
        }
        return result
    }

    /// The tiles that share a divider with `tile`'s edge, and which of their edges is on it. A neighbour on the
    /// other side may also touch further tiles on this side, and those have to move too, so keep looking until
    /// there are no more.
    private func divider(at edge: WritableKeyPath<SnapTile, Int>, of tile: SnapTile,
                         on axis: SnapAxis) -> [UUID: WritableKeyPath<SnapTile, Int>] {
        let position = tile[keyPath: edge]
        let across: SnapAxis = axis == .width ? .height : .width
        var members = [tile.id: edge]
        var unchecked = [tile]
        while let member = unchecked.popLast() {
            let facing = members[member.id] == axis.far ? axis.near : axis.far
            for other in tiles where members[other.id] == nil && other[keyPath: facing] == position
                && other[keyPath: across.near] < member[keyPath: across.far]
                && member[keyPath: across.near] < other[keyPath: across.far] {
                members[other.id] = facing
                unchecked.append(other)
            }
        }
        return members
    }

    /// Resizes a tile so a window snapped to it is `points` wide or tall on a display with this usable area, or
    /// as near as possible. Tiles touching the edge that moves are resized with it.
    func resizing(_ id: UUID, _ axis: SnapAxis, to points: Int, in area: CGRect) -> SnapLayout {
        guard let tile = tiles.first(where: { $0.id == id }) else { return self }
        // The right or bottom edge moves, unless it's at the display's edge and the opposite one isn't.
        // If that edge runs out of room, the opposite one makes up the rest.
        let nearFirst = tile[keyPath: axis.far] == SnapTile.grid && tile[keyPath: axis.near] != 0
        let unit = axis.length(of: area.insetBy(dx: gap / 2, dy: gap / 2)) / CGFloat(SnapTile.grid)
        let origin = axis.start(of: area) + gap / 2
        var result = self
        for edge in nearFirst ? [axis.near, axis.far] : [axis.far, axis.near] {
            guard let tile = result.tiles.first(where: { $0.id == id }) else { break }
            let current = Int(axis.length(of: tile.frame(in: area, gap: gap)))
            guard current != points else { break }
            let change = edge == axis.far ? points - current : current - points
            // Work from the rounded on-screen edge, so one more point is always exactly one more point.
            let wanted = (origin + CGFloat(tile[keyPath: edge]) * unit).rounded() + CGFloat(change)
            let position = ((wanted - origin) / unit).rounded()
            // A typed size can be absurdly large.
            let limited = Int(min(max(position, 0), CGFloat(SnapTile.grid)))
            result = result.movingEdge(edge, of: id, on: axis, to: limited)
        }
        return result
    }
}

enum SnapAxis {
    case width, height

    /// The left or top edge.
    var near: WritableKeyPath<SnapTile, Int> { self == .width ? \.left : \.top }
    /// The right or bottom edge.
    var far: WritableKeyPath<SnapTile, Int> { self == .width ? \.right : \.bottom }

    func length(of rect: CGRect) -> CGFloat { self == .width ? rect.width : rect.height }
    func start(of rect: CGRect) -> CGFloat { self == .width ? rect.minX : rect.minY }
}

private extension Int {
    func limited(to magnitude: Int) -> Int { Swift.min(Swift.max(self, -magnitude), magnitude) }
}

private extension SnapTile {
    func offset(x: Int, y: Int) -> SnapTile {
        SnapTile(id: id, left: left + x, top: top + y, right: right + x, bottom: bottom + y)
    }
}

/// A display's layouts, and the one windows snap to.
struct DisplaySnapLayouts: Codable, Equatable {
    var layouts: [SnapLayout]
    var activeID: UUID?

    /// A display that has never been set up starts with one empty layout. Its ID is fixed so that until it's
    /// saved, every look at it sees the same layout.
    static func starting() -> DisplaySnapLayouts {
        var layout = SnapLayout(name: "Layout 1")
        layout.id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
        return DisplaySnapLayouts(layouts: [layout])
    }

    /// The layout windows snap to: the chosen one, or the first if that's been removed.
    var active: SnapLayout? {
        layouts.first { $0.id == activeID } ?? layouts.first
    }

    /// A name for a new layout that isn't taken yet.
    var nextName: String {
        let names = Set(layouts.map(\.displayName))
        return ((layouts.count + 1)...).lazy.map { "Layout \($0)" }.first { !names.contains($0) }!
    }
}

/// Saved tile layouts, persisted as JSON in `UserDefaults`.
final class SnapLayoutStore: ObservableObject {
    static let shared = SnapLayoutStore()

    /// Keyed by `key(for:)`.
    @Published private(set) var displays: [String: DisplaySnapLayouts] = [:]

    private let storageKey = "ScreenSmithSnapLayoutSets"
    /// Where 1.03 kept its single layout per display. Left in place, so going back to 1.03 still works.
    private let legacyKey = "ScreenSmithSnapLayouts"

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([String: DisplaySnapLayouts].self, from: data) {
            displays = saved
        } else if let data = defaults.data(forKey: legacyKey),
                  let saved = try? JSONDecoder().decode([String: SnapLayout].self, from: data) {
            displays = saved.mapValues { layout in
                var named = layout
                named.name = "Layout 1"
                return DisplaySnapLayouts(layouts: [named], activeID: named.id)
            }
            persist()
        }
    }

    /// The display's hardware key, with separate layouts for portrait since landscape tiles rarely suit it.
    static func key(for displayID: CGDirectDisplayID) -> String {
        let bounds = CGDisplayBounds(displayID)
        return DisplayManager.persistentKey(for: displayID) + (bounds.height > bounds.width ? "-portrait" : "")
    }

    /// Whether any display's active layout has tiles, so there's something to snap to.
    var hasTiles: Bool { displays.values.contains { !($0.active?.tiles.isEmpty ?? true) } }

    func layouts(forKey key: String) -> DisplaySnapLayouts {
        displays[key] ?? .starting()
    }

    func activeLayout(forKey key: String) -> SnapLayout? {
        displays[key]?.active
    }

    /// Saves the display's layouts. The active layout is chosen from the menu, so it isn't part of an edit:
    /// it stays unless it was removed.
    func saveLayouts(_ layouts: [SnapLayout], forKey key: String) {
        var saved = self.layouts(forKey: key)
        saved.layouts = layouts
        if !layouts.contains(where: { $0.id == saved.activeID }) { saved.activeID = layouts.first?.id }
        displays[key] = saved
        persist()
    }

    func setActive(_ id: UUID, forKey key: String) {
        guard var saved = displays[key], saved.layouts.contains(where: { $0.id == id }) else { return }
        saved.activeID = id
        displays[key] = saved
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(displays) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

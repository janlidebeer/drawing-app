import Foundation

/// Undo for pixel edits: each entry holds the tiles an action changed, as they were before it.
/// An empty array means "this tile did not exist". Undo swaps the saved tiles with the current ones,
/// so the same entry becomes the redo entry. The limit is 250 actions (features.csv, "Undo up to 250").
///
/// Not done yet: spilling old entries to disk under memory pressure (architecture.md, Jobs).
public final class UndoHistory {
    public let limit: Int
    private var undoStack: [[TileKey: [UInt8]]] = []
    private var redoStack: [[TileKey: [UInt8]]] = []

    public init(limit: Int = 250) {
        precondition(limit > 0)
        self.limit = limit
    }

    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Record an action. `before` holds the pre-action state of every tile it touched.
    public func record(before: [TileKey: [UInt8]]) {
        if before.isEmpty { return }
        undoStack.append(before)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
    }

    /// Returns the tiles that changed, or nil if there was nothing to undo.
    @discardableResult
    public func undo(on store: TileStore) -> [TileKey]? {
        guard let entry = undoStack.popLast() else { return nil }
        redoStack.append(exchange(entry, on: store))
        return Array(entry.keys)
    }

    @discardableResult
    public func redo(on store: TileStore) -> [TileKey]? {
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(exchange(entry, on: store))
        return Array(entry.keys)
    }

    /// Put the saved tiles into the store and return what was there, to become the opposite entry.
    private func exchange(_ entry: [TileKey: [UInt8]], on store: TileStore) -> [TileKey: [UInt8]] {
        var current: [TileKey: [UInt8]] = [:]
        for (key, saved) in entry {
            current[key] = store.tile(at: key) ?? []
            store.setTile(key, saved)
        }
        return current
    }

    public func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

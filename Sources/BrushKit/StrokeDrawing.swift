import Foundation
import CanvasKit

/// What the document needs from anything that draws a stroke: the paint and erase engine, and the smudge engine.
public protocol StrokeDrawing: AnyObject {
    @discardableResult func begin(x: Double, y: Double, pressure: Double) -> IntRect?
    @discardableResult func append(x: Double, y: Double, pressure: Double) -> IntRect?
    /// Finish the stroke, record one undo entry, and return the tiles it touched.
    @discardableResult func end(history: UndoHistory?) -> [TileKey]
    func cancel()
    /// The selection the stroke must stay inside; nil paints anywhere.
    var mask: SelectionMask? { get set }
}

extension StrokeEngine: StrokeDrawing {}

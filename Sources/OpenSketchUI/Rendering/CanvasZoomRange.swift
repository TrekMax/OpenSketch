import Foundation

/// A scale of 1 is actual size. Pixel-grid visibility and raster budgets
/// are separate from the editor's navigation limits.
enum CanvasZoomRange {
    static let minimum: CGFloat = 0.01
    static let maximum: CGFloat = 256

    static func clamp(_ value: CGFloat) -> CGFloat {
        min(maximum, max(minimum, value))
    }
}

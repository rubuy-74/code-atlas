import CoreGraphics
import Foundation

/// Lays out reading-mode blocks in three columns around the origin (world y is up):
/// callers and state stacked on the left, focus centered, and uses (with any returns
/// grouped below their preceding parent) stacked on the right.
enum ReadingLayout {
    static let xGap: CGFloat = 135
    static let yGap: CGFloat = 92

    static func frames(sizes: [CGSize], roles: [String]) -> [CGRect] {
        guard !sizes.isEmpty else { return [] }

        var left: [Int] = []
        var center: [Int] = []
        var right: [Int] = []

        for i in sizes.indices {
            let role = (i < roles.count ? roles[i] : "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch role {
            case "focus":
                center.append(i)
            case "use", "returns":
                right.append(i)
            default:
                left.append(i)
            }
        }

        let centerWidth = center.map { sizes[$0].width }.max() ?? 0
        let leftEdge = center.isEmpty ? -xGap / 2 : -centerWidth / 2 - xGap
        let rightEdge = center.isEmpty ? xGap / 2 : centerWidth / 2 + xGap

        var result = Array(repeating: CGRect.zero, count: sizes.count)
        placeColumn(left, sizes: sizes, into: &result) { size in leftEdge - size.width }
        placeColumn(center, sizes: sizes, into: &result) { size in -size.width / 2 }
        placeColumn(right, sizes: sizes, into: &result) { _ in rightEdge }
        return result
    }

    private static func placeColumn(
        _ indices: [Int],
        sizes: [CGSize],
        into frames: inout [CGRect],
        xForSize: (CGSize) -> CGFloat
    ) {
        guard !indices.isEmpty else { return }
        let totalHeight = indices.reduce(CGFloat(0)) { $0 + sizes[$1].height }
            + CGFloat(indices.count - 1) * yGap
        var top = totalHeight / 2
        for i in indices {
            let size = sizes[i]
            frames[i] = CGRect(x: xForSize(size), y: top - size.height, width: size.width, height: size.height)
            top -= size.height + yGap
        }
    }
}

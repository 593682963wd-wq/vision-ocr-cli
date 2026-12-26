import Foundation

struct Line: Codable {
    let text: String
    let confidence: Float
    let x, y, width, height: CGFloat

    init(_ hit: Hit, crop: CGRect, full: CGRect) {
        text = hit.text
        confidence = hit.confidence
        x = (crop.minX + hit.box.minX * crop.width) / full.width
        y = (crop.minY + (1 - hit.box.maxY) * crop.height) / full.height
        width = hit.box.width * crop.width / full.width
        height = hit.box.height * crop.height / full.height
    }

    private var bounds: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    func duplicates(_ other: Line) -> Bool {
        let overlap = bounds.intersection(other.bounds)
        guard !overlap.isEmpty,
              overlap.width * overlap.height >= 0.6 * min(width * height, other.width * other.height)
        else { return false }
        return text.filter { !$0.isWhitespace } == other.text.filter { !$0.isWhitespace }
    }
}

// Use a fixed anchor for each row so that the sort order stays transitive.
func readingOrder(_ lines: [Line]) -> [Line] {
    let sorted = lines.sorted { $0.y < $1.y }
    var output = [Line]()
    var start = 0
    while start < sorted.count {
        let anchor = sorted[start]
        var end = start + 1
        while end < sorted.count, sorted[end].y - anchor.y < anchor.height * 0.5 {
            end += 1
        }
        output += sorted[start..<end].sorted { $0.x < $1.x }
        start = end
    }
    return output
}

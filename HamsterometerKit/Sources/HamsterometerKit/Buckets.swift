import Foundation

/// Resamples points onto a fixed number of equal-width time columns so a
/// chart draws one value per column regardless of how dense the data is.
public enum Buckets {
    /// Columns for a chart `width` points wide: never more than the data can
    /// fill, never thinner than `minColumnWidth`.
    public static func columnCount(span: TimeInterval, step: TimeInterval, width: Double, minColumnWidth: Double = 2) -> Int {
        let byData = Int((span / max(step, 0.001)).rounded())
        let byWidth = Int(width / minColumnWidth)
        return max(1, min(byData, byWidth))
    }

    /// `nil` marks a column with no data (the app was not running, or the Mac
    /// slept). Single-column holes caused by timer jitter are bridged by
    /// repeating the previous column, so lines don't flicker with gaps.
    public static func make(_ points: [SeriesPoint], start: Date, end: Date, columns: Int, coreCount: Int) -> [SeriesPoint?] {
        let span = end.timeIntervalSince(start)
        guard columns > 0, span > 0 else { return [] }
        var accumulators: [Accumulator?] = Array(repeating: nil, count: columns)
        let width = span / Double(columns)
        for point in points {
            let mid = point.time.addingTimeInterval(point.duration / 2).timeIntervalSince(start)
            guard mid >= 0, mid <= span else { continue }
            let column = min(columns - 1, Int(mid / width))
            if accumulators[column] == nil {
                accumulators[column] = Accumulator(
                    start: start.addingTimeInterval(Double(column) * width),
                    coreCount: coreCount
                )
            }
            accumulators[column]?.add(point)
        }
        var result = accumulators.map { $0?.result() }
        bridgeShortGaps(&result, maxGap: 1)
        return result
    }

    static func bridgeShortGaps(_ columns: inout [SeriesPoint?], maxGap: Int) {
        var index = 1
        while index < columns.count {
            guard columns[index] == nil, let previous = columns[index - 1] else {
                index += 1
                continue
            }
            var end = index
            while end < columns.count, columns[end] == nil { end += 1 }
            let length = end - index
            if end < columns.count, length <= maxGap {
                for fill in index..<end { columns[fill] = previous }
            }
            index = end
        }
    }
}

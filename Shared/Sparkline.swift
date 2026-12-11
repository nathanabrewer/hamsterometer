import SwiftUI

/// A minimal path-based line/area chart. Path shapes (rather than Canvas)
/// keep it usable inside widgets, which render a static snapshot of the view.
struct SparklineShape: Shape {
    /// Values in 0...1; nil breaks the line.
    var values: [Double?]
    var closed: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        let step = rect.width / CGFloat(values.count - 1)
        var runStart: CGPoint?
        var last: CGPoint?

        func finishRun() {
            guard closed, let start = runStart, let end = last else { return }
            path.addLine(to: CGPoint(x: end.x, y: rect.maxY))
            path.addLine(to: CGPoint(x: start.x, y: rect.maxY))
            path.closeSubpath()
        }

        for (index, value) in values.enumerated() {
            guard let value else {
                finishRun()
                runStart = nil
                last = nil
                continue
            }
            let point = CGPoint(
                x: rect.minX + CGFloat(index) * step,
                y: rect.maxY - CGFloat(max(0, min(1, value))) * rect.height
            )
            if runStart == nil {
                path.move(to: point)
                runStart = point
            } else {
                path.addLine(to: point)
            }
            last = point
        }
        finishRun()
        return path
    }
}

struct Sparkline: View {
    var values: [Double?]
    var color: Color
    var filled = true
    var lineWidth: CGFloat = 1.5

    var body: some View {
        ZStack {
            if filled {
                SparklineShape(values: values, closed: true).fill(color.opacity(0.18))
            }
            SparklineShape(values: values, closed: false)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}

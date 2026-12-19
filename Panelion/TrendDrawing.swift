import SwiftUI
import UIKit

enum TrendRenderer {
    case nativeCanvas, coreAnimation
}

struct ChartInk: Equatable {
    let rawValue: String

    var color: Color {
        if rawValue == "transparent" { return .clear }
        let rgb = UInt32(rawValue.dropFirst(), radix: 16) ?? 0
        return Color(
            red: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255
        )
    }

}

struct DrawingPoint: Equatable {
    let x: Double
    let y: Double
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

struct DrawingPath: Equatable {
    let points: [DrawingPoint]
    let ink: ChartInk
    var opacity = 1.0
    var width = 1.0
    var dash: [CGFloat] = []
    var filled = false
}

struct DrawingDot: Equatable {
    let point: DrawingPoint
    let ink: ChartInk
    let radius: Double
}

struct DrawingLabel: Equatable {
    let point: DrawingPoint
    let text: String
    var alignment: Alignment = .left
    var rotation: Double = 0

    enum Alignment {
        case left, right, center

        var anchor: UnitPoint {
            switch self {
            case .left: .leading
            case .right: .trailing
            case .center: .center
            }
        }
    }
}

enum DrawingLabelFont {
    static let pointSize: CGFloat = 12
    static let swiftUI = Font.system(size: pointSize)
    static var native: UIFont { .systemFont(ofSize: pointSize) }

    static func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: native]).width
    }
}

struct DrawingMarks: Equatable {
    var paths: [DrawingPath] = []
    var dots: [DrawingDot] = []
    var labels: [DrawingLabel] = []
}

struct TrendDrawing: Equatable {
    let width: Double
    let height: Double
    var plot = DrawingMarks()
    var cursor = DrawingMarks()

    init(size: CGSize) {
        width = size.width
        height = size.height
    }
}

struct TrendDrawingSurface: View {
    let renderer: TrendRenderer
    let drawing: TrendDrawing
    var panelID: Int? = nil

    var body: some View {
        switch renderer {
        case .nativeCanvas:
            NativeTrendCanvas(drawing: drawing)
        case .coreAnimation:
            LayerTrendView(drawing: drawing, panelID: panelID)
        }
    }
}

private struct NativeTrendCanvas: View {
    let drawing: TrendDrawing

    var body: some View {
        Canvas { context, _ in
            for item in drawing.plot.paths + drawing.cursor.paths {
                guard let first = item.points.first else { continue }
                var path = Path()
                path.move(to: first.cgPoint)
                for point in item.points.dropFirst() {
                    path.addLine(to: point.cgPoint)
                }
                let color = item.ink.color.opacity(item.opacity)
                if item.filled {
                    path.closeSubpath()
                    context.fill(path, with: .color(color))
                } else {
                    let stroke = StrokeStyle(lineWidth: item.width, lineCap: .round, lineJoin: .round, dash: item.dash)
                    context.stroke(path, with: .color(color), style: stroke)
                }
            }
            for dot in drawing.plot.dots + drawing.cursor.dots {
                let rect = CGRect(
                    x: dot.point.x - dot.radius, y: dot.point.y - dot.radius,
                    width: dot.radius * 2, height: dot.radius * 2
                )
                context.fill(Path(ellipseIn: rect), with: .color(dot.ink.color))
            }
            for label in drawing.plot.labels {
                let text = Text(label.text)
                    .font(DrawingLabelFont.swiftUI)
                    .foregroundStyle(GrafanaTheme.label)
                var labelContext = context
                labelContext.translateBy(x: label.point.x, y: label.point.y)
                labelContext.rotate(by: .degrees(label.rotation))
                labelContext.draw(text, at: .zero, anchor: label.alignment.anchor)
            }
        }
    }
}

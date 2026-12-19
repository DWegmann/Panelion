import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum TrendRenderer: String, CaseIterable, Identifiable {
    case swiftCharts, nativeCanvas, coreAnimation, webCanvas, webSVG

    var id: String { rawValue }
    var title: String {
        switch self {
        case .swiftCharts: "Swift Charts"
        case .nativeCanvas: "SwiftUI Canvas"
        case .coreAnimation: "Core Animation"
        case .webCanvas: "HTML Canvas"
        case .webSVG: "SVG"
        }
    }

    var description: String {
        switch self {
        case .swiftCharts: "Apple zeichnet Achsen und Datenmarken. VoiceOver kann das Diagramm erkunden."
        case .nativeCanvas: "Die App zeichnet Achsen, Kurven und Messpunkte direkt in SwiftUI."
        case .coreAnimation: "Native Zeichenebenen halten Achsen und Kurven fest. Der Cursor hat eine eigene Ebene."
        case .webCanvas: "WebKit zeichnet dieselben Formen auf einer lokalen HTML-Canvas."
        case .webSVG: "WebKit setzt Linien, Flächen und Text aus SVG-Vektorelementen zusammen."
        }
    }
}

struct ChartInk: Encodable, Equatable {
    let rawValue: String

    static let inset = ChartInk(rawValue: "#0E1418")
    static let grid = ChartInk(rawValue: "#26333B")
    static let secondary = ChartInk(rawValue: "#A3B8BD")
    static let mint = ChartInk(rawValue: "#66E3CC")
    static let violet = ChartInk(rawValue: "#B3A8FC")
    static let amber = ChartInk(rawValue: "#FFBD73")

    var color: Color {
        if rawValue == "transparent" { return .clear }
        let rgb = UInt32(rawValue.dropFirst(), radix: 16) ?? 0
        return Color(
            red: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255
        )
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }
}

struct TrendScale {
    let scenario: Scenario
    let range: Int

    var startHour: Int { 48 - range }
    var domain: ClosedRange<Double> { scenario == .climate ? 18...24 : 0...800 }
    var ticks: [Double] { scenario == .climate ? [18, 19.5, 21, 22.5, 24] : [0, 200, 400, 600, 800] }
    var shortTicks: [Double] { scenario == .climate ? [18, 21, 24] : ticks }
    var hours: [Double] { stride(from: startHour, through: 48, by: range / 4).map(Double.init) }
    var unit: String { scenario == .climate ? "°C" : "W" }

    func valueLabel(_ value: Double) -> String {
        LabData.number(value, digits: value == value.rounded() ? 0 : 1) + " " + unit
    }

    func hour(at offset: Double) -> Int {
        min(47, max(startHour, startHour + Int((offset * Double(range)).rounded(.down))))
    }
}

struct DrawingPoint: Encodable, Equatable {
    let x: Double
    let y: Double
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

struct DrawingPath: Encodable, Equatable {
    let points: [DrawingPoint]
    let ink: ChartInk
    var opacity = 1.0
    var width = 1.0
    var dash: [CGFloat] = []
    var filled = false
}

struct DrawingDot: Encodable, Equatable {
    let point: DrawingPoint
    let ink: ChartInk
    let radius: Double
}

struct DrawingLabel: Encodable, Equatable {
    let point: DrawingPoint
    let text: String
    var alignment: Alignment = .left
    var rotation: Double = 0

    enum Alignment: String, Encodable {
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

enum DrawingLabelFont: String, Encodable, Equatable {
    case laboratory, grafana

    var pointSize: CGFloat { self == .grafana ? 12 : 9 }

    var swiftUI: Font {
        self == .grafana ? .system(size: pointSize) : .system(size: pointSize, weight: .medium, design: .monospaced)
    }

    #if os(iOS)
    typealias NativeFont = UIFont
    #elseif os(macOS)
    typealias NativeFont = NSFont
    #endif

    var native: NativeFont {
        self == .grafana ? .systemFont(ofSize: pointSize) : .monospacedSystemFont(ofSize: pointSize, weight: .medium)
    }

    func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: native]).width
    }
}

struct DrawingMarks: Encodable, Equatable {
    var paths: [DrawingPath] = []
    var dots: [DrawingDot] = []
    var labels: [DrawingLabel] = []
}

struct TrendDrawing: Encodable, Equatable {
    let width: Double
    let height: Double
    var backdrop: ChartInk = .inset
    var labelInk: ChartInk = .secondary
    var labelFont: DrawingLabelFont = .laboratory
    var plot = DrawingMarks()
    var cursor = DrawingMarks()

    init(size: CGSize) {
        width = size.width
        height = size.height
    }
}

struct TrendDrawingLayout {
    let size: CGSize
    let scale: TrendScale
    let style: ChartStyle
    let series: [SeriesInfo]

    private var plots: [CGRect] {
        let width = max(1, size.width - 61)
        if style != .multiples {
            return [CGRect(x: 51, y: 7, width: width, height: max(1, size.height - 28))]
        }
        let rowHeight = max(1, (size.height - 22) / CGFloat(series.count))
        return series.indices.map { index in
            CGRect(x: 51, y: 18 + CGFloat(index) * rowHeight, width: width, height: max(1, rowHeight - 22))
        }
    }

    func selectedHour(at point: CGPoint) -> Int? {
        guard let plot = plots.first(where: { $0.contains(point) }) else { return nil }
        return scale.hour(at: (point.x - plot.minX) / plot.width)
    }

    func makeDrawing(points: [TrendPoint], selection: Int?) -> TrendDrawing {
        var scene = TrendDrawing(size: size)
        let grouped = Dictionary(grouping: points, by: \.series)
        for (index, plot) in plots.enumerated() {
            let isSeparate = style == .multiples
            let displayed = isSeparate ? [series[index]] : series
            let ticks = isSeparate ? scale.shortTicks : scale.ticks

            func x(_ hour: Double) -> Double {
                plot.minX + (hour - Double(scale.startHour)) / Double(scale.range) * plot.width
            }
            func y(_ value: Double) -> Double {
                let fraction = (value - scale.domain.lowerBound) / (scale.domain.upperBound - scale.domain.lowerBound)
                return plot.maxY - min(1, max(0, fraction)) * plot.height
            }
            func point(_ sample: TrendPoint) -> DrawingPoint {
                .init(x: x(Double(sample.hour) + 0.5), y: y(sample.value))
            }

            for tick in ticks {
                let row = y(tick)
                scene.plot.paths.append(.init(points: [.init(x: plot.minX, y: row), .init(x: plot.maxX, y: row)], ink: .grid))
                scene.plot.labels.append(.init(point: .init(x: plot.minX - 6, y: row), text: scale.valueLabel(tick), alignment: .right))
            }
            for hour in scale.hours {
                let column = x(hour)
                scene.plot.paths.append(.init(points: [.init(x: column, y: plot.minY), .init(x: column, y: plot.maxY)], ink: .grid, dash: [2, 4]))
                if index == plots.count - 1 {
                    let isFirst = hour == scale.hours.first
                    let isLast = hour == scale.hours.last
                    scene.plot.labels.append(.init(
                        point: .init(x: column, y: plot.maxY + 13),
                        text: LabData.timeLabel(Int(hour), range: scale.range),
                        alignment: isFirst ? .left : isLast ? .right : .center
                    ))
                }
            }

            if isSeparate {
                scene.plot.dots.append(.init(point: .init(x: 4, y: plot.minY - 12), ink: displayed[0].ink, radius: 3))
                scene.plot.labels.append(.init(point: .init(x: 11, y: plot.minY - 12), text: displayed[0].name))
            }

            if style == .area {
                for item in displayed {
                    let samples = (grouped[item.name] ?? []).map(point)
                    guard let first = samples.first, let last = samples.last else { continue }
                    let polygon = [.init(x: first.x, y: plot.maxY)] + samples + [.init(x: last.x, y: plot.maxY)]
                    scene.plot.paths.append(.init(points: polygon, ink: item.ink, opacity: scale.scenario == .climate ? 0.19 : 0.32, filled: true))
                }
            }

            for item in displayed {
                let samples = (grouped[item.name] ?? []).map(point)
                if style == .columns {
                    let half = plot.width / Double(scale.range) * 0.39
                    for sample in samples where sample.y < plot.maxY {
                        let polygon: [DrawingPoint] = [
                            .init(x: sample.x - half, y: plot.maxY),
                            .init(x: sample.x - half, y: sample.y),
                            .init(x: sample.x + half, y: sample.y),
                            .init(x: sample.x + half, y: plot.maxY)
                        ]
                        scene.plot.paths.append(.init(points: polygon, ink: item.ink, opacity: 0.84, filled: true))
                    }
                } else {
                    scene.plot.paths.append(.init(points: samples, ink: item.ink, width: isSeparate ? 1.65 : 2.15))
                }
            }

            if let selection {
                let column = x(Double(selection) + 0.5)
                scene.cursor.paths.append(.init(
                    points: [.init(x: column, y: plot.minY), .init(x: column, y: plot.maxY)],
                    ink: .secondary,
                    opacity: 0.6,
                    dash: [3, 3]
                ))
                for item in displayed {
                    if let sample = grouped[item.name]?.first(where: { $0.hour == selection }) {
                        scene.cursor.dots.append(.init(point: point(sample), ink: item.ink, radius: 3))
                    }
                }
            }
        }
        return scene
    }
}

struct DrawnTrendPlot: View {
    let renderer: TrendRenderer
    let scale: TrendScale
    let style: ChartStyle
    let series: [SeriesInfo]
    let points: [TrendPoint]
    @Binding var cursor: TrendCursorState

    private var selectedHour: Int? { cursor.visibleHour }

    var body: some View {
        GeometryReader { geometry in
            let layout = TrendDrawingLayout(size: geometry.size, scale: scale, style: style, series: series)
            let scene = layout.makeDrawing(points: points, selection: selectedHour)
            TrendDrawingSurface(renderer: renderer, drawing: scene)
            .allowsHitTesting(false)
            .overlay {
                Rectangle()
                    .fill(.clear)
                    .modifier(TrendPlotInteraction(cursor: $cursor, hourAt: layout.selectedHour(at:)))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(scale.scenario.title) · \(style.title) · \(renderer.title)")
        .accessibilityValue(selectedHour.map { LabData.timeLabel($0, range: scale.range) } ?? "Keine Stunde ausgewählt")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                cursor.pin(min(47, (selectedHour ?? scale.startHour - 1) + 1))
            case .decrement:
                cursor.pin(max(scale.startHour, (selectedHour ?? 48) - 1))
            @unknown default:
                break
            }
        }
        .accessibilityIdentifier("trend-\(renderer.id)")
    }
}

struct TrendDrawingSurface: View {
    let renderer: TrendRenderer
    let drawing: TrendDrawing
    var panelID: Int? = nil

    var body: some View {
        switch renderer {
        case .swiftCharts, .nativeCanvas:
            NativeTrendCanvas(drawing: drawing)
        case .coreAnimation:
            LayerTrendView(drawing: drawing, panelID: panelID)
        case .webCanvas, .webSVG:
            WebTrendView(drawing: drawing, renderer: renderer)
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
                    .font(drawing.labelFont.swiftUI)
                    .foregroundStyle(drawing.labelInk.color)
                var labelContext = context
                labelContext.translateBy(x: label.point.x, y: label.point.y)
                labelContext.rotate(by: .degrees(label.rotation))
                labelContext.draw(text, at: .zero, anchor: label.alignment.anchor)
            }
        }
    }
}

#if os(iOS)
private typealias WebViewRepresentable = UIViewRepresentable
#elseif os(macOS)
private typealias WebViewRepresentable = NSViewRepresentable
#endif

private struct WebTrendView: WebViewRepresentable {
    let drawing: TrendDrawing
    let renderer: TrendRenderer

    func makeCoordinator() -> Coordinator { Coordinator() }

    #if os(iOS)
    func makeUIView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.update(drawing, renderer: renderer, in: view) }
    #elseif os(macOS)
    func makeNSView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.update(drawing, renderer: renderer, in: view) }
    #endif

    private func makeWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        #if os(iOS)
        view.underPageBackgroundColor = UIColor(ChartInk.inset.color)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        #elseif os(macOS)
        view.underPageBackgroundColor = NSColor(ChartInk.inset.color)
        #endif
        view.navigationDelegate = coordinator
        view.loadHTMLString(Self.document, baseURL: nil)
        return view
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private struct Frame: Equatable {
            let drawing: TrendDrawing
            let renderer: TrendRenderer

            func matchesPlot(_ another: Frame) -> Bool {
                renderer == another.renderer && drawing.width == another.drawing.width && drawing.height == another.drawing.height
                    && drawing.labelInk == another.drawing.labelInk && drawing.backdrop == another.drawing.backdrop
                    && drawing.plot == another.drawing.plot
            }
        }

        private struct PaintUpdate: Encodable {
            let width: Double
            let height: Double
            let backdrop: ChartInk
            let labelInk: ChartInk
            let plot: DrawingMarks?
            let cursor: DrawingMarks

            init(_ drawing: TrendDrawing, includesPlot: Bool) {
                width = drawing.width
                height = drawing.height
                backdrop = drawing.backdrop
                labelInk = drawing.labelInk
                plot = includesPlot ? drawing.plot : nil
                cursor = drawing.cursor
            }
        }

        private var isReady = false
        private var pending: Frame?
        private var rendered: Frame?
        private var painting = false

        func update(_ drawing: TrendDrawing, renderer: TrendRenderer, in view: WKWebView) {
            pending = Frame(drawing: drawing, renderer: renderer)
            paint(in: view)
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            isReady = true
            rendered = nil
            paint(in: view)
        }

        func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
            isReady = false
            view.reload()
        }

        private func paint(in view: WKWebView) {
            guard isReady, !painting, let frame = pending, frame != rendered else { return }
            let update = PaintUpdate(frame.drawing, includesPlot: rendered?.matchesPlot(frame) != true)
            guard let data = try? JSONEncoder().encode(update),
                  let scene = try? JSONSerialization.jsonObject(with: data) else { return }
            painting = true
            view.callAsyncJavaScript(
                "paint(scene, useSVG)",
                arguments: ["scene": scene, "useSVG": frame.renderer == .webSVG],
                in: nil,
                in: .page
            ) { [weak self, weak view] result in
                guard let self, let view else { return }
                self.painting = false
                if case .success = result {
                    self.rendered = frame
                }
                // During a drag, only the newest waiting frame matters.
                if self.pending != frame {
                    self.paint(in: view)
                }
            }
        }
    }

    private static let document = """
    <!doctype html>
    <html lang="de">
    <meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
    <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
    <style>
      html, body { margin: 0; overflow: hidden; background: \(ChartInk.inset.rawValue); }
      canvas, svg { display: block; position: absolute; top: 0; left: 0; }
      [hidden] { display: none; }
    </style>
    <canvas id="canvas-plot" aria-hidden="true"></canvas>
    <canvas id="canvas-cursor" aria-hidden="true"></canvas>
    <svg aria-hidden="true" hidden><g id="svg-plot"></g><g id="svg-cursor"></g></svg>
    <script>
      const canvasPlot = document.querySelector('#canvas-plot');
      const canvasCursor = document.querySelector('#canvas-cursor');
      const svg = document.querySelector('svg');
      const svgPlot = document.querySelector('#svg-plot');
      const svgCursor = document.querySelector('#svg-cursor');
      const svgNS = 'http://www.w3.org/2000/svg';
      function paint(scene, useSVG) {
        document.body.style.backgroundColor = scene.backdrop;
        canvasPlot.hidden = useSVG;
        canvasCursor.hidden = useSVG;
        svg.toggleAttribute('hidden', !useSVG);
        if (useSVG) {
          if (scene.plot) {
            svg.setAttribute('width', scene.width);
            svg.setAttribute('height', scene.height);
            svg.setAttribute('viewBox', '0 0 ' + scene.width + ' ' + scene.height);
            paintSVG(svgPlot, scene.plot, scene);
          }
          paintSVG(svgCursor, scene.cursor, scene);
        } else {
          if (scene.plot) paintCanvas(canvasPlot, scene, scene.plot);
          paintCanvas(canvasCursor, scene, scene.cursor);
        }
      }

      function paintCanvas(canvas, scene, marks) {
        const ctx = canvas.getContext('2d');
        const dpr = window.devicePixelRatio || 1;
        const width = Math.max(1, Math.round(scene.width * dpr));
        const height = Math.max(1, Math.round(scene.height * dpr));
        if (canvas.width !== width || canvas.height !== height) {
          canvas.width = width;
          canvas.height = height;
        }
        canvas.style.width = scene.width + 'px';
        canvas.style.height = scene.height + 'px';
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
        ctx.clearRect(0, 0, scene.width, scene.height);
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        for (const path of marks.paths) {
          if (!path.points.length) continue;
          ctx.beginPath();
          const [first, ...rest] = path.points;
          ctx.moveTo(first.x, first.y);
          for (const point of rest) ctx.lineTo(point.x, point.y);
          ctx.globalAlpha = path.opacity;
          if (path.filled) {
            ctx.closePath();
            ctx.fillStyle = path.ink;
            ctx.fill();
          } else {
            ctx.strokeStyle = path.ink;
            ctx.lineWidth = path.width;
            ctx.setLineDash(path.dash);
            ctx.stroke();
          }
        }
        ctx.globalAlpha = 1;
        for (const dot of marks.dots) {
          ctx.beginPath();
          ctx.arc(dot.point.x, dot.point.y, dot.radius, 0, 2 * Math.PI);
          ctx.fillStyle = dot.ink;
          ctx.fill();
        }
        ctx.fillStyle = scene.labelInk;
        ctx.font = scene.labelFont === 'grafana' ? '12px system-ui, sans-serif' : '500 9px ui-monospace, monospace';
        ctx.textBaseline = 'middle';
        for (const label of marks.labels) {
          ctx.save();
          ctx.textAlign = label.alignment;
          ctx.translate(label.point.x, label.point.y);
          ctx.rotate(label.rotation * Math.PI / 180);
          ctx.fillText(label.text, 0, 0);
          ctx.restore();
        }
      }

      function svgElement(tag, attributes) {
        const element = document.createElementNS(svgNS, tag);
        for (const [name, value] of Object.entries(attributes)) element.setAttribute(name, value);
        return element;
      }

      function paintSVG(group, marks, scene) {
        const contents = document.createDocumentFragment();
        for (const path of marks.paths) {
          if (!path.points.length) continue;
          const positions = path.points.map(point => point.x + ',' + point.y).join(' ');
          const attributes = path.filled ? { fill: path.ink } : {
            fill: 'none',
            stroke: path.ink,
            'stroke-width': path.width,
            'stroke-dasharray': path.dash.join(' '),
            'stroke-linecap': 'round',
            'stroke-linejoin': 'round'
          };
          contents.append(svgElement(path.filled ? 'polygon' : 'polyline', {
            ...attributes, points: positions, opacity: path.opacity
          }));
        }
        for (const dot of marks.dots) {
          contents.append(svgElement('circle', {
            cx: dot.point.x, cy: dot.point.y, r: dot.radius, fill: dot.ink
          }));
        }
        const anchors = { left: 'start', right: 'end', center: 'middle' };
        const grafana = scene.labelFont === 'grafana';
        for (const label of marks.labels) {
          const text = svgElement('text', {
            x: label.point.x, y: label.point.y, 'text-anchor': anchors[label.alignment],
            transform: 'rotate(' + label.rotation + ' ' + label.point.x + ' ' + label.point.y + ')',
            'dominant-baseline': 'central', fill: scene.labelInk,
            'font-family': grafana ? 'system-ui, sans-serif' : 'ui-monospace, monospace',
            'font-size': grafana ? 12 : 9, 'font-weight': grafana ? 400 : 500
          });
          text.textContent = label.text;
          contents.append(text);
        }
        group.replaceChildren(contents);
      }
    </script>
    </html>
    """
}

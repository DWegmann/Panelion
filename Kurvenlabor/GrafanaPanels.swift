import Charts
#if canImport(UIKit)
import UIKit
#endif
import SwiftUI

enum GrafanaTheme {
    static let canvas = Color(red: 0.067, green: 0.071, blue: 0.090)
    static let panelInk = ChartInk(rawValue: "#181B1F")
    static let panel = panelInk.color
    static let border = Color.white.opacity(0.13)
    static let grid = Color.white.opacity(0.11)
    static let subdued = Color.white.opacity(0.63)
    static let gridInk = ChartInk(rawValue: "#2B2F33")
    static let labelInk = ChartInk(rawValue: "#CCCCDC")
    static let label = labelInk.color
    static let link = ChartInk(rawValue: "#6E9FFF").color
    static let legendHeader = ChartInk(rawValue: "#8AB8FF").color
    static let accent = Color(red: 1, green: 0.51, blue: 0.16)
    // Classic palette and dark hues adapted from @grafana/data. See THIRD_PARTY_NOTICES.md.
    static let palette = [
        "#73BF69", "#F2CC0C", "#5794F2", "#FF9830", "#F2495C", "#B877D9",
        "#37872D", "#E0B400", "#1F60C4", "#FA6400", "#C4162A", "#8F3BB8",
        "#C8F2C2", "#FFF899", "#C0D8FF", "#FFCB7D", "#FFA6B0", "#DEB6F2",
        "#447EBC", "#C15C17", "#890F02", "#0A437C", "#6D1F62", "#584477",
        "#B7DBAB", "#F4D598", "#70DBED", "#F9BA8F", "#F29191", "#82B5D8", "#E5A8E2", "#AEA2E0",
        "#629E51", "#E5AC0E", "#64B0C8", "#E0752D", "#BF1B00", "#0A50A1", "#962D82", "#614D93",
        "#9AC48A", "#F2C96D", "#65C5DB", "#F9934E", "#EA6460", "#5195CE", "#D683CE", "#806EB7",
        "#3F6833", "#967302", "#2F575E", "#99440A", "#58140C", "#052B51", "#511749", "#3F2B5B",
        "#E0F9D7", "#FCEACA", "#CFFAFF", "#F9E2D2", "#FCE2DE", "#BADFF4", "#F9D9F9", "#DEDAF7"
    ]

    static func color(_ name: String?, fallback: Int = 0) -> Color { ink(name, fallback: fallback).color }

    static func seriesInk(config: GrafanaJSON, name: String, index: Int) -> ChartInk {
        let mode = config.string("mode")
        if mode == "fixed" { return ink(config.string("fixedColor"), fallback: index) }
        if mode == "palette-classic-by-name" {
            func luminance(_ hex: String) -> Double {
                let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
                let channels = [16, 8, 0].map { shift -> Double in
                    let c = Double((value >> shift) & 255) / 255
                    return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
                }
                return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
            }
            let background = luminance("#181B1F")
            let colors = palette.filter { (luminance($0) + 0.05) / (background + 0.05) >= 3 }
            var hash: UInt32 = 5381
            for character in name.utf16.reversed() { hash = (hash &* 33) ^ UInt32(character) }
            return ChartInk(rawValue: colors[Int(hash % UInt32(colors.count))])
        }
        return ink(nil, fallback: index)
    }

    static func ink(_ name: String?, fallback: Int = 0) -> ChartInk {
        // Hues wie `getDarkHues()` in createVisualizationColors.ts (dunkles Theme),
        // danach die CSS-Namen, auf die Grafana über nativeColorNames zurückfällt.
        let known = [
            "green": "#73BF69", "yellow": "#FADE2A", "blue": "#5794F2", "orange": "#FF9830",
            "red": "#F2495C", "purple": "#B877D9",
            "super-light-red": "#FFA6B0", "light-red": "#FF7383", "semi-dark-red": "#E02F44", "dark-red": "#C4162A",
            "super-light-orange": "#FFCB7D", "light-orange": "#FFB357", "semi-dark-orange": "#FF780A", "dark-orange": "#FA6400",
            "super-light-yellow": "#FFF899", "light-yellow": "#FFEE52", "semi-dark-yellow": "#F2CC0C", "dark-yellow": "#E0B400",
            "super-light-green": "#C8F2C2", "light-green": "#96D98D", "semi-dark-green": "#56A64B", "dark-green": "#37872D",
            "super-light-blue": "#C0D8FF", "light-blue": "#8AB8FF", "semi-dark-blue": "#3274D9", "dark-blue": "#1F60C4",
            "super-light-purple": "#DEB6F2", "light-purple": "#CA95E5", "semi-dark-purple": "#A352CC", "dark-purple": "#8F3BB8",
            "gray": "#808080", "darkgray": "#A9A9A9", "dimgray": "#696969", "dimgrey": "#696969",
            "slategray": "#708090", "lightslategray": "#778899", "black": "#000000", "white": "#FFFFFF",
            "text": "#CCCCDC", "transparent": "#000000"
        ]
        let entry = name?.lowercased()
        if entry == "transparent" { return ChartInk(rawValue: "transparent") }
        let hex = entry.map { known[$0] ?? $0 } ?? palette[abs(fallback % palette.count)]
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : ""
        let full = digits.count == 3 ? digits.map { String(repeating: String($0), count: 2) }.joined() : digits
        guard full.count == 6, UInt32(full, radix: 16) != nil else {
            return ChartInk(rawValue: palette[abs(fallback % palette.count)])
        }
        return ChartInk(rawValue: "#" + full)
    }
}

struct GrafanaPanelCard: View {
    let panel: GrafanaPanel
    let frames: [GrafanaFrame]
    let time: GrafanaTimeRange?
    let loadData: (() -> Void)?
    let openOriginal: (() -> Void)?
    var liveStatus: GrafanaLivePanelStatus? = nil
    var timeZone: String? = nil
    var dashboardRange: GrafanaTimeRange? = nil
    var allowsComparison = true
    var dataRevision: UUID? = nil
    var cachedAt: Date? = nil
    var cacheIssue: String? = nil
    var preparedTrend: GrafanaTrendData? = nil
    var widgetStarred = false
    var toggleWidgetStar: (() -> Void)? = nil
    var openFullScreen: (() -> Void)? = nil
    var retry: (() -> Void)? = nil
    @State private var comparison: GrafanaComparisonRequest?

    var body: some View {
        VStack(alignment: .leading, spacing: liveStatus == nil ? 7 : 0) {
            HStack(spacing: 5) {
                Text(panel.title.isEmpty ? (panel.isText ? "" : panel.type) : panel.title)
                    .font(.system(size: 14, weight: liveStatus == nil ? .semibold : .medium))
                    .foregroundStyle(GrafanaTheme.label)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if let dashboardRange, let label = GrafanaLiveTime.panelTimeLabel(panel.liveQuery, dashboardRange: dashboardRange) {
                    Label(label, systemImage: "clock")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(GrafanaTheme.link)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.leading, 7)
                        .help(time?.label ?? label)
                        .accessibilityLabel(label)
                        .accessibilityIdentifier("grafana-panel-time-\(panel.id ?? 0)")
                }
                Spacer(minLength: 0)
                if let cachedAt {
                    let stamp = cachedAt.formatted(.dateTime.day().month(.twoDigits).hour().minute())
                    Label("Stand \(stamp)", systemImage: "clock")
                        .font(.caption2)
                        .foregroundStyle(retry == nil ? GrafanaTheme.subdued : LabColor.amber)
                        .lineLimit(1)
                        .accessibilityLabel("Gespeicherter Datenstand \(stamp)")
                        .accessibilityHint(cacheIssue ?? "")
                }
                if let retry {
                    Button(action: retry) {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(LabColor.amber)
                            .frame(width: 30, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Panel \(panel.title) erneut laden")
                    .accessibilityHint(cacheIssue ?? "Daten fehlen, sind veraltet oder unvollständig.")
                    .accessibilityIdentifier("grafana-panel-retry-\(panel.id ?? 0)")
                } else if let cacheIssue {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(LabColor.amber)
                        .accessibilityLabel(cacheIssue)
                } else if let liveStatus, case .partial = liveStatus {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(LabColor.amber)
                        .accessibilityLabel("Ein Teil der Abfragen konnte nicht geladen werden")
                }
                if let toggleWidgetStar {
                    Button(action: toggleWidgetStar) {
                        Image(systemName: widgetStarred ? "star.fill" : "star")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(widgetStarred ? Color.yellow : GrafanaTheme.subdued)
                            .frame(width: 34, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(widgetStarred ? "Graph aus Widget-Auswahl entfernen" : "Graph für Widget markieren")
                    .accessibilityValue(panel.title)
                    .accessibilityIdentifier("grafana-widget-star-\(panel.id ?? 0)")
                }
                if let openFullScreen {
                    Button(action: openFullScreen) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Vollbild für \(panel.title)")
                    .accessibilityIdentifier("grafana-fullscreen-\(panel.id ?? 0)")
                }
                if allowsComparison, ["timeseries", "graph"].contains(panel.type), !frames.isEmpty {
                    Button {
                        let series = GrafanaSeries.read(frames, panel: panel)
                        comparison = GrafanaComparisonRequest(model: GrafanaTrendData(series: series, frames: frames, time: time,
                                                                                     timeZone: timeZone, usesDashboardOptions: liveStatus != nil))
                    } label: {
                        if liveStatus == nil {
                            Label("Vergleichen", systemImage: "rectangle.split.2x1")
                        } else {
                            Image(systemName: "rectangle.split.2x1")
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityLabel("Darstellungen für \(panel.title) vergleichen")
                    .accessibilityIdentifier("grafana-compare-\(panel.id ?? 0)")
                }
                if !panel.isText, loadData != nil || openOriginal != nil {
                    Menu {
                        if let loadData {
                            Button("Panel-Daten-JSON laden", systemImage: "square.and.arrow.down", action: loadData)
                        }
                        if let openOriginal {
                            Button("Originalpanel öffnen", systemImage: "arrow.up.right.square", action: openOriginal)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 24)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel("Aktionen für \(panel.title)")
                }
            }
            .frame(height: liveStatus == nil ? nil : 24)

            if let openFullScreen {
                panelContent
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture(count: 2).onEnded { openFullScreen() })
            } else {
                panelContent
            }
        }
        .padding(.horizontal, liveStatus == nil ? 10 : 8)
        .padding(.vertical, liveStatus == nil ? 7 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(GrafanaTheme.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(GrafanaTheme.border)
                .allowsHitTesting(false)
        }
        .clipped()
        #if os(iOS)
        .fullScreenCover(item: $comparison, content: comparisonView)
        #else
        .sheet(item: $comparison, content: comparisonView)
        #endif
    }

    private var panelContent: some View {
        Group {
            if panel.isText {
                textContent
            } else if !panel.isSupported {
                message("Paneltyp „\(panel.type)“", action: openOriginal, title: "Original öffnen")
            } else if let liveStatus, case .loading = liveStatus {
                ProgressView().accessibilityLabel("Messwerte werden geladen")
            } else if let liveStatus, case .failed(let reason) = liveStatus {
                message(reason)
            } else if frames.isEmpty {
                message(
                    liveStatus == nil ? "Keine Messwerte im Export" : "Keine Messwerte im Zeitraum",
                    action: loadData,
                    title: "Panel-Daten laden"
                )
            } else {
                visualization
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func comparisonView(_ request: GrafanaComparisonRequest) -> some View {
        GrafanaTrendComparison(panel: panel, model: request.model, time: time, live: liveStatus != nil) { comparison = nil }
            .preferredColorScheme(.dark)
    }

    @ViewBuilder private var visualization: some View {
        switch panel.type {
        case "timeseries", "graph":
            let model = preparedTrend ?? GrafanaTrendData.prepare(panel: panel, frames: frames, time: time,
                                                                 timeZone: timeZone, usesDashboardOptions: liveStatus != nil)
            if model.series.isEmpty {
                message("Keine numerische Zeitreihe vorhanden")
            } else {
                GrafanaTrendView(model: model, panel: panel,
                                 renderer: liveStatus == nil ? .swiftCharts : .coreAnimation, dataRevision: dataRevision,
                                 preparesShapesInBackground: preparedTrend != nil)
            }
        case "barchart":
            GrafanaBarView(panel: panel, frames: frames, native: liveStatus != nil)
        case "stat", "gauge", "bargauge":
            GrafanaValueView(panel: panel, frames: frames, time: time, live: liveStatus != nil)
        case "table":
            GrafanaTableView(panel: panel, frames: frames)
        case "state-timeline":
            GrafanaTimelineView(panel: panel, frames: frames, time: time, timeZone: timeZone)
        default:
            EmptyView()
        }
    }

    private var textContent: some View {
        let raw = panel.options.string("content") ?? ""
        let plain = panel.options.string("mode") == "html"
            ? raw.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            : raw
        let formatted = try? AttributedString(markdown: plain, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return ScrollView {
            Text(formatted ?? AttributedString(plain))
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    private func message(_ description: String, action: (() -> Void)? = nil, title: String = "") -> some View {
        VStack(spacing: 4) {
            Text(description).font(.system(size: 11)).foregroundStyle(GrafanaTheme.subdued)
            if let action {
                Button(title, action: action).buttonStyle(.borderless).font(.system(size: 11))
            }
        }
        .multilineTextAlignment(.center)
    }
}

enum GrafanaLivePanelStatus {
    case loading, loaded, partial, failed(String)
}

struct GrafanaPoint: Identifiable {
    let id: Int
    let time: Date
    let value: Double
    let segment: Int
}

struct GrafanaSeries: Identifiable {
    struct Source: Hashable {
        let refID: String?
        let field: String
        let name: String
    }

    struct LegendKey: Hashable {
        let source: Source
        let comparison: Bool
        let occurrence: Int
    }

    let id: Int
    let legendKey: LegendKey
    let name: String
    let ink: ChartInk
    let style: GrafanaFieldStyle
    let points: [GrafanaPoint]
    let firstValue: Double?
    let lastValue: Double?
    let isTimeComparison: Bool

    var color: Color { ink.color }
    var mode: String { style.custom.string("drawStyle") ?? "line" }
    var interpolationName: String { style.custom.string("lineInterpolation") ?? "linear" }
    var showsPoints: Bool { style.custom.string("showPoints") == "always" }
    var defaultPointDiameter: Double { 3 + max(1, style.lineWidth) * 2 }
    var dotRadius: Double {
        let configured = style.custom.number("pointSize") ?? 0
        return min(100, configured >= max(1, style.lineWidth) ? configured : defaultPointDiameter) / 2
    }
    var dashes: [CGFloat] {
        if isTimeComparison { return [1, 5, 4, 5] }
        guard style.custom.object("lineStyle").string("fill") == "dash" else { return [] }
        // uPlot übernimmt das konfigurierte Dash-Muster (UPlotSeriesBuilder:
        // lineConfig.dash = lineStyle.dash) ohne DPR-Skalierung, d. h. die Werte
        // gelten als Backing-Store-Pixel. In Punkten entspricht das dem Wert geteilt
        // durch den Bildschirmmaßstab; auf 2x-Geräten entstehen so kurze Striche wie
        // in der Web-Darstellung statt langer Dash-Abschnitte.
        let configured = (style.custom.object("lineStyle")["dash"] as? [Any])?
            .compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
        let scale = GrafanaSeries.pixelScale
        // Ziel-Sichtbarkeiten in Punkten: uPlot-Werte sind Backing-Store-Pixel.
        let onTarget = CGFloat(configured.count == 2 ? configured[0] : 5) / scale
        let offTarget = CGFloat(configured.count == 2 ? configured[1] : 5) / scale
        // Swift Charts zeichnet LineMark-Linien mit runden Enden: jeder Strich
        // erscheint um lineWidth länger, die Lücke um genauso viel kürzer.
        // Kompensation, damit das sichtbare Muster dem Web entspricht.
        let lw = style.lineWidth
        return [max(0.5, onTarget - lw), offTarget + lw]
    }

    /// Maßstab des Bildschirms; uPlot-Dash-Werte sind Backing-Store-Pixel.
    static var pixelScale: CGFloat {
        #if canImport(UIKit)
        return UIScreen.main.scale
        #else
        return 1
        #endif
    }

    func point(at date: Date) -> GrafanaPoint? {
        points.first { $0.time == date }
    }

    var interpolation: InterpolationMethod {
        switch interpolationName {
        case "smooth": .monotone
        case "stepBefore": .stepStart
        case "stepAfter": .stepEnd
        default: .linear
        }
    }

    static func read(_ frames: [GrafanaFrame], panel: GrafanaPanel) -> [GrafanaSeries] {
        var currentColors: [Source: ChartInk] = [:]
        var occurrences: [LegendKey: Int] = [:]
        var series: [GrafanaSeries] = []
        let targetOrder = Dictionary(panel.liveQuery.targets.enumerated().compactMap { index, target in
            target.string("refId").map { ($0, index) }
        }, uniquingKeysWith: { first, _ in first })
        let orderedFrames = frames.enumerated().sorted { left, right in
            if left.element.isTimeComparison != right.element.isTimeComparison { return !left.element.isTimeComparison }
            let leftRef = left.element.fields.first(where: { $0.type != "time" })?.refID
            let rightRef = right.element.fields.first(where: { $0.type != "time" })?.refID
            let leftOrder = leftRef.flatMap { targetOrder[$0] } ?? Int.max
            let rightOrder = rightRef.flatMap { targetOrder[$0] } ?? Int.max
            return leftOrder == rightOrder ? left.offset < right.offset : leftOrder < rightOrder
        }
        for (_, frame) in orderedFrames {
            guard let time = frame.fields.first(where: { $0.type == "time" }) else { continue }
            let dates = time.values.map(\.date)
            for field in frame.fields where field.type == "number" {
                let style = panel.style(for: field)
                guard style.showsInChart else { continue }
                let spansNulls = style.custom["spanNulls"] as? Bool == true
                var segment = 0
                let points = zip(dates, field.values).enumerated().compactMap { index, pair -> GrafanaPoint? in
                    guard let time = pair.0, let value = pair.1.number else {
                        if !spansNulls { segment += 1 }
                        return nil
                    }
                    return .init(id: index, time: time, value: value, segment: segment)
                }
                guard !points.isEmpty else { continue }
                let source = Source(refID: field.refID, field: field.name, name: field.seriesName)
                let baseKey = LegendKey(source: source, comparison: frame.isTimeComparison, occurrence: 0)
                let occurrence = occurrences[baseKey, default: 0]
                occurrences[baseKey] = occurrence + 1
                let key = LegendKey(source: source, comparison: frame.isTimeComparison, occurrence: occurrence)
                let name = style.name(for: field)
                let defaultInk = GrafanaTheme.seriesInk(config: style.config.object("color"), name: name, index: series.count)
                if !frame.isTimeComparison { currentColors[source] = currentColors[source] ?? defaultInk }
                series.append(.init(id: series.count, legendKey: key,
                                    name: frame.isTimeComparison ? name + " (comparison)" : name,
                                    ink: frame.isTimeComparison ? currentColors[source] ?? defaultInk : defaultInk,
                                    style: style, points: points, firstValue: field.values.first?.number,
                                    lastValue: field.values.last?.number, isTimeComparison: frame.isTimeComparison))
            }
        }
        return series
    }
}

private enum GrafanaLegendCalculation: String, Identifiable {
    case first, firstNotNull, last, lastNotNull, min, max, mean, sum, diff, diffperc

    var id: String { rawValue }
    var title: String {
        switch self {
        case .first: "First"
        case .firstNotNull: "First *"
        case .last: "Last"
        case .lastNotNull: "Last *"
        case .min: "Min"
        case .max: "Max"
        case .mean: "Mean"
        case .sum: "Total"
        case .diff: "Difference"
        case .diffperc: "Difference percent"
        }
    }

    func value(for series: GrafanaSeries) -> Double? {
        let start = series.points.first?.value
        let end = series.points.last?.value
        switch self {
        case .first: return series.firstValue
        case .last: return series.lastValue
        case .firstNotNull: return start
        case .lastNotNull: return end
        case .min: return series.points.map(\.value).min()
        case .max: return series.points.map(\.value).max()
        case .mean: return series.points.reduce(0) { $0 + $1.value } / Double(Swift.max(1, series.points.count))
        case .sum: return series.points.reduce(0) { $0 + $1.value }
        case .diff: return start.flatMap { first in end.map { $0 - first } }
        case .diffperc:
            guard let start, let end, start != 0 else { return nil }
            return (end - start) / abs(start)
        }
    }

    func label(for series: GrafanaSeries) -> String {
        let value = value(for: series)
        guard let value, value.isFinite else { return "–" }
        if self == .diffperc {
            let digits = Int(Swift.max(0, Swift.min(8, series.style.config.number("decimals") ?? 2)))
            return (value * 100).formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
                .grouping(.never).precision(.fractionLength(digits))) + "%"
        }
        return series.style.chartLabel(value)
    }
}

private struct GrafanaLegendFlow: Layout {
    var trailing = false
    private let rowHeight: CGFloat = 23
    private let spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + spacing }
        let height = positions(subviews, width: width).last.map { $0.minY + rowHeight } ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rects = positions(subviews, width: bounds.width)
        let rowWidths = trailing ? rects.reduce(into: [CGFloat: CGFloat]()) { $0[$1.minY] = $1.maxX } : [:]
        for (view, rect) in zip(subviews, rects) {
            let offset = rowWidths[rect.minY].map { bounds.width - $0 } ?? 0
            view.place(at: CGPoint(x: bounds.minX + rect.minX + offset, y: bounds.minY + rect.midY),
                       anchor: .leading, proposal: ProposedViewSize(width: rect.width, height: rowHeight))
        }
    }

    private func positions(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        return subviews.map { view in
            let itemWidth = min(width, view.sizeThatFits(.unspecified).width)
            if x > 0, x + itemWidth > width {
                x = 0
                y += rowHeight
            }
            defer { x += itemWidth + spacing }
            return CGRect(x: x, y: y, width: itemWidth, height: rowHeight)
        }
    }
}

private struct GrafanaTrendView: View {
    let model: GrafanaTrendData
    let panel: GrafanaPanel
    var renderer: TrendRenderer = .swiftCharts
    var form: GrafanaTrendForm = .original
    var focusID: Int?
    var sharedCursor: Binding<TrendCursorState>?
    var dataRevision: UUID?
    var preparesShapesInBackground = false
    @Environment(\.displayScale) private var displayScale
    @State private var localCursor = TrendCursorState()
    @State private var cachedPlot: CachedPlot?
    @State private var listLegendHeight: CGFloat = 32
    @State private var isolation: Isolation?

    private struct Isolation {
        let key: GrafanaSeries.LegendKey
        let revision: UUID?
        let model: GrafanaTrendData
    }

    private struct PlotKey: Equatable {
        let size: CGSize
        let form: GrafanaTrendForm
        let focusID: Int?
        let revision: UUID?
        let displayScale: CGFloat
    }

    private struct CachedPlot {
        let key: PlotKey
        let marks: DrawingMarks
    }

    private var cursor: Binding<TrendCursorState> { sharedCursor ?? $localCursor }
    private var selection: Date? { model.time(at: cursor.wrappedValue.visibleHour) }
    private var isolatedLine: GrafanaSeries? { model.series.first { $0.legendKey == isolation?.key } }
    private var visibleID: Int? { focusID ?? isolatedLine?.id }
    private var series: [GrafanaSeries] { visibleID.map { id in model.series.filter { $0.id == id } } ?? model.series }
    private var chartModel: GrafanaTrendData {
        guard let isolation, let isolatedLine else { return model }
        return isolation.revision == dataRevision ? isolation.model : model.isolating(isolatedLine)
    }

    var body: some View {
        content
            .onChange(of: dataRevision) { _, revision in
                isolation = isolatedLine.map { Isolation(key: $0.legendKey, revision: revision, model: model.isolating($0)) }
            }
    }

    @ViewBuilder private var content: some View {
        if sharedCursor != nil || legendOptions["showLegend"] as? Bool == false {
            chart
        } else if legendOptions.string("placement") == "right" {
            GeometryReader { geometry in
                if geometry.size.width < 600 {
                    chartWithBottomLegend
                } else {
                    let width = min(geometry.size.width * 0.6, preferredRightLegendWidth)
                    HStack(spacing: 0) {
                        chart.frame(width: max(0, geometry.size.width - width))
                        rightLegend.frame(width: width)
                    }
                }
            }
        } else {
            chartWithBottomLegend
        }
    }

    private var legendOptions: GrafanaJSON { panel.options.object("legend") }
    private var legendCalculations: [GrafanaLegendCalculation] {
        (legendOptions["calcs"] as? [String] ?? []).compactMap(GrafanaLegendCalculation.init(rawValue:))
    }

    private var legendSort: GrafanaLegendCalculation? {
        guard let name = legendOptions.string("sortBy") else { return nil }
        return legendCalculations.first { $0.title == name || $0.rawValue == name }
    }

    private var preferredRightLegendWidth: CGFloat {
        if let configured = legendOptions.number("width"), configured > 0 { return configured }
        let nameWidth = model.series.filter { $0.style.showsInLegend }
            .map { DrawingLabelFont.grafana.width(of: $0.name) }.max() ?? 0
        let columnWidth = CGFloat(legendCalculations.count) * 70
        let padding: CGFloat = legendOptions.string("displayMode") == "table" ? 48 : 40
        return max(120, ceil(nameWidth) + columnWidth + padding)
    }

    @ViewBuilder private var rightLegend: some View {
        if legendOptions.string("displayMode") == "table" {
            legendTable.padding(.top, 8)
        } else {
            ScrollView {
                legendList(legendSeries, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
        }
    }

    private var legendSeries: [GrafanaSeries] {
        let lines = model.series.filter { $0.style.showsInLegend }
        let descending = legendOptions["sortDesc"] as? Bool == true
        switch legendOptions.string("sortBy") {
        case "Name":
            return lines.sorted {
                let comparison = $0.name.localizedStandardCompare($1.name)
                return descending ? comparison == .orderedDescending : comparison == .orderedAscending
            }
        default:
            guard let calculation = legendSort else { return lines }
            let values = lines.map { ($0, calculation.value(for: $0)) }
            return values.sorted {
                let left = $0.1 ?? -.infinity
                let right = $1.1 ?? -.infinity
                if left == right { return $0.0.id < $1.0.id }
                return descending ? left > right : left < right
            }.map { $0.0 }
        }
    }

    private var chartWithBottomLegend: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                chart
                if legendOptions.string("displayMode") == "table" {
                    let rows = CGFloat(legendSeries.count + 1)
                    let maximumHeight = (max(0, geometry.size.height - 8) * 0.35).rounded(.down)
                    legendTable.frame(height: min(maximumHeight, rows * 24))
                } else {
                    let lines = legendSeries
                    let left = lines.filter { !model.usesRightAxis($0) }
                    let right = lines.filter { model.usesRightAxis($0) }
                    ScrollView {
                        Group {
                            if !right.isEmpty && (!left.isEmpty || cursor.wrappedValue.pinnedHour != nil) {
                                ViewThatFits(in: .horizontal) {
                                    HStack(alignment: .top, spacing: 10) {
                                        legendList(left).fixedSize(horizontal: true, vertical: false)
                                        Spacer(minLength: 0)
                                        legendList(right, trailing: true).fixedSize(horizontal: true, vertical: false)
                                    }
                                    VStack(spacing: 15) {
                                        legendList(left)
                                        legendList(right, trailing: true)
                                    }
                                }
                            } else if !right.isEmpty {
                                legendList(right, trailing: true)
                            } else {
                                legendList(left)
                            }
                        }
                        .padding(.vertical, 4.5)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listLegendHeight = $0 }
                    }
                    .frame(height: min(geometry.size.height * 0.35, listLegendHeight))
                }
            }
        }
    }

    private func legendList(_ lines: [GrafanaSeries], trailing: Bool = false, vertical: Bool = false) -> some View {
        let pinnedTime = model.time(at: cursor.wrappedValue.pinnedHour)
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(GrafanaLegendFlow(trailing: trailing))
        return layout {
            ForEach(lines) { line in
                let values = pinnedTime.flatMap { line.point(at: $0) }.map { [line.style.chartLabel($0.value)] }
                    ?? legendCalculations.map { "\($0.title): \($0.label(for: line))" }
                legendButton(line) { legendEntry(line, values: values).padding(.horizontal, 4) }
            }
            if !trailing { resetSelection }
        }
    }

    private var legendTable: some View {
        let calculations = legendCalculations
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    Text("Name")
                    if legendOptions.string("sortBy") == "Name" {
                        Image(systemName: legendOptions["sortDesc"] as? Bool == true ? "chevron.down" : "chevron.up")
                            .font(.system(size: 7))
                    }
                }
                .padding(.leading, 30)
                Spacer(minLength: 0)
                resetSelection
                ForEach(calculations) { calculation in
                    let direction = legendOptions["sortDesc"] as? Bool == true ? "chevron.down" : "chevron.up"
                    legendCell(calculation.title, header: true, sortDirection: legendSort == calculation ? direction : nil,
                               width: calculation == .diffperc ? 110 : 64)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(GrafanaTheme.legendHeader)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .overlay(alignment: .bottom) { Rectangle().fill(GrafanaTheme.gridInk.color).frame(height: 1) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(legendSeries) { line in
                        legendButton(line) {
                            HStack(spacing: 6) {
                                legendEntry(line)
                                Spacer(minLength: 4)
                                ForEach(calculations) { calculation in
                                    legendCell(calculation.label(for: line), width: calculation == .diffperc ? 110 : 64)
                                }
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                        }
                        .overlay(alignment: .bottom) { Rectangle().fill(GrafanaTheme.gridInk.color).frame(height: 1) }
                    }
                }
            }
        }
    }

    private func legendButton<Label: View>(_ line: GrafanaSeries, @ViewBuilder label: () -> Label) -> some View {
        let selected = isolatedLine?.id == line.id
        return Button {
            isolation = selected ? nil : Isolation(key: line.legendKey, revision: dataRevision, model: model.isolating(line))
        } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isolatedLine != nil && !selected ? 0.45 : 1)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityHint(selected ? "Alle Messreihen anzeigen" : "Nur diese Messreihe anzeigen")
        .accessibilityIdentifier("grafana-legend-series-\(line.id)")
    }

    private func legendCell(_ text: String, header: Bool = false, sortDirection: String? = nil, width: CGFloat = 64) -> some View {
        HStack(spacing: 3) {
            Text(text)
                .font(.system(size: 12, weight: header ? .medium : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let sortDirection {
                Image(systemName: sortDirection).font(.system(size: 7))
            }
        }
        .foregroundStyle(header ? GrafanaTheme.legendHeader : GrafanaTheme.label)
        .frame(width: width, alignment: .trailing)
    }

    private func legendEntry(_ line: GrafanaSeries, values: [String] = []) -> some View {
        HStack(spacing: 8) {
            // Die Web-Legende zeigt für gestrichelte Serien zwei kurze Striche
            // (je 6 Punkte breit, 2 Punkte Abstand) statt eines vollen Pills.
            Group {
                if line.style.custom.object("lineStyle").string("fill") == "dash" {
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 1).fill(line.color).frame(width: 6, height: 4)
                        RoundedRectangle(cornerRadius: 1).fill(line.color).frame(width: 6, height: 4)
                    }
                } else {
                    Capsule().fill(line.color).frame(width: 14, height: 4)
                }
            }
            .accessibilityHidden(true)
            Text(line.name)
            if model.usesRightAxis(line) {
                Text("(right y-axis)").foregroundStyle(GrafanaTheme.label.opacity(0.65))
            }
            if !values.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        Text(value)
                    }
                }
                .padding(.leading, 8)
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(GrafanaTheme.label)
        .lineLimit(1)
        .fixedSize(horizontal: !values.isEmpty, vertical: false)
        .frame(maxWidth: values.isEmpty ? nil : .infinity, alignment: .leading)
        .clipped()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var resetSelection: some View {
        if cursor.wrappedValue.pinnedHour != nil {
            Button { cursor.wrappedValue.pin(nil) } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Messwertauswahl zurücksetzen")
        }
    }

    @ViewBuilder private var chart: some View {
        if renderer == .swiftCharts {
            swiftChart
        } else {
            drawnChart
        }
    }

    private var swiftChart: some View {
        let model = chartModel
        let style = model.axisStyle
        return Chart {
            ForEach(series) { line in
                ForEach(line.points) { point in
                    marks(line, point: point)
                }
            }
            ForEach(Array(model.thresholds.enumerated()), id: \.offset) { _, step in
                RuleMark(y: .value("Schwelle", step.value))
                    .foregroundStyle(step.ink.color.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: step.dash))
            }
            if let selection {
                RuleMark(x: .value("Auswahl", selection))
                    .foregroundStyle(GrafanaTheme.subdued)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ForEach(series) { line in
                    if let point = line.point(at: selection) {
                        PointMark(x: .value("Zeit", point.time), y: .value("Wert", point.value))
                            .foregroundStyle(line.color).symbolSize(28)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: model.xDomain)
        .chartYScale(domain: model.yDomain)
        .chartYAxis {
            if model.showsYAxis {
                AxisMarks(position: model.rightAxis ? .trailing : .leading, values: model.yTicks) { mark in
                    AxisGridLine().foregroundStyle(GrafanaTheme.grid)
                    if let number = mark.as(Double.self), let style {
                        AxisValueLabel { Text(style.label(.number(number))).font(.system(size: 9)).foregroundStyle(GrafanaTheme.subdued) }
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: model.xTicks) { tick in
                AxisGridLine().foregroundStyle(GrafanaTheme.grid)
                if let date = tick.as(Date.self) {
                    AxisValueLabel {
                        Text(model.axisLabel(at: date))
                            .font(.system(size: 9))
                            .foregroundStyle(GrafanaTheme.subdued)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    interaction(frame: frame, cursorX: selection.flatMap { proxy.position(forX: $0) }.map { $0 + frame.minX }) { point in
                        guard let date = proxy.value(atX: point.x, as: Date.self) else { return nil }
                        return model.nearestIndex(to: date)
                    }
                }
            }
        }
    }

    private var drawnChart: some View {
        GeometryReader { geometry in
            let layout = GrafanaRenderSignposts.measure("Chart layout", panelID: panel.id) {
                GrafanaDrawingLayout(size: geometry.size, model: chartModel, displayScale: displayScale)
            }
            let key = PlotKey(size: geometry.size, form: form, focusID: visibleID, revision: dataRevision, displayScale: displayScale)
            let plot = cachedPlot?.key == key ? cachedPlot?.marks : nil
            let marks = plot ?? initialPlot(in: layout)
            let drawing = drawing(in: layout, plot: marks)
            let cursorX: CGFloat? = selection.map { CGFloat(layout.x($0)) }
            ZStack(alignment: .topLeading) {
                TrendDrawingSurface(renderer: renderer, drawing: drawing, panelID: panel.id)
                    .allowsHitTesting(false)
                interaction(frame: layout.plot, cursorX: cursorX, reportsBounds: !preparesShapesInBackground || plot != nil,
                            indexAt: layout.index(at:))
            }
            .task(id: key) {
                guard cachedPlot?.key != key, !Task.isCancelled else { return }
                if preparesShapesInBackground {
                    let result = await GrafanaTrendShapeWorker.shared.completePlot(
                        in: layout, series: series, form: form, axes: marks, panelID: panel.id)
                    guard let result, !Task.isCancelled else { return }
                    cachedPlot = CachedPlot(key: key, marks: result)
                } else {
                    cachedPlot = CachedPlot(key: key, marks: marks)
                }
            }
        }
        .accessibilityLabel("\(panel.title), \(renderer.title), \(form.title)")
        .accessibilityValue(selection.map { model.label(at: $0) } ?? "Keine Zeit ausgewählt")
        .accessibilityAdjustableAction { direction in
            guard !model.times.isEmpty else { return }
            switch direction {
            case .increment:
                cursor.wrappedValue.pin(min(model.times.count - 1, (cursor.wrappedValue.visibleHour ?? -1) + 1))
            case .decrement:
                cursor.wrappedValue.pin(max(0, (cursor.wrappedValue.visibleHour ?? model.times.count) - 1))
            @unknown default:
                break
            }
        }
    }

    private func initialPlot(in layout: GrafanaDrawingLayout) -> DrawingMarks {
        if preparesShapesInBackground { return layout.axisMarks() }
        return GrafanaRenderSignposts.measure("Build chart shapes", panelID: panel.id) {
            layout.plotMarks(series: series, form: form)
        }
    }

    private func drawing(in layout: GrafanaDrawingLayout, plot: DrawingMarks) -> TrendDrawing {
        var result = TrendDrawing(size: layout.size)
        result.backdrop = GrafanaTheme.panelInk
        result.labelInk = GrafanaTheme.labelInk
        result.labelFont = .grafana
        result.plot = plot
        result.cursor = layout.cursorMarks(series: series, selection: selection, form: form)
        return result
    }

    @ViewBuilder private func interaction(frame: CGRect, cursorX: CGFloat?, reportsBounds: Bool = true,
                                         indexAt: @escaping (CGPoint) -> Int?) -> some View {
        Rectangle()
            .fill(.clear)
            .frame(width: frame.width, height: frame.height)
            .anchorPreference(key: GrafanaPlotBounds.self, value: .bounds) { reportsBounds ? $0 : nil }
            .modifier(TrendPlotInteraction(cursor: cursor, hourAt: indexAt, allowsDragging: false))
            .position(x: frame.midX, y: frame.midY)

        if let selection, let cursorX, sharedCursor != nil || panel.options.object("tooltip").string("mode") != "none" {
            let width = min(228, max(1, frame.width * 0.72))
            let right = cursorX + 10
            let left = cursorX - width - 10
            let x = right + width <= frame.maxX ? right : max(frame.minX, left)
            let readings = series.compactMap { line in
                line.point(at: selection).map { GrafanaTooltipReading(id: line.id, name: line.name, color: line.color,
                                                                    value: line.style.chartLabel($0.value)) }
            }
            GrafanaTrendTooltip(time: selection, readings: readings, availableHeight: frame.height, cursor: cursor)
                .frame(width: width)
                .offset(x: x, y: frame.minY + 5)
                .allowsHitTesting(cursor.wrappedValue.pinnedHour != nil && !cursor.wrappedValue.isPreviewing)
        }
    }

    @ChartContentBuilder
    private func marks(_ line: GrafanaSeries, point: GrafanaPoint) -> some ChartContent {
        let group = "\(line.id)-\(point.segment)"
        if form.drawsBars(in: line) {
            if let bounds = model.bar(for: point, in: line) {
                RectangleMark(
                    xStart: .value("Ab", bounds.time.lowerBound), xEnd: .value("Bis", bounds.time.upperBound),
                    yStart: .value("Basis", bounds.value.lowerBound), yEnd: .value("Wert", bounds.value.upperBound)
                )
                .foregroundStyle(line.color.opacity(line.style.opacity > 0 ? line.style.opacity : 0.85))
            }
        } else {
            let opacity = form.fillOpacity(in: line)
            if opacity > 0, form.drawsLine(in: line) {
                AreaMark(x: .value("Zeit", point.time), yStart: .value("Basis", model.yDomain.lowerBound),
                         yEnd: .value("Wert", point.value), series: .value("Reihe", group))
                    .interpolationMethod(line.interpolation)
                    .foregroundStyle(line.color.opacity(opacity))
            }
            if form.drawsLine(in: line) {
                LineMark(x: .value("Zeit", point.time), y: .value("Wert", point.value), series: .value("Reihe", group))
                    .interpolationMethod(line.interpolation)
                    .foregroundStyle(line.color)
                    // lineCap .butt wie Canvas/uPlot: runde Enden würden bei
                    // gestrichelten Linien jeden Strich um lineWidth verlängern.
                    .lineStyle(StrokeStyle(lineWidth: line.style.lineWidth, lineCap: .butt, lineJoin: .round, dash: line.dashes))
            }
            if form.drawsDots(in: line) {
                PointMark(x: .value("Zeit", point.time), y: .value("Wert", point.value))
                    .foregroundStyle(line.color)
                    .symbolSize(line.dotRadius * line.dotRadius * .pi)
            }
        }
    }

}

private struct GrafanaTooltipReading: Identifiable {
    let id: Int
    let name: String
    let color: Color
    let value: String
}

private struct GrafanaTrendTooltip: View {
    let time: Date
    let readings: [GrafanaTooltipReading]
    let availableHeight: CGFloat
    @Binding var cursor: TrendCursorState

    private var pinned: Bool { cursor.pinnedHour != nil && !cursor.isPreviewing }
    private var rowLimit: Int { max(1, min(7, Int((availableHeight - 38) / 17))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(time.formatted(.dateTime.day().month().hour().minute()))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                Spacer(minLength: 0)
                if pinned {
                    Button {
                        cursor.pin(nil)
                    } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Messwertauswahl lösen")
                }
            }
            Divider().overlay(GrafanaTheme.border)
            if readings.isEmpty {
                Text("Keine Messwerte").foregroundStyle(GrafanaTheme.subdued)
            } else if pinned && readings.count > rowLimit {
                ScrollView {
                    VStack(spacing: 3) { ForEach(readings, content: row) }
                }
                .frame(height: CGFloat(rowLimit) * 17)
            } else {
                ForEach(readings.prefix(rowLimit), content: row)
                if readings.count > rowLimit {
                    Text("+ \(readings.count - rowLimit) weitere").foregroundStyle(GrafanaTheme.subdued)
                }
            }
        }
        .font(.system(size: 10))
        .padding(8)
        .background(GrafanaTheme.canvas, in: RoundedRectangle(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(GrafanaTheme.border) }
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
        .fixedSize(horizontal: false, vertical: true)
        .allowsHitTesting(pinned)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("grafana-hover-values")
    }

    private func row(_ reading: GrafanaTooltipReading) -> some View {
        HStack(spacing: 5) {
            Circle().fill(reading.color).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(reading.name).lineLimit(1)
            Spacer(minLength: 0)
            Text(reading.value).monospacedDigit().fixedSize()
        }
        .frame(minHeight: 14)
        .accessibilityElement(children: .combine)
    }
}

private struct GrafanaComparisonRequest: Identifiable {
    let id = UUID()
    let model: GrafanaTrendData
}

private struct GrafanaTrendComparison: View {
    let panel: GrafanaPanel
    let model: GrafanaTrendData
    let time: GrafanaTimeRange?
    let live: Bool
    let close: () -> Void

    @State private var leftRenderer: TrendRenderer = .swiftCharts
    @State private var rightRenderer: TrendRenderer = .webSVG
    @State private var leftForm: GrafanaTrendForm = .original
    @State private var rightForm: GrafanaTrendForm = .areas
    @State private var focusID: Int?
    @State private var cursor = TrendCursorState()

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if model.series.isEmpty {
                        ContentUnavailableView("Keine numerische Zeitreihe vorhanden", systemImage: "chart.xyaxis.line")
                    } else {
                        let columns = geometry.size.width >= 715 ? 2 : 1
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                            card("A", renderer: $leftRenderer, form: $leftForm)
                            card("B", renderer: $rightRenderer, form: $rightForm)
                        }
                        legend
                    }
                }
                .frame(maxWidth: 1400)
                .padding(17)
                .frame(maxWidth: .infinity)
            }
        }
        .background(GrafanaTheme.canvas)
        .foregroundStyle(.white)
        .tint(GrafanaTheme.accent)
        #if os(macOS)
        .frame(minWidth: 760, idealWidth: 1080, minHeight: 540, idealHeight: 700)
        #endif
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Zurück zum Dashboard", systemImage: "chevron.left", action: close)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("grafana-compare-close")
                Spacer()
                if model.series.count > 1 {
                    Menu {
                        Picker("Sichtbare Messreihe", selection: $focusID) {
                            Text("Alle Reihen").tag(nil as Int?)
                            ForEach(model.series) { line in Text(line.name).tag(Optional(line.id)) }
                        }
                    } label: {
                        Label(focusID.flatMap { id in model.series.first { $0.id == id }?.name } ?? "Alle Reihen",
                              systemImage: "line.3.horizontal.decrease")
                            .lineLimit(1)
                    }
                    .accessibilityIdentifier("grafana-compare-series")
                }
            }
            .font(.system(size: 13, weight: .semibold))
            Text(panel.title)
                .font(.system(size: 27, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if let time {
                Text(time.label).font(.system(size: 12, design: .monospaced)).foregroundStyle(GrafanaTheme.subdued)
            }
        }
    }

    private func card(_ slot: String, renderer: Binding<TrendRenderer>, form: Binding<GrafanaTrendForm>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ansicht \(slot)")
                .font(.system(size: 14, weight: .semibold))
            HStack(spacing: 8) {
                if !live {
                    Menu {
                        Picker("Zeichenverfahren", selection: renderer) {
                            ForEach(TrendRenderer.allCases) { method in Text(method.title).tag(method) }
                        }
                    } label: {
                        comparisonMenuLabel(renderer.wrappedValue.title)
                    }
                    .accessibilityLabel("Zeichenverfahren für Ansicht \(slot)")
                    .accessibilityValue(renderer.wrappedValue.title)
                    .accessibilityIdentifier("grafana-compare-renderer-\(slot)")
                }

                Menu {
                    Picker("Diagrammform", selection: form) {
                        ForEach(GrafanaTrendForm.allCases) { shape in Text(shape.title).tag(shape) }
                    }
                } label: {
                    comparisonMenuLabel(form.wrappedValue.title)
                }
                .accessibilityLabel("Diagrammform für Ansicht \(slot)")
                .accessibilityValue(form.wrappedValue.title)
                .accessibilityIdentifier("grafana-compare-form-\(slot)")
            }
            .font(.system(size: 12, weight: .semibold))
            GrafanaTrendView(model: model, panel: panel, renderer: live ? .coreAnimation : renderer.wrappedValue, form: form.wrappedValue,
                             focusID: focusID, sharedCursor: $cursor)
                .frame(height: 285)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GrafanaTheme.panel, in: RoundedRectangle(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(GrafanaTheme.border).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ansicht \(slot)")
    }

    private func comparisonMenuLabel(_ title: String) -> some View {
        HStack(spacing: 5) {
            Text(title).lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 34)
        .background(GrafanaTheme.canvas, in: RoundedRectangle(cornerRadius: 5))
        .overlay {
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(GrafanaTheme.border)
                .allowsHitTesting(false)
        }
    }

    private var legend: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(model.series.filter { focusID == nil || focusID == $0.id }) { line in
                    Label {
                        Text(line.name)
                    } icon: {
                        RoundedRectangle(cornerRadius: 1).fill(line.color).frame(width: 11, height: 3)
                    }
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(GrafanaTheme.subdued)
        }
        .scrollIndicators(.visible)
    }
}

private struct GrafanaBarPoint: Identifiable {
    let id: Int
    let key: GrafanaSeries.LegendKey
    let chartKey: String
    let category: String
    let date: Date?
    let name: String
    let value: Double
    let ink: ChartInk
    var color: Color { ink.color }
    var categoryID: String { date.map { String($0.timeIntervalSinceReferenceDate) } ?? category }
}

struct GrafanaBarView: View {
    let panel: GrafanaPanel
    let frames: [GrafanaFrame]
    let native: Bool
    @State private var isolatedSeries: GrafanaSeries.LegendKey?

    var body: some View {
        let points = GrafanaRenderSignposts.measure("Read bars", panelID: panel.id) { values() }
        if native {
            nativeChart(points)
        } else {
            swiftChart(points)
        }
    }

    func widgetDrawing(size: CGSize) -> TrendDrawing? {
        let points = values()
        guard !points.isEmpty else { return nil }
        return barDrawing(points, categoriesFrom: points, size: size)
    }

    private func swiftChart(_ points: [GrafanaBarPoint]) -> some View {
        let mode = panel.options.string("stacking")
        let horizontal = panel.options.string("orientation") == "horizontal"
        let stacking: MarkStackingMethod = mode == "percent" || mode == "100%" ? .normalized : .standard
        return Chart(points) { point in
            if horizontal {
                if mode == "normal" || mode == "percent" || mode == "100%" {
                    BarMark(x: .value("Wert", point.value), y: .value("Kategorie", point.category), stacking: stacking)
                        .foregroundStyle(point.color)
                } else {
                    BarMark(x: .value("Wert", point.value), y: .value("Kategorie", point.category))
                        .position(by: .value("Reihe", point.chartKey))
                        .foregroundStyle(point.color)
                }
            } else if mode == "normal" || mode == "percent" || mode == "100%" {
                BarMark(x: .value("Kategorie", point.category), y: .value("Wert", point.value), stacking: stacking)
                    .foregroundStyle(point.color)
            } else {
                BarMark(x: .value("Kategorie", point.category), y: .value("Wert", point.value))
                    .position(by: .value("Reihe", point.chartKey))
                    .foregroundStyle(point.color)
            }
        }
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) {
                AxisGridLine().foregroundStyle(GrafanaTheme.grid)
                AxisValueLabel().font(.system(size: 9))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) {
                AxisGridLine().foregroundStyle(GrafanaTheme.grid)
                AxisValueLabel().font(.system(size: 9))
            }
        }
    }

    private func nativeChart(_ points: [GrafanaBarPoint]) -> some View {
        let entries = uniqueSeries(points)
        let isolated = entries.contains { $0.key == isolatedSeries } ? isolatedSeries : nil
        let visible = isolated.map { key in points.filter { $0.key == key } } ?? points
        return GeometryReader { geometry in
            let legend = panel.options.object("legend")
            let showLegend = legend["showLegend"] as? Bool != false
            let right = showLegend && legend.string("placement") == "right" && geometry.size.width >= 600
            let layout = right ? AnyLayout(HStackLayout(alignment: .top, spacing: 8)) : AnyLayout(VStackLayout(spacing: 5))
            layout {
                GeometryReader { plotGeometry in
                    let drawing = GrafanaRenderSignposts.measure("Build bars", panelID: panel.id) {
                        barDrawing(visible, categoriesFrom: points, size: plotGeometry.size)
                    }
                    TrendDrawingSurface(renderer: .coreAnimation, drawing: drawing, panelID: panel.id)
                }
                .accessibilityLabel("\(panel.title), Balkendiagramm, Core Animation")
                if showLegend {
                    barLegend(entries, points: points, isolated: isolated, vertical: right)
                        .frame(width: right ? min(geometry.size.width * 0.6, legend.number("width") ?? 240) : nil,
                               height: right ? nil : 18)
                }
            }
        }
    }

    private func barLegend(_ entries: [GrafanaBarPoint], points: [GrafanaBarPoint],
                           isolated: GrafanaSeries.LegendKey?, vertical: Bool) -> some View {
        let legend = panel.options.object("legend")
        let totals = Dictionary(grouping: points, by: \.key).mapValues { $0.reduce(0) { $0 + $1.value } }
        let showTotal = (legend["calcs"] as? [String] ?? []).contains("sum")
        let descending = legend["sortDesc"] as? Bool == true
        let sorted = legend.string("sortBy") == "Total" ? entries.sorted {
            let a = totals[$0.key] ?? 0, b = totals[$1.key] ?? 0
            return descending ? a > b : a < b
        } : entries
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        let style = GrafanaFieldStyle(config: panel.fieldConfig.object("defaults"))
        return ScrollView(vertical ? .vertical : .horizontal) {
            layout {
                if vertical && legend.string("displayMode") == "table" && showTotal {
                    HStack {
                        Text("Name")
                        Spacer()
                        Text("Total")
                    }
                    .foregroundStyle(GrafanaTheme.link)
                    .frame(height: 25)
                }
                ForEach(sorted, id: \.key) { series in
                    let selected = isolated == series.key
                    Button { isolatedSeries = selected ? nil : series.key } label: {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1).fill(series.color).frame(width: 11, height: 3)
                            Text(series.name).lineLimit(1)
                            if vertical && legend.string("displayMode") == "table" && showTotal {
                                Spacer(minLength: 4)
                                Text(style.chartLabel(totals[series.key] ?? 0)).monospacedDigit()
                            }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(isolated != nil && !selected ? 0.45 : 1)
                    .frame(height: vertical ? 25 : nil)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(GrafanaTheme.subdued)
        }
        .scrollIndicators(.hidden)
    }

    private func uniqueSeries(_ points: [GrafanaBarPoint]) -> [GrafanaBarPoint] {
        var seen = Set<GrafanaSeries.LegendKey>()
        return points.filter { seen.insert($0.key).inserted }
    }

    private func barDrawing(_ points: [GrafanaBarPoint], categoriesFrom allPoints: [GrafanaBarPoint],
                            size: CGSize) -> TrendDrawing {
        var drawing = TrendDrawing(size: size)
        drawing.backdrop = GrafanaTheme.panelInk
        drawing.labelInk = GrafanaTheme.labelInk
        drawing.labelFont = .grafana
        guard !points.isEmpty else { return drawing }

        let style = GrafanaFieldStyle(config: panel.fieldConfig.object("defaults"))
        let right = style.custom.string("axisPlacement") == "right"
        let plot = CGRect(x: right ? 5 : 60, y: 7, width: max(1, size.width - 65), height: max(1, size.height - 26))
        let stacked = panel.options.string("stacking") == "normal"
        let groups = Dictionary(grouping: points, by: \.categoryID)
        let minimum = style.min ?? min(0, stacked ? groups.values.map { $0.filter { $0.value < 0 }.reduce(0) { $0 + $1.value } }.min() ?? 0 : points.map(\.value).min() ?? 0)
        let observedMax = max(0, stacked ? groups.values.map { $0.filter { $0.value > 0 }.reduce(0) { $0 + $1.value } }.max() ?? 0 : points.map(\.value).max() ?? 0)
        let maximum = style.max ?? (stacked ? observedMax * 1.1 : observedMax)
        let domain = minimum...max(maximum, minimum + 0.001)
        let y = { (value: Double) in
            plot.maxY - min(1, max(0, (value - domain.lowerBound) / (domain.upperBound - domain.lowerBound))) * plot.height
        }

        for value in GrafanaTrendData.ticks(in: domain, minimumFraction: min(1, 30 / plot.height)) {
            let row = y(value)
            drawing.plot.paths.append(.init(points: [.init(x: plot.minX, y: row), .init(x: plot.maxX, y: row)], ink: GrafanaTheme.gridInk))
            let x = right ? plot.maxX + 5 : plot.minX - 5
            drawing.plot.labels.append(.init(point: .init(x: x, y: row), text: style.chartLabel(value), alignment: right ? .left : .right))
        }

        var seen = Set<String>()
        let distinct = allPoints.filter { seen.insert($0.categoryID).inserted }
        let categories = distinct.allSatisfy { $0.date != nil }
            ? distinct.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) } : distinct
        let grouped = groups
        let series = uniqueSeries(points)
        let positions = Dictionary(uniqueKeysWithValues: series.enumerated().map { ($1.key, $0) })
        let spacing = plot.width / Double(categories.count)
        let groupWidth = spacing * (stacked ? 1 : min(1, max(0.1, panel.options.number("groupWidth") ?? 0.7)))
        let slot = stacked ? groupWidth : groupWidth / Double(series.count)
        let width = slot * min(1, max(0.1, panel.options.number("barWidth") ?? 0.9))
        let opacity = style.custom.number("fillOpacity").map { min(1, max(0, $0 / 100)) } ?? 0.8
        let labelEvery = max(1, Int(ceil(64 / spacing)))
        let baseline = y(0)
        for (index, category) in categories.enumerated() {
            let center = plot.minX + spacing * (Double(index) + 0.5)
            if index.isMultiple(of: labelEvery) {
                drawing.plot.labels.append(.init(point: .init(x: center, y: plot.maxY + 13), text: category.category, alignment: .center))
            }
            var positive = 0.0
            var negative = 0.0
            for bar in grouped[category.categoryID] ?? [] {
                guard let position = positions[bar.key] else { continue }
                let left = center - groupWidth / 2 + (stacked ? 0 : slot * Double(position)) + (slot - width) / 2
                let right = left + width
                let start = stacked ? (bar.value < 0 ? negative : positive) : 0
                let end = start + bar.value
                if stacked { if bar.value < 0 { negative = end } else { positive = end } }
                let bottom = stacked ? y(start) : baseline
                drawing.plot.paths.append(.init(points: [.init(x: left, y: bottom), .init(x: left, y: y(end)),
                                                         .init(x: right, y: y(end)), .init(x: right, y: bottom)],
                                                ink: bar.ink, opacity: opacity, filled: true))
            }
        }
        return drawing
    }

    private func values() -> [GrafanaBarPoint] {
        let xName = panel.options.string("xField")
        var result: [GrafanaBarPoint] = []
        var occurrences: [GrafanaSeries.Source: Int] = [:]
        for (frameIndex, frame) in frames.enumerated() {
            let categories = frame.fields.first { $0.name == xName } ?? frame.fields.first { ["string", "time"].contains($0.type) }
            for (fieldIndex, field) in frame.fields.filter({ $0.type == "number" && $0.name != xName }).enumerated() {
                let style = panel.style(for: field)
                let name = style.name(for: field)
                let ink = GrafanaTheme.seriesInk(config: style.config.object("color"), name: name, index: frameIndex + fieldIndex)
                let source = GrafanaSeries.Source(refID: field.refID, field: field.name, name: field.seriesName)
                let occurrence = occurrences[source, default: 0]
                occurrences[source] = occurrence + 1
                let key = GrafanaSeries.LegendKey(source: source, comparison: false, occurrence: occurrence)
                for (index, cell) in field.values.enumerated() {
                    guard let value = cell.number else { continue }
                    let categoryCell = categories.map { frame.cell($0, at: index) }
                    let date = categories?.type == "time" ? categoryCell?.date : nil
                    let category = date?.formatted(.dateTime.month().day()) ?? categoryCell?.key ?? String(index + 1)
                    result.append(.init(id: result.count, key: key, chartKey: "\(frameIndex)-\(fieldIndex)", category: category,
                                        date: date, name: name, value: value, ink: ink))
                }
            }
        }
        return result
    }
}

private struct GrafanaValue: Identifiable {
    let id: Int
    let field: GrafanaField
    let style: GrafanaFieldStyle
    let cell: GrafanaCell
    let color: Color
    let ink: ChartInk
    let range: ClosedRange<Double>
    let sparkline: [(date: Date, value: Double?)]

    func fraction(at value: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? Swift.max(0, Swift.min(1, (value - range.lowerBound) / span)) : 0
    }

    var progress: Double { cell.number.map { fraction(at: $0) } ?? 0 }
}

private struct GrafanaRadialGauge: View {
    let metric: GrafanaValue
    let options: GrafanaJSON
    let count: Int

    private var openArc: Bool { options.string("shape") != "circle" }
    private var startAngle: Double { openArc ? 160 : -90 }
    private var sweep: Double { openArc ? 220 : 360 }
    private var rounded: Bool { options.string("barShape") == "rounded" }
    private var thresholdRing: Bool {
        options["showThresholdMarkers"] as? Bool == true &&
            (metric.style.config.object("color").string("mode") ?? "thresholds") == "thresholds"
    }
    private var thresholdLabels: Bool { options["showThresholdLabels"] as? Bool == true }
    private var name: String { metric.style.name(for: metric.field) }
    private var value: String { metric.cell.number.map { metric.style.chartLabel($0) } ?? metric.style.label(metric.cell) }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let bottomRatio: CGFloat = openArc ? sin(CGFloat.pi / 9) : 1
            let baseRadius = min(size.width / 2, size.height / (1 + bottomRatio))
            let barWidth = max(2, baseRadius * min(1, max(0, options.number("barWidthFactor") ?? 0.5)) / 3)
            let endcap = openArc && rounded ? barWidth / 4 : 0
            let labelSize = max(10, 0.12 * pow(baseRadius, 0.92))
            let outer = max(0, baseRadius - endcap - (thresholdLabels ? labelSize * 1.53 : 0))
            let ringWidth = thresholdRing ? min(12, max(4, 0.2 * pow(barWidth, 0.92))) : 0
            let ringSpacing = thresholdRing ? max(2, ringWidth / 2) : 0
            let radius = max(0, outer - ringWidth - ringSpacing - barWidth / 2)
            let center = CGPoint(x: size.width / 2, y: (size.height + baseRadius * (1 - bottomRatio)) / 2 - endcap)

            Canvas { context, _ in
                drawGauge(in: context, center: center, radius: radius, width: barWidth)
                if thresholdRing || thresholdLabels {
                    drawThresholds(in: context, center: center, radius: outer - ringWidth / 2,
                                   width: ringWidth, labelSize: labelSize)
                }
            }
            .accessibilityHidden(true)
            labels(center: center, radius: radius, barWidth: barWidth)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }

    private func drawGauge(in context: GraphicsContext, center: CGPoint, radius: CGFloat, width: CGFloat) {
        let neutral = options.number("neutral").map(metric.fraction(at:)) ?? 0
        let start = min(neutral, metric.progress)
        let end = max(neutral, metric.progress)
        let track = Color(red: 0.15, green: 0.16, blue: 0.18)
        let style = StrokeStyle(lineWidth: width, lineCap: rounded ? .round : .butt)
        context.stroke(arc(center, radius, 0, start), with: .color(track), style: style)
        context.stroke(arc(center, radius, end, 1), with: .color(track), style: style)
        if options.object("effects")["gradient"] as? Bool == true, metric.style.thresholds.count > 1 {
            drawGradient(in: context, center: center, radius: radius, width: width, from: start, to: end)
        } else {
            context.stroke(arc(center, radius, start, end), with: .color(metric.color), style: style)
        }

        if rounded && options.string("endpointMarker") == "point" && start < end {
            let point = position(center, radius, end)
            let dot = min(8, width / 5)
            context.fill(Path(ellipseIn: CGRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2)),
                         with: .color(.white.opacity(0.5)))
        }
    }

    private func drawThresholds(in context: GraphicsContext, center: CGPoint, radius: CGFloat,
                                width: CGFloat, labelSize: CGFloat) {
        let steps = metric.style.thresholds
        guard let first = steps.first, metric.range.lowerBound < metric.range.upperBound else { return }
        let gradient = options.object("effects")["gradient"] as? Bool == true && steps.count > 1
        if gradient && width > 0 {
            drawGradient(in: context, center: center, radius: radius, width: width, from: 0, to: 1)
        }
        let percent = metric.style.config.object("thresholds").string("mode") == "percentage"
        var start = 0.0
        var color = first.color
        for step in steps {
            guard let value = step.value else {
                color = step.color
                continue
            }
            let fraction = percent ? min(1, max(0, value / 100)) : metric.fraction(at: value)
            if width > 0 && !gradient {
                context.stroke(arc(center, radius, start, fraction), with: .color(GrafanaTheme.color(color)), lineWidth: width)
            }
            if thresholdLabels && fraction > 0 && fraction < 1 {
                let caption = percent ? "\(value.formatted())%" : metric.style.chartLabel(value)
                let label = Text(caption).font(.system(size: labelSize)).foregroundStyle(GrafanaTheme.label)
                context.draw(label, at: position(center, radius + width / 2 + labelSize * 0.8, fraction))
            }
            if fraction == 1 { return }
            start = fraction
            color = step.color
        }
        if width > 0 && !gradient {
            context.stroke(arc(center, radius, start, 1), with: .color(GrafanaTheme.color(color)), lineWidth: width)
        }
    }

    private func drawGradient(in context: GraphicsContext, center: CGPoint, radius: CGFloat, width: CGFloat,
                              from: Double, to: Double) {
        let steps = metric.style.thresholds
        guard let first = steps.first, from < to else { return }
        let percent = metric.style.config.object("thresholds").string("mode") == "percentage"
        let stops: [(Double, UInt32)] = steps.enumerated().map { index, step in
            let fraction = index == 0 ? 0 : (step.value.map { percent ? $0 / 100 : metric.fraction(at: $0) } ?? 0)
            let rgb = UInt32(GrafanaTheme.ink(step.color).rawValue.dropFirst(), radix: 16) ?? 0
            return (min(1, max(0, fraction)), rgb)
        }
        func color(_ fraction: Double) -> Color {
            let next = stops.firstIndex { $0.0 > fraction } ?? stops.count
            guard next > 0 && next < stops.count else {
                return GrafanaTheme.color(next == 0 ? first.color : steps.last?.color)
            }
            let a = stops[next - 1], b = stops[next]
            let t = (fraction - a.0) / max(0.0001, b.0 - a.0)
            func channel(_ shift: UInt32) -> Double {
                let x = Double((a.1 >> shift) & 255), y = Double((b.1 >> shift) & 255)
                return (x + (y - x) * t) / 255
            }
            return Color(red: channel(16), green: channel(8), blue: channel(0))
        }
        let count = max(1, Int(ceil((to - from) * 180)))
        for index in 0..<count {
            let a = from + (to - from) * Double(index) / Double(count)
            let b = from + (to - from) * Double(index + 1) / Double(count)
            context.stroke(arc(center, radius, a, min(to, b + 0.0002)), with: .color(color((a + b) / 2)), lineWidth: width)
        }
    }

    private func arc(_ center: CGPoint, _ radius: CGFloat, _ start: Double, _ end: Double) -> Path {
        var path = Path()
        if radius > 0 && start < end {
            path.addRelativeArc(center: center, radius: radius, startAngle: .degrees(startAngle + start * sweep),
                                delta: .degrees(min(359.99, (end - start) * sweep)))
        }
        return path
    }

    private func position(_ center: CGPoint, _ radius: CGFloat, _ fraction: Double) -> CGPoint {
        let radians = (startAngle + fraction * sweep) * .pi / 180
        return CGPoint(x: center.x + radius * cos(radians), y: center.y + radius * sin(radians))
    }

    private func labels(center: CGPoint, radius: CGFloat, barWidth: CGFloat) -> some View {
        let mode = options.string("textMode") ?? "auto"
        let showsName = mode == "name" || mode == "value_and_name" ||
            (mode == "auto" && (count > 1 || metric.style.config.string("displayName") != nil))
        let showsValue = mode != "name" && mode != "none"
        let textOptions = options.object("text")
        let width = max(1, radius * (2 - 1.0 / 7) - barWidth)
        let scale = pow(radius, 0.86)
        let valueSize = max(1, textOptions.number("valueSize") ??
                            min(0.82 * scale / 1.21, 12 * width / max(1, DrawingLabelFont.grafana.width(of: value))))
        let nameHeight = showsValue ? 0.45 * scale : radius / 4
        let nameSize = max(10, textOptions.number("titleSize") ??
                           min(nameHeight / 1.21, 12 * width / max(1, DrawingLabelFont.grafana.width(of: name))))
        let valueLine = valueSize * 1.21
        let nameLine = nameSize * 1.21
        let valueCenter = center.y - (showsName ? nameLine * 0.3 : 0)
        let valueY = valueCenter - (openArc ? radius * 0.12 : 0)
        let nameY = showsValue ? valueCenter + valueLine * 0.7 : center.y
        let offset = openArc ? (valueLine + nameLine) / 4 : 0
        let parts = value.split(separator: " ", maxSplits: 1)
        let percentSuffix = parts.count == 1 && value.hasSuffix("%")
        let valueText = percentSuffix ? String(value.dropLast()) : parts.first.map(String.init) ?? value
        let unitText = percentSuffix ? "%" : (parts.count == 2 ? " " + parts[1] : "")

        return ZStack(alignment: .topLeading) {
            if showsValue {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(valueText).font(.system(size: valueSize))
                    if !unitText.isEmpty {
                        Text(unitText).font(.system(size: max(6, valueSize * 0.7)))
                    }
                }
                .foregroundStyle(GrafanaTheme.label)
                .position(x: center.x, y: valueY - offset)
            }
            if showsName {
                Text(name).font(.system(size: nameSize)).lineLimit(1)
                    .frame(maxWidth: width)
                    .foregroundStyle(showsValue ? GrafanaTheme.subdued : GrafanaTheme.label)
                    .position(x: center.x, y: nameY - offset)
            }
        }
    }
}

struct GrafanaValueView: View {
    let panel: GrafanaPanel
    let frames: [GrafanaFrame]
    let time: GrafanaTimeRange?
    let live: Bool

    var body: some View {
        let values = GrafanaRenderSignposts.measure("Reduce panel values", panelID: panel.id) { reducedValues() }
        if values.isEmpty {
            emptyValues
        } else if panel.type == "gauge" {
            gauges(values)
        } else if panel.type == "bargauge" {
            if panel.options.string("displayMode") == "lcd", panel.options.string("orientation") != "vertical" {
                lcdBarGauges(values)
            } else if panel.options.string("displayMode") == "gradient", panel.options.string("orientation") == "horizontal" {
                horizontalBarGauges(values)
            } else {
                ScrollView { barGauges(values) }
            }
        } else {
            if values.count == 1 {
                statRow(values[...], single: true)
            } else {
                GeometryReader { geometry in
                    let columns = gaugeColumns(size: geometry.size, count: values.count, orientation: nil)
                    let rows = (values.count + columns - 1) / columns
                    VStack(spacing: 0) {
                        ForEach(0..<rows, id: \.self) { row in
                            let start = row * columns
                            statRow(values[start..<min(start + columns, values.count)], single: false)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder func widgetContent(barLimit: Int, statGrid: (columns: Int, rows: Int), compact: Bool) -> some View {
        let values = reducedValues()
        if values.isEmpty {
            emptyValues
        } else if panel.type == "bargauge" {
            let count = values.count > barLimit && !compact ? barLimit - 1 : barLimit
            let visible = Array(values.prefix(count))
            VStack(alignment: .leading, spacing: 6) {
                if panel.options.string("displayMode") == "lcd", panel.options.string("orientation") != "vertical" {
                    lcdBarGauges(visible)
                } else if panel.options.string("displayMode") == "gradient", panel.options.string("orientation") == "horizontal" {
                    horizontalBarGauges(visible)
                } else {
                    barGauges(visible, compactLabels: true)
                }
                if values.count > visible.count {
                    Text("+\(values.count - visible.count) weitere")
                        .font(.caption2)
                        .foregroundStyle(GrafanaTheme.subdued)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxHeight: .infinity)
        } else if panel.type == "gauge" {
            gauges(values, adaptsToSize: true, compact: compact).padding(.horizontal, 6)
        } else {
            widgetStats(values, columns: statGrid.columns, maximumRows: statGrid.rows)
        }
    }

    private func widgetStats(_ values: [GrafanaValue], columns: Int, maximumRows: Int) -> some View {
        let visible = values.prefix(columns * maximumRows)
        let rows = (visible.count + columns - 1) / columns
        return VStack(spacing: 4) {
            ForEach(0..<rows, id: \.self) { row in
                let start = row * columns
                let end = min(start + columns, visible.count)
                statRow(visible[start..<end], single: values.count == 1, widget: true)
            }
            if values.count > visible.count {
                Text("+\(values.count - visible.count) weitere")
                    .font(.caption2)
                    .foregroundStyle(GrafanaTheme.subdued)
            }
        }
        .padding(.horizontal, 4)
    }

    private func statRow(_ metrics: ArraySlice<GrafanaValue>, single: Bool, widget: Bool = false) -> some View {
        HStack(spacing: widget ? 6 : 12) {
            ForEach(metrics) { metric in
                GeometryReader { geometry in
                    valueText(metric, single: single, widget: widget, size: geometry.size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                    .background {
                        if live && panel.options.string("graphMode") == "area" && metric.sparkline.count > 1 {
                            GeometryReader { geometry in
                                TrendDrawingSurface(renderer: widget ? .nativeCanvas : .coreAnimation,
                                                    drawing: sparkline(metric, size: geometry.size, sharedRange: single ? nil : metric.range))
                            }
                            .padding(.horizontal, single && !widget ? -8 : 0)
                            .padding(.bottom, single && !widget ? -8 : 0)
                            .accessibilityHidden(true)
                        }
                    }
                    .background(!widget && panel.options.string("colorMode")?.hasPrefix("background") == true
                                ? metric.color.opacity(0.26) : .clear)
            }
        }
    }

    private var emptyValues: some View {
        Text("Keine darstellbaren Werte").font(.caption).foregroundStyle(GrafanaTheme.subdued)
    }

    private func barGauges(_ values: [GrafanaValue], compactLabels: Bool = false) -> some View {
        VStack(spacing: 7) {
            ForEach(values) { metric in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(metric.style.name(for: metric.field))
                            .lineLimit(compactLabels ? 1 : nil)
                            .minimumScaleFactor(compactLabels ? 0.8 : 1)
                            .foregroundStyle(GrafanaTheme.subdued)
                        Spacer()
                        Text(metric.style.label(metric.cell)).monospacedDigit()
                            .layoutPriority(compactLabels ? 1 : 0)
                    }
                    .font(.system(size: 11))
                    ProgressView(value: metric.progress).tint(metric.color)
                }
            }
        }
    }

    private func horizontalBarGauges(_ values: [GrafanaValue]) -> some View {
        GeometryReader { geometry in
            let rowHeight = geometry.size.height / CGFloat(max(1, values.count))
            let nameWidth = min(geometry.size.width * 0.23, 150)
            let valueWidth = min(geometry.size.width * 0.24, 120)
            VStack(spacing: 0) {
                ForEach(values) { metric in
                    let above = rowHeight >= 45
                    let name = Text(metric.style.name(for: metric.field)).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                    VStack(alignment: .leading, spacing: 2) {
                        if above { name }
                        HStack(spacing: 8) {
                            if !above { name.frame(width: nameWidth, alignment: .trailing) }
                            GeometryReader { bar in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.08))
                                    RoundedRectangle(cornerRadius: 3).fill(metric.color)
                                        .frame(width: max(0, bar.size.width * metric.progress))
                                }
                            }
                            .frame(height: max(2, min(rowHeight * (above ? 0.46 : 0.72), 36)))
                            Text(metric.cell.number.map { metric.style.chartLabel($0) } ?? metric.style.label(metric.cell))
                                .font(.system(size: 11))
                                .foregroundStyle(metric.color)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .frame(width: valueWidth, alignment: .trailing)
                        }
                    }
                    .frame(height: rowHeight)
                }
            }
        }
    }

    private func lcdBarGauges(_ values: [GrafanaValue]) -> some View {
        GeometryReader { geometry in
            let rowHeight = geometry.size.height / CGFloat(max(1, values.count))
            let nameWidth = min(geometry.size.width * 0.4, 180)
            let valueWidth = min(max(geometry.size.width * 0.16, geometry.size.width < 300 ? 55 : 85), geometry.size.width * 0.3)
            VStack(spacing: 2) {
                ForEach(values) { metric in
                    HStack(spacing: 8) {
                        Text(metric.style.name(for: metric.field))
                            .font(.system(size: max(10, min(18, rowHeight * 0.4))))
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(width: nameWidth, alignment: .trailing)
                        Canvas { context, size in
                            let count = max(1, Int((size.width + 2) / 12))
                            let segmentWidth = max(1, (size.width - CGFloat(count - 1) * 2) / CGFloat(count))
                            for index in 0..<count {
                                let fraction = Double(index) / Double(max(1, count - 1))
                                let value = metric.range.lowerBound + fraction * (metric.range.upperBound - metric.range.lowerBound)
                                let color = gaugeColor(for: metric.style, value: value, range: metric.range)
                                let ink = GrafanaTheme.color(color ?? "green")
                                let rectangle = CGRect(x: CGFloat(index) * (segmentWidth + 2), y: 0,
                                                       width: segmentWidth, height: size.height)
                                context.fill(Path(roundedRect: rectangle, cornerRadius: 2),
                                             with: .color(ink.opacity(fraction <= metric.progress ? 1 : 0.2)))
                                if fraction <= metric.progress {
                                    context.fill(Path(roundedRect: rectangle, cornerRadius: 2),
                                                 with: .linearGradient(Gradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.35)]),
                                                                       startPoint: CGPoint(x: 0, y: 0),
                                                                       endPoint: CGPoint(x: 0, y: size.height)))
                                }
                            }
                        }
                        let label = metric.cell.number.map { metric.style.chartLabel($0) } ?? metric.style.label(metric.cell)
                        let valueSize = max(10, min(46, rowHeight * 1.1, valueWidth * 0.3))
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(label.hasSuffix("%") ? String(label.dropLast()) : label)
                                .font(.system(size: valueSize))
                            if label.hasSuffix("%") { Text("%").font(.system(size: valueSize * 0.65)) }
                        }
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                            .frame(width: valueWidth, alignment: .trailing)
                    }
                    .frame(height: max(1, rowHeight - 2))
                }
            }
            .foregroundStyle(GrafanaTheme.label)
        }
    }

    private func gauges(_ values: [GrafanaValue], adaptsToSize: Bool = false, compact: Bool = false) -> some View {
        GeometryReader { geometry in
            let size = geometry.size
            let spacing: CGFloat = compact ? 4 : 16
            let columns = gaugeColumns(size: size, count: values.count, orientation: adaptsToSize ? nil : panel.options.string("orientation"))
            let rows = (values.count + columns - 1) / columns
            let height = max(1, (size.height + spacing) / CGFloat(rows) - spacing)
            VStack(spacing: spacing) {
                ForEach(0..<rows, id: \.self) { row in
                    let start = row * columns
                    let items = values[start..<min(start + columns, values.count)]
                    let width = max(1, (size.width + spacing) / CGFloat(items.count) - spacing)
                    HStack(spacing: spacing) {
                        ForEach(items) { metric in
                            GrafanaRadialGauge(metric: metric, options: panel.options, count: values.count)
                                .padding(.top, compact ? 2 : 8)
                                .frame(width: width, height: height)
                        }
                    }
                }
            }
        }
    }

    private func gaugeColumns(size: CGSize, count: Int, orientation: String?) -> Int {
        switch orientation {
        case "vertical": return count
        case "horizontal": return 1
        default:
            func squareSize(_ columns: Int) -> CGFloat {
                min(size.width / CGFloat(columns), size.height / CGFloat((count + columns - 1) / columns))
            }
            let best = (1...count).max { squareSize($0) < squareSize($1) } ?? 1
            let rows = (count + best - 1) / best
            return (count + rows - 1) / rows
        }
    }

    private func valueText(_ metric: GrafanaValue, single: Bool, widget: Bool, size: CGSize) -> some View {
        let mode = panel.options.string("textMode") ?? "auto"
        let options = panel.options.object("text")
        let colorMode = panel.options.string("colorMode") ?? ""
        let usesWhite = colorMode == "none" || (!widget && ["background", "background_solid"].contains(colorMode))
        let showsName = mode != "value" && (!live || mode != "auto" || !single || panel.title.isEmpty || metric.style.config.string("displayName") != nil)
        return VStack(alignment: !single && !widget ? .leading : .center, spacing: 4) {
            if showsName && !single && !widget {
                Text(metric.style.name(for: metric.field))
                    .font(.system(size: max(8, min(10, options.number("titleSize") ?? 10))))
                    .foregroundStyle(GrafanaTheme.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(2)
            }
            if !live || (mode != "name" && mode != "none") {
                let label = live && !widget ? (metric.cell.number.map { metric.style.chartLabel($0) } ?? metric.style.label(metric.cell)) : metric.style.label(metric.cell)
                let parts = label.split(separator: " ", maxSplits: 1).map(String.init)
                let separateUnit = !widget && parts.count == 2 && metric.cell.number != nil
                let separatePercent = !widget && label.hasSuffix("%")
                let separateCurrencyScale = !widget && ["currencyUSD", "currencyEUR"].contains(metric.style.unit)
                    && label.last.map { "kMGTPE".contains($0) } == true
                let main = separateUnit ? parts[0] : ((separatePercent || separateCurrencyScale) ? String(label.dropLast()) : label)
                let suffix = separateUnit ? " " + parts[1] : ((separatePercent || separateCurrencyScale) ? String(label.suffix(1)) : "")
                let areaFactor = single && panel.options.string("graphMode") == "area" ? 0.33 : 0.66
                let preferred = max(8, min(single && !widget ? 200 : 140, options.number("valueSize") ?? (widget ? 31 : size.height * (showsName ? (!single ? 0.34 : 0.4) : areaFactor))))
                let fontSize = single && !widget ? fittedStatSize(main: main, suffix: suffix, preferred: preferred, width: size.width) : preferred
                (Text(main).font(.system(size: fontSize, weight: .medium))
                 + Text(suffix).font(.system(size: fontSize * 0.65)))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.38)
                    .foregroundStyle(usesWhite ? (colorMode == "none" ? GrafanaTheme.label : .white) : metric.color)
            }
            if showsName && (single || widget) && (!live || mode != "none") {
                Text(metric.style.name(for: metric.field))
                    .font(.system(size: max(8, min(48, options.number("titleSize") ?? 10))))
                    .foregroundStyle(GrafanaTheme.subdued)
                    .lineLimit(1)
            }
        }
    }

    private func fittedStatSize(main: String, suffix: String, preferred: CGFloat, width: CGFloat) -> CGFloat {
        #if canImport(UIKit)
        let mainFont = UIFont.monospacedDigitSystemFont(ofSize: preferred, weight: .medium)
        let suffixFont = UIFont.monospacedDigitSystemFont(ofSize: preferred * 0.65, weight: .regular)
        #else
        let mainFont = NSFont.monospacedDigitSystemFont(ofSize: preferred, weight: .medium)
        let suffixFont = NSFont.monospacedDigitSystemFont(ofSize: preferred * 0.65, weight: .regular)
        #endif
        let measured = (main as NSString).size(withAttributes: [.font: mainFont]).width
            + (suffix as NSString).size(withAttributes: [.font: suffixFont]).width
        return max(8, min(preferred, preferred * max(0, width - 8) / max(1, measured)))
    }

    private func sparkline(_ metric: GrafanaValue, size: CGSize, sharedRange: ClosedRange<Double>? = nil) -> TrendDrawing {
        var drawing = TrendDrawing(size: size)
        drawing.backdrop = ChartInk(rawValue: "transparent")
        guard let first = metric.sparkline.first?.date, let last = metric.sparkline.last?.date else { return drawing }
        let horizontal = time?.dates ?? first...max(first, last)
        let duration = horizontal.upperBound.timeIntervalSince(horizontal.lowerBound)
        guard duration > 0 else { return drawing }

        let values = metric.sparkline.compactMap(\.value)
        guard let min = sharedRange?.lowerBound ?? values.min(), let max = sharedRange?.upperBound ?? values.max() else { return drawing }
        let scale = Swift.max(max - min, abs(max) * 0.02, 0.001)
        var segment: [DrawingPoint] = []
        func endSegment() {
            if let first = segment.first, let last = segment.last, segment.count > 1 {
                let area = [.init(x: first.x, y: size.height)] + segment + [.init(x: last.x, y: size.height)]
                drawing.plot.paths.append(.init(points: area, ink: metric.ink, opacity: 0.20, filled: true))
                drawing.plot.paths.append(.init(points: segment, ink: metric.ink, opacity: 0.65))
            }
            segment.removeAll(keepingCapacity: true)
        }

        for sample in metric.sparkline where horizontal.contains(sample.date) {
            guard let value = sample.value else { endSegment(); continue }
            let x = sample.date.timeIntervalSince(horizontal.lowerBound) / duration * size.width
            let y = size.height * (1 - 0.46 * (value - min) / scale)
            segment.append(.init(x: x, y: y))
        }
        endSegment()
        return drawing
    }

    private func range(for style: GrafanaFieldStyle, samples: [Double]) -> ClosedRange<Double> {
        let minimum = style.min ?? (live && !["percent", "percentunit"].contains(style.unit) ? samples.min() ?? 0 : 0)
        let maximum = style.max ?? (live && style.unit != "percent" ? (style.unit == "percentunit" ? 1 : samples.max() ?? 100) : 100)
        if maximum > minimum { return minimum...maximum }
        if style.min == nil && minimum > 0 { return 0...minimum }
        return minimum...minimum
    }

    private func gaugeRange(for style: GrafanaFieldStyle, samples: [Double],
                            shared: ClosedRange<Double>?) -> ClosedRange<Double> {
        let percent = ["percent", "percentunit"].contains(style.unit)
        let scale = style.config["fieldMinMax"] as? Bool == true ? nil : shared
        let minimum = style.min ?? (percent ? 0 : scale?.lowerBound ?? samples.min() ?? 0)
        let maximum = style.max ?? (percent ? (style.unit == "percent" ? 100 : 1)
            : scale?.upperBound ?? samples.max() ?? 100)
        if minimum == maximum {
            let padding = abs(minimum) * 0.1
            return (minimum - padding)...(maximum + padding)
        }
        return min(minimum, maximum)...max(minimum, maximum)
    }

    private func barGaugeRange(for style: GrafanaFieldStyle, samples: [Double],
                               shared: ClosedRange<Double>?) -> ClosedRange<Double> {
        let scale = style.config["fieldMinMax"] as? Bool == true ? nil : shared
        let minimum = style.min ?? min(0, scale?.lowerBound ?? samples.min() ?? 0)
        let maximum = style.max ?? max(0, scale?.upperBound ?? samples.max() ?? 100)
        if minimum == maximum { return minimum...(minimum + 1) }
        return min(minimum, maximum)...max(minimum, maximum)
    }

    private func gaugeColor(for style: GrafanaFieldStyle, value: Double,
                            range: ClosedRange<Double>) -> String? {
        let thresholds = style.thresholds
        let span = range.upperBound - range.lowerBound
        let mode = style.config.object("color").string("mode")
        if span > 0, mode == "continuous-RdYlGr" || mode == "continuous-GrYlRd" {
            let fraction = min(1, max(0, (value - range.lowerBound) / span))
            let colors: [[Double]] = mode == "continuous-RdYlGr"
                ? [[242, 73, 92], [250, 222, 42], [115, 191, 105]]
                : [[115, 191, 105], [250, 222, 42], [242, 73, 92]]
            let index = min(1, Int(fraction * 2))
            let t = fraction * 2 - Double(index)
            let channels = (0..<3).map { channel -> Int in
                let a = colors[index][channel], b = colors[index + 1][channel]
                let before = index == 0 ? 2 * a - b : colors[index - 1][channel]
                let after = index == 1 ? 2 * b - a : colors[index + 2][channel]
                let result = ((1 - t) * (1 - t) * (1 - t) * before + (3 * t * t * t - 6 * t * t + 4) * a
                    + (-3 * t * t * t + 3 * t * t + 3 * t + 1) * b + t * t * t * after) / 6
                return Int(min(255, max(0, result.rounded())))
            }
            return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
        }
        let percent = style.config.object("thresholds").string("mode") == "percentage"
        let level = percent && span > 0 ? (value - range.lowerBound) / span * 100 : value
        return thresholds.last { $0.value.map { level >= $0 } ?? true }?.color ?? thresholds.first?.color
    }

    private func reducedValues() -> [GrafanaValue] {
        let reduction = panel.options.object("reduceOptions")["calcs"] as? [String]
        let allFields = frames.flatMap { frame in
            let times = frame.fields.first { $0.type == "time" }?.values ?? []
            return frame.fields.filter { $0.type != "time" }.map { (field: $0, times: times) }
        }
        let fields = allFields.contains { $0.field.type == "number" } ? allFields.filter { $0.field.type == "number" } : allFields
        var shared: ClosedRange<Double>?
        if panel.type == "gauge" || panel.type == "bargauge" || panel.type == "stat" {
            var minimum = Double.infinity
            var maximum = -Double.infinity
            for entry in fields {
                for case .number(let value) in entry.field.values {
                    minimum = min(minimum, value)
                    maximum = max(maximum, value)
                }
            }
            if minimum <= maximum { shared = minimum...maximum }
        }
        return fields.enumerated().map { index, entry in
            let field = entry.field
            let style = panel.style(for: field)
            let filled = field.values.filter { $0 != .empty }
            let numbers = filled.compactMap(\.number)
            let cell: GrafanaCell
            switch reduction?.first {
            case "first": cell = field.values.first ?? .empty
            case "firstNotNull": cell = filled.first ?? .empty
            case "last": cell = field.values.last ?? .empty
            case "min": cell = numbers.min().map(GrafanaCell.number) ?? .empty
            case "max": cell = numbers.max().map(GrafanaCell.number) ?? .empty
            case "sum": cell = .number(numbers.reduce(0, +))
            case "mean": cell = numbers.isEmpty ? .empty : .number(numbers.reduce(0, +) / Double(numbers.count))
            case "count": cell = .number(Double(filled.count))
            default: cell = filled.last ?? .empty
            }
            let isGauge = panel.type == "gauge"
            let isBarGauge = panel.type == "bargauge"
            let bounds = isGauge ? gaugeRange(for: style, samples: numbers, shared: shared)
                : isBarGauge ? barGaugeRange(for: style, samples: numbers, shared: shared)
                : panel.type == "stat" && fields.count > 1 ? (shared ?? range(for: style, samples: numbers))
                : range(for: style, samples: numbers)
            let thresholdColor = cell.number.flatMap { value in
                if isGauge || isBarGauge { return gaugeColor(for: style, value: value, range: bounds) }
                if style.config.object("thresholds").string("mode") == "percentage", let shared {
                    let lower = style.min ?? shared.lowerBound
                    let upper = style.max ?? shared.upperBound
                    return gaugeColor(for: style, value: value, range: min(lower, upper)...max(lower, upper))
                }
                return style.thresholdColor(for: value)
            }
            let colorConfig = style.config.object("color")
            let mode = colorConfig.string("mode")
            let hue = style.mapped(cell)?.string("color") ?? (mode == "fixed" ? colorConfig.string("fixedColor") : nil)
                ?? (mode?.hasPrefix("palette-") == true ? nil : thresholdColor)
            let ink = GrafanaTheme.ink(hue, fallback: index)
            let sparkline: [(Date, Double?)] = live && panel.options.string("graphMode") == "area"
                ? zip(entry.times, field.values).compactMap { time, value in time.date.map { ($0, value.number) } } : []
            return .init(id: index, field: field, style: style, cell: cell, color: ink.color, ink: ink,
                         range: bounds, sparkline: sparkline)
        }
    }
}

private struct GrafanaTableView: View {
    let panel: GrafanaPanel
    let frames: [GrafanaFrame]

    var body: some View {
        GeometryReader { geometry in
            ScrollView([.horizontal, .vertical]) {
                ForEach(Array(frames.enumerated()), id: \.offset) { _, frame in
                    let fields = organizedFields(frame.fields)
                    let styles = fields.map { panel.style(for: $0) }
                    let width = max(140, geometry.size.width / CGFloat(max(1, fields.count)))
                    let numeric = fields.map { $0.type == "number" }
                    VStack(alignment: .leading, spacing: 0) {
                        if panel.options["showHeader"] as? Bool != false {
                            row(fields.indices.map { index in
                                renamed(fields[index]) ?? styles[index].name(for: fields[index])
                            }, numeric: numeric, width: width, heading: true)
                        }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(0..<frame.rowCount, id: \.self) { index in
                                row(fields.indices.map { col in
                                    let field = fields[col]
                                    let cell = frame.cell(field, at: index)
                                    if field.type == "time", let date = cell.date {
                                        return date.formatted(.dateTime.month().day().hour().minute().second())
                                    }
                                    if let number = cell.number { return styles[col].chartLabel(number) }
                                    return styles[col].label(cell)
                                }, numeric: numeric, width: width, heading: false)
                                .background(panel.options["zebraStriping"] as? Bool == true && index % 2 == 1 ? .white.opacity(0.04) : .clear)
                            }
                        }
                    }
                }
            }
        }
    }

    private func organizedFields(_ fields: [GrafanaField]) -> [GrafanaField] {
        var result = fields
        for transform in panel.liveQuery.transformations where transform.string("id") == "organize" {
            let options = transform.object("options")
            let excluded = options.object("excludeByName")
            let positions = options.object("indexByName")
            result = result.enumerated().filter { excluded[$0.element.name] as? Bool != true }
                .sorted { first, second in
                    let a = positions.int(first.element.name) ?? Int.max
                    let b = positions.int(second.element.name) ?? Int.max
                    return a == b ? first.offset < second.offset : a < b
                }
                .map(\.element)
        }
        return result
    }

    private func renamed(_ field: GrafanaField) -> String? {
        panel.liveQuery.transformations.reversed().compactMap {
            $0.string("id") == "organize" ? $0.object("options").object("renameByName").string(field.name) : nil
        }.first
    }

    private func row(_ fields: [String], numeric: [Bool], width: CGFloat, heading: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(fields.indices, id: \.self) { index in
                Text(fields[index])
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(heading ? GrafanaTheme.subdued : GrafanaTheme.label)
                    .lineLimit(1)
                    .frame(width: max(1, width - 12), height: 36, alignment: numeric[index] ? .trailing : .leading)
                    .padding(.horizontal, 6)
                    .overlay(alignment: .trailing) { Rectangle().fill(GrafanaTheme.border).frame(width: 1) }
            }
        }
        .background(alignment: .bottom) { Rectangle().fill(GrafanaTheme.border).frame(height: 1) }
    }
}

private struct GrafanaTimelineSegment: Identifiable {
    let id: Int
    let row: Int
    let from: Date
    let to: Date
    let value: String
    let caption: String
    let captionColor: Color
    let color: Color
}

private struct GrafanaTimelineModel {
    var rows: [String] = []
    var segments: [GrafanaTimelineSegment] = []
    /// Grafana zeichnet die Zeitleiste immer über den Zeitbereich des Panels, nicht nur
    /// über die Datenausdehnung; ohne Panelzeit bleibt die Ausdehnung als Ersatz.
    var range: (from: Date, to: Date)?
    var domain: (from: Date, to: Date)? {
        if let range, range.to > range.from { return range }
        guard let first = segments.map(\.from).min(), let last = segments.map(\.to).max() else { return nil }
        return (first, last)
    }
}

/// State-Timeline wie in Grafana Web: rechtsbuendige Reihenbeschriftung in einer
/// linken Spalte, gleichmaessig verteilte Reihen (auch leerer Serien), zusammengefasste
/// gleiche Serien (`mergeValues`) und eine schlanke Zeitskala unten.
private struct GrafanaTimelineView: View {
    let panel: GrafanaPanel
    let frames: [GrafanaFrame]
    var time: GrafanaTimeRange? = nil
    var timeZone: String? = nil

    private static let tickSteps: [Double] = [900, 1_800, 3_600, 7_200, 10_800, 21_600, 43_200, 86_400, 172_800]

    private var zone: TimeZone { GrafanaLiveTime.timeZone(timeZone) }

    var body: some View {
        let model = timelineModel()
        GeometryReader { geo in
            let widestRow = model.rows.map { Self.textWidth($0, size: 12) }.max() ?? 0
            let labelWidth = Swift.min(Swift.max(widestRow + 18, 96), Swift.max(geo.size.width * 0.45, 96))
            let axisHeight: CGFloat = 22
            // Wie in Grafana: der Chart-Bereich beginnt 17 pt unterhalb des Inhalts-
            // randes (gleicher Top-Inset wie in GrafanaTrendDrawing); die erste Reihe
            // sitzt sonst um diese Höhe höher als im Web.
            let topInset: CGFloat = 17
            let plotWidth = Swift.max(geo.size.width - labelWidth - 8, 40)
            let plotHeight = Swift.max(geo.size.height - axisHeight - topInset, 8)
            let tickDates = ticks(model, width: plotWidth)
            // Grafana verteilt die Reihen mit `distribute(count, rowHeight, SPACE_BETWEEN)`:
            // Balkenhöhe = rowHeight/Anzahl, Lücken nur zwischen den Reihen.
            let count = Swift.max(model.rows.count, 1)
            let barHeight = barRatio / CGFloat(count)
            let gap = count > 1 ? (1 - barRatio) / CGFloat(count - 1) : 0
            VStack(spacing: 0) {
                Color.clear.frame(height: topInset)
                HStack(spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        ForEach(model.rows.indices, id: \.self) { index in
                            Text(model.rows[index])
                                .font(.system(size: 12))
                                .foregroundStyle(GrafanaTheme.label)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: labelWidth, height: barHeight * plotHeight, alignment: .trailing)
                                .position(x: labelWidth / 2, y: (CGFloat(index) * (barHeight + gap) + barHeight / 2) * plotHeight)
                        }
                    }
                    .frame(width: labelWidth, height: plotHeight)
                    plot(model, ticks: tickDates, width: plotWidth, height: plotHeight,
                         barHeight: barHeight, gap: gap)
                }
                HStack(spacing: 8) {
                    Color.clear.frame(width: labelWidth)
                    axis(tickDates, model: model, width: plotWidth, height: axisHeight)
                }
            }
        }
    }

    private func plot(_ model: GrafanaTimelineModel, ticks: [Date], width: CGFloat, height: CGFloat,
                      barHeight: CGFloat, gap: CGFloat) -> some View {
        return ZStack(alignment: .topLeading) {
            ForEach(ticks, id: \.self) { tick in
                Rectangle().fill(GrafanaTheme.grid).frame(width: 1, height: height)
                    .position(x: plotX(tick, model, width), y: height / 2)
            }
            ForEach(model.segments) { segment in
                let start = plotX(segment.from, model, width)
                let end = plotX(segment.to, model, width)
                // Exakte Breite wie im Web-Canvas: keine Mindestbreite. Ein Clamp würde
                // schmale Segmente zentriert aufblähen und sich mit den Nachbarn
                // überschlagen (doppelte Fülldeckung => dunklere Bänder).
                let displayed = Swift.max(end - start, 0)
                Rectangle()
                    .fill(segment.color)
                    .frame(width: displayed, height: barHeight * height)
                    .overlay(alignment: .leading) {
                        // Wie in Grafana: Der Wertetext steht vollständig am Segmentanfang,
                        // wenn er passt; sonst wird er zeichenweise auf die längere Passende
                        // gekürzt und ganz verborgen erst, wenn nicht einmal ein Zeichen passt.
                        let caption = Self.fittedCaption(segment.caption, available: displayed - 2)
                        if valueVisible, !segment.caption.isEmpty, valueMode != "never",
                           valueMode == "always" || caption != nil {
                            Text(caption ?? segment.caption)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(segment.captionColor)
                                .lineLimit(1)
                                .padding(.leading, 2)
                        }
                    }
                    .position(x: (start + end) / 2, y: (CGFloat(segment.row) * (barHeight + gap) + barHeight / 2) * height)
                    .accessibilityLabel("\(model.rows[segment.row]), \(segment.value)")
            }
        }
        .frame(width: width, height: height)
    }

    private func axis(_ ticks: [Date], model: GrafanaTimelineModel, width: CGFloat, height: CGFloat) -> some View {
        let step = tickStep(model, width: width) ?? 3_600
        return ZStack(alignment: .topLeading) {
            ForEach(ticks, id: \.self) { tick in
                // uPlot zentriert die Beschriftung auf dem Tick und beschneidet sie nicht;
                // Randlabels ragen daher auch in die Beschriftungsspalte hinein.
                Text(axisLabel(tick, model, step: step))
                    .font(.system(size: 11))
                    .foregroundStyle(GrafanaTheme.label)
                    .fixedSize()
                    .position(x: plotX(tick, model, width), y: height / 2)
            }
        }
        .frame(width: width, height: height)
    }

    private var barRatio: CGFloat {
        let value = panel.options.number("rowHeight") ?? 0.75
        return CGFloat(Swift.min(Swift.max(value, 0.2), 1))
    }

    private func plotX(_ date: Date, _ model: GrafanaTimelineModel, _ width: CGFloat) -> CGFloat {
        guard let domain = model.domain, domain.to > domain.from else { return 0 }
        let fraction = date.timeIntervalSince(domain.from) / domain.to.timeIntervalSince(domain.from)
        return Swift.min(Swift.max(CGFloat(fraction) * width, 0), width)
    }

    private var valueMode: String { panel.options.string("showValue") ?? "auto" }

    private var valueVisible: Bool { valueMode != "never" }

    /// Kontrastfarbe wie `getContrastText`: weiß oder schwarz, je nach besserem
    /// WCAG-Kontrast zur tatsächlich gezeichneten Fläche (inkl. Fülldeckung).
    private static func ink(for hex: String?, opacity: Double) -> Color {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return .white }
        // Panel-Hintergrund #181B1F mit der Fülldeckung mischen, wie es der Canvas zeichnet.
        let background = [0.094, 0.106, 0.122]
        let channels = [16, 8, 0].enumerated().map { index, shift -> Double in
            let channel = Double((value >> UInt32(shift)) & 255) / 255
            return channel * opacity + background[index] * (1 - opacity)
        }
        let linear = channels.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        let whiteRatio = 1.05 / (luminance + 0.05)
        let blackRatio = (luminance + 0.05) / 0.05
        return whiteRatio >= blackRatio ? .white : GrafanaTheme.panelInk.color
    }

    /// Tick-Abstand waehlt Grafana nach Platz: schmale Panels bekommen seltene,
    /// breite Panels dichte Beschriftung (z. B. 30-Minuten-Ticks bei 6 h).
    private func tickStep(_ model: GrafanaTimelineModel, width: CGFloat) -> TimeInterval? {
        guard let domain = model.domain, domain.to > domain.from else { return nil }
        let span = domain.to.timeIntervalSince(domain.from)
        return Self.tickSteps.first { span / $0 * 56 <= width } ?? Self.tickSteps.last!
    }

    private func ticks(_ model: GrafanaTimelineModel, width: CGFloat) -> [Date] {
        guard let domain = model.domain, domain.to > domain.from,
              let step = tickStep(model, width: width) else { return [] }
        // uPlot richtet die Ticks an Grenzen der angezeigten Zeitzone aus (lokale
        // Mitternacht, 6-h-Marken ...), nicht am Epoch-Nullpunkt: Ein Tick sitzt auf
        // einer Zonengrenze, wenn (Tick + Offset) ein Vielfaches von step ist.
        let offset = Double(zone.secondsFromGMT(for: domain.from))
        var tick = ceil((domain.from.timeIntervalSince1970 + offset) / step) * step - offset
        var result: [Date] = []
        while tick <= domain.to.timeIntervalSince1970 {
            result.append(Date(timeIntervalSince1970: tick))
            tick += step
        }
        return result
    }

    private func axisLabel(_ date: Date, _ model: GrafanaTimelineModel, step: TimeInterval) -> String {
        guard let domain = model.domain else { return "" }
        // Wie uPlot: Datumspräfix ("12/11 12:00") nur, wenn der Zeitraum über einen
        // lokalen Tageswechsel hinwegläuft; innerhalb eines Tages reicht HH:mm.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let crossesDay = calendar.startOfDay(for: domain.to) > calendar.startOfDay(for: domain.from)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        if step < 1 { formatter.dateFormat = "HH:mm:ss.SSS" }
        else if step <= 60 { formatter.dateFormat = "HH:mm:ss" }
        else if !crossesDay { formatter.dateFormat = "HH:mm" }
        else if step <= 86_400 { formatter.dateFormat = "MM/dd HH:mm" }
        else if domain.to.timeIntervalSince(domain.from) < 365 * 86_400 { formatter.dateFormat = "MM/dd" }
        else if step < 365 * 86_400 { formatter.dateFormat = "yyyy-MM" }
        else { formatter.dateFormat = "yyyy" }
        return formatter.string(from: date)
    }

    private func timelineModel() -> GrafanaTimelineModel {
        var model = GrafanaTimelineModel()
        if let dates = time?.dates { model.range = (dates.lowerBound, dates.upperBound) }
        for frame in frames {
            let timeFields = frame.fields.filter { $0.type == "time" }
            guard let time = timeFields.first, time.values.count > 1 else { continue }
            let endTime = timeFields.dropFirst().first
            var tracks: [(name: String, labels: [String], colors: [Color], captions: [String], inks: [Color])] = []
            for field in frame.fields where field.type != "time" {
                let style = panel.style(for: field)
                // Grafana: `(fieldConfig.fillOpacity ?? 100) / 100`.
                let opacity = Swift.min(Swift.max((style.custom.number("fillOpacity") ?? 100) / 100, 0), 1)
                var labels: [String] = []
                var colors: [Color] = []
                var captions: [String] = []
                var inks: [Color] = []
                for index in 0..<min(time.values.count, field.values.count) {
                    let cell = field.values[index]
                    guard cell != .empty else {
                        labels.append("")
                        colors.append(.clear)
                        captions.append("")
                        inks.append(.clear)
                        continue
                    }
                    let label = style.label(cell)
                    let mapping = style.mapped(cell)
                    let hue = mapping?.string("color") ?? cell.number.flatMap(style.thresholdColor(for:))
                    let fallback = label.utf8.reduce(0) { ($0 + Int($1)) % 7 }
                    // displayProcessor: Mapping-Text zuerst, sonst der formatierte Rohwert.
                    let caption = mapping?.string("text") ?? label
                    labels.append(label)
                    colors.append(GrafanaTheme.color(hue, fallback: fallback).opacity(opacity))
                    captions.append(caption)
                    inks.append(Self.ink(for: hue, opacity: opacity))
                }
                tracks.append((style.name(for: field), labels, colors, captions, inks))
            }
            guard !tracks.isEmpty else { continue }
            // mergeValues fasst in Grafana nur numerische/enum Felder mit Threshold-Farbe
            // zusammen; string-Serien bleiben immer eigene Reihen. Jeder Frame bringt
            // eigene Zeilen hinzu, die Segmentzeilen starten daher hinter den bestehenden.
            let rowOffset = model.rows.count
            for track in tracks { model.rows.append(track.name) }
            for (row, primary) in tracks.enumerated() {
                var index = 0
                while index < primary.labels.count {
                    guard !primary.labels[index].isEmpty, let start = time.values[index].date else { index += 1; continue }
                    var last = index
                    while last + 1 < primary.labels.count,
                          primary.labels[last + 1] == primary.labels[index],
                          primary.colors[last + 1] == primary.colors[index] {
                        last += 1
                    }
                    if let end = segmentEnd(frame, time, endTime: endTime, at: last), end > start {
                        model.segments.append(.init(id: model.segments.count, row: rowOffset + row, from: start, to: end,
                                                    value: primary.labels[index], caption: primary.captions[index],
                                                    captionColor: primary.inks[index], color: primary.colors[index]))
                    }
                    index = last + 1
                }
            }
        }
        return model
    }

    private func segmentEnd(_ frame: GrafanaFrame, _ time: GrafanaField, endTime: GrafanaField?, at index: Int) -> Date? {
        guard let start = time.values[index].date else { return nil }
        if let end = endTime.flatMap({ frame.cell($0, at: index).date }), end > start { return end }
        if time.values.indices.contains(index + 1), let next = time.values[index + 1].date, next > start { return next }
        guard index > 0, let previous = time.values[index - 1].date else { return start.addingTimeInterval(60) }
        return start.addingTimeInterval(start.timeIntervalSince(previous))
    }

    /// Kürzung wie im Web-Canvas: voller Text, wenn er in `available` passt, sonst die
    /// längere Zeichenpräfix-Kürzung; nil erst, wenn nicht einmal ein Zeichen passt.
    private static func fittedCaption(_ text: String, available: CGFloat) -> String? {
        if textWidth(text, size: 12, medium: true) <= available { return text }
        var chars = Array(text)
        while !chars.isEmpty {
            let candidate = String(chars)
            if textWidth(candidate, size: 12, medium: true) <= available { return candidate }
            chars.removeLast()
        }
        return nil
    }

    /// Gemessene Textbreite in Systemschrift; `medium` entspricht der Balkenschrift
    /// des State-Timeline-Wertetexts (`.system(size:weight:.medium)`).
    private static func textWidth(_ text: String, size: CGFloat, medium: Bool = false) -> CGFloat {
        #if canImport(UIKit)
        let font = UIFont.systemFont(ofSize: size, weight: medium ? .medium : .regular)
        #elseif canImport(AppKit)
        let font = NSFont.systemFont(ofSize: size, weight: medium ? .medium : .regular)
        #else
        return CGFloat(text.count) * size * 0.6
        #endif
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

}

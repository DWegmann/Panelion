import Charts
import SwiftUI

struct ChartFigure: View {
    let scenario: Scenario
    let style: ChartStyle
    let range: LabRange
    let renderer: TrendRenderer
    @Binding var cursor: TrendCursorState

    var body: some View {
        Group {
            switch scenario {
            case .climate, .solar:
                TrendFigure(scenario: scenario, style: style, range: range.count, renderer: renderer, cursor: $cursor)
            case .costs:
                CostFigure(style: style, range: range.count)
            case .services:
                StatusFigure(style: style, range: range.count)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(LabColor.inset, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(LabColor.border.opacity(0.7))
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier("figure-\(style.id)")
    }
}

private struct TrendFigure: View {
    let scenario: Scenario
    let style: ChartStyle
    let range: Int
    let renderer: TrendRenderer
    @Binding var cursor: TrendCursorState

    private var series: [SeriesInfo] { scenario == .climate ? LabData.rooms : LabData.solar }
    private var points: [TrendPoint] { LabData.trends(for: scenario, range: range) }
    private var scale: TrendScale { TrendScale(scenario: scenario, range: range) }
    private var unit: String { scale.unit }
    private var selectedHour: Int? { cursor.visibleHour }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if renderer != .swiftCharts {
                DrawnTrendPlot(
                    renderer: renderer,
                    scale: scale,
                    style: style,
                    series: series,
                    points: points,
                    cursor: $cursor
                )
                .frame(height: 236)
            } else if style == .multiples {
                VStack(spacing: 5) {
                    ForEach(Array(series.enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 2) {
                            Label {
                                Text(item.name)
                            } icon: {
                                Circle().fill(item.color).frame(width: 6, height: 6)
                            }
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LabColor.secondary)
                            plot(
                                points.filter { $0.series == item.name },
                                showsTimeLabels: index == series.count - 1,
                                small: true
                            )
                        }
                    }
                }
                .frame(height: 236)
            } else {
                plot(points, showsTimeLabels: true, small: false)
                    .frame(height: 236)
            }

            HStack(spacing: 0) {
                if let selectedHour {
                    Text(LabData.timeLabel(selectedHour, range: range))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(LabColor.white)
                        .padding(.trailing, 10)
                }
                ForEach(series) { item in
                    let selectedPoint = points.first { $0.hour == selectedHour && $0.series == item.name }
                    let value = selectedPoint.map { LabData.number($0.value, digits: scenario == .climate ? 1 : 0) + " " + unit }
                    LegendItem(title: value ?? item.name, color: item.color, fullName: value == nil ? nil : item.name)
                        .padding(.trailing, 11)
                }
                if cursor.pinnedHour != nil {
                    Spacer(minLength: 0)
                    Button {
                        cursor.pin(nil)
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LabColor.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Messwertauswahl zurücksetzen")
                }
            }
            .frame(minHeight: 27)
        }
    }

    private func plot(_ displayed: [TrendPoint], showsTimeLabels: Bool, small: Bool) -> some View {
        Chart {
            if style == .area {
                ForEach(displayed) { point in
                    AreaMark(
                        x: .value("Stunde", Double(point.hour) + 0.5),
                        yStart: .value("Basis", scale.domain.lowerBound),
                        yEnd: .value(unit, point.value),
                        series: .value("Messreihe", point.series)
                    )
                    .foregroundStyle(by: .value("Messreihe", point.series))
                    .opacity(scenario == .climate ? 0.19 : 0.32)
                    .accessibilityHidden(true)
                }
            }

            ForEach(displayed) { point in
                if style == .columns {
                    BarMark(
                        x: .value("Stunde", Double(point.hour) + 0.5),
                        y: .value(unit, point.value),
                        width: .ratio(0.78)
                    )
                    .cornerRadius(2)
                    .foregroundStyle(by: .value("Messreihe", point.series))
                    .opacity(0.84)
                    .accessibilityLabel(LabData.clock(point.hour))
                } else {
                    LineMark(
                        x: .value("Stunde", Double(point.hour) + 0.5),
                        y: .value(unit, point.value),
                        series: .value("Messreihe", point.series)
                    )
                    .foregroundStyle(by: .value("Messreihe", point.series))
                    .lineStyle(StrokeStyle(lineWidth: small ? 1.65 : 2.15, lineCap: .round, lineJoin: .round))
                    .accessibilityLabel("\(point.series), \(LabData.clock(point.hour))")
                }
            }

            if let selectedHour {
                RuleMark(x: .value("Auswahl", Double(selectedHour) + 0.5))
                    .foregroundStyle(LabColor.secondary.opacity(0.60))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .accessibilityHidden(true)

                ForEach(displayed.filter { $0.hour == selectedHour }) { point in
                    PointMark(x: .value("Stunde", Double(point.hour) + 0.5), y: .value(unit, point.value))
                        .foregroundStyle(by: .value("Messreihe", point.series))
                        .symbolSize(42)
                        .accessibilityHidden(true)
                }
            }
        }
        .chartXScale(domain: Double(scale.startHour)...48)
        .chartYScale(domain: scale.domain)
        .chartForegroundStyleScale(domain: series.map(\.name), range: series.map(\.color))
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: scale.hours) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .foregroundStyle(LabColor.grid)
                if showsTimeLabels, let hour = value.as(Double.self) {
                    AxisValueLabel {
                        AxisText(text: LabData.timeLabel(Int(hour), range: range))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: small ? scale.shortTicks : scale.ticks) { value in
                AxisGridLine().foregroundStyle(LabColor.grid)
                if let number = value.as(Double.self) {
                    AxisValueLabel {
                        AxisText(text: scale.valueLabel(number))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    Rectangle()
                        .fill(.clear)
                        .frame(width: frame.width, height: frame.height)
                        .modifier(TrendPlotInteraction(cursor: $cursor) { point in
                            guard let hour = proxy.value(atX: point.x, as: Double.self) else { return nil }
                            return min(47, max(scale.startHour, Int(hour)))
                        })
                        .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .accessibilityLabel(scenario.title + " · " + style.title)
        .accessibilityHint("Wähle im Diagramm eine Stunde, um beide Ansichten zu vergleichen.")
        .accessibilityIdentifier("trend-swiftCharts")
    }
}

private struct CostPoint: Identifiable {
    let month: String
    let project: String
    let value: Double
    var id: String { "\(month)-\(project)" }
}

private struct CostFigure: View {
    let style: ChartStyle
    let range: Int

    private var months: [CostMonth] { LabData.costMonths(range: range) }
    private var monthTicks: [String] {
        if range <= 6 { return months.map(\.label) }
        return months.enumerated().compactMap { $0.offset.isMultiple(of: 2) || $0.offset == months.count - 1 ? $0.element.label : nil }
    }
    private var points: [CostPoint] {
        months.flatMap { month in
            zip(LabData.projects, month.amounts).map { project, value in
                CostPoint(month: month.label, project: project.name, value: value)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Group {
                if style == .table {
                    amountTable
                } else {
                    bars
                }
            }
            .frame(height: 236)

            HStack(spacing: 10) {
                ForEach(LabData.projects) { project in
                    let name = project.name
                    LegendItem(title: name, color: project.color)
                }
            }
            .frame(minHeight: 27)
        }
    }

    private var bars: some View {
        Chart(points) { point in
            if style == .grouped {
                BarMark(
                    x: .value("Monat", point.month),
                    y: .value("US-Dollar", point.value),
                    width: .ratio(0.82)
                )
                .position(by: .value("Projekt", point.project))
                .foregroundStyle(by: .value("Projekt", point.project))
            } else {
                BarMark(
                    x: .value("Monat", point.month),
                    y: .value("US-Dollar", point.value),
                    width: .ratio(0.66),
                    stacking: .standard
                )
                .foregroundStyle(by: .value("Projekt", point.project))
            }
        }
        .chartXScale(domain: months.map(\.label))
        .chartYScale(domain: 0...35)
        .chartForegroundStyleScale(domain: LabData.projects.map(\.name), range: LabData.projects.map(\.color))
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: monthTicks) { value in
                if let month = value.as(String.self) {
                    AxisValueLabel { AxisText(text: month) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 10, 20, 30]) { value in
                AxisGridLine().foregroundStyle(LabColor.grid)
                if let amount = value.as(Int.self) {
                    AxisValueLabel { AxisText(text: "\(amount) $") }
                }
            }
        }
        .accessibilityLabel("Projektkosten · \(style.title)")
    }

    private var amountTable: some View {
        VStack(spacing: 0) {
            costRow(month: "Monat", values: ["Home", "Monit.", "Andere", "Summe"], isHeader: true)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(months) { month in
                        costRow(month: month.label, values: (month.amounts + [month.total]).map(LabData.money))
                    }
                }
            }
        }
        .accessibilityLabel("Monatliche Projektkosten in US-Dollar")
    }

    private func costRow(month: String, values: [String], isHeader: Bool = false) -> some View {
        HStack(spacing: 3) {
            Text(month)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 32, alignment: .leading)
            ForEach(values.indices, id: \.self) { index in
                Text(values[index])
                    .font(.system(size: 10, weight: index == 3 ? .semibold : .regular, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .foregroundStyle(isHeader || index == 3 ? LabColor.white : LabColor.secondary)
                    .accessibilityLabel(isHeader ? values[index] : "\(costColumn(index)): \(values[index])")
            }
        }
        .padding(.vertical, 7)
        .background(alignment: .bottom) {
            Rectangle().fill(LabColor.grid).frame(height: 1).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isHeader ? [.isHeader] : [])
    }

    private func costColumn(_ index: Int) -> String {
        index == 3 ? "Summe" : LabData.projects[index].name
    }
}

private struct StatusFigure: View {
    let style: ChartStyle
    let range: Int

    private var spans: [StatusSpan] { LabData.statusSpans(range: range) }
    private var start: Int { style == .duration ? 0 : 24 - range }
    private var end: Int { style == .duration ? range : 24 }
    private var ticks: [Double] {
        let step = range == 24 ? 6 : range == 12 ? 3 : 2
        return stride(from: start, through: end, by: step).map(Double.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            plot
                .frame(height: 236)

            HStack(spacing: 12) {
                ForEach(ServiceState.allCases) { state in
                    LegendItem(title: state.rawValue, color: state.color)
                }
            }
            .frame(minHeight: 27)
        }
    }

    private var plot: some View {
        Chart {
            switch style {
            case .matrix:
                ForEach(LabData.statusCells(range: range, spans: spans)) { cell in
                    RectangleMark(
                        xStart: .value("Ab", Double(cell.hour) + 0.055),
                        xEnd: .value("Bis", Double(cell.hour) + 0.945),
                        y: .value("Dienst", cell.service),
                        height: .fixed(24)
                    )
                    .cornerRadius(2)
                    .foregroundStyle(cell.state.color.opacity(cell.state == .running ? 0.50 : 0.87))
                    .annotation(position: .overlay) {
                        Text(cell.state.glyph)
                            .font(.system(size: 9, weight: .black))
                            .foregroundStyle(LabColor.canvas)
                            .accessibilityHidden(true)
                    }
                    .accessibilityLabel("\(cell.service), \(LabData.clock(cell.hour)), \(cell.state.rawValue)")
                }
            case .duration:
                ForEach(LabData.statusDurations(spans: spans)) { duration in
                    RectangleMark(
                        xStart: .value("Ab", duration.start),
                        xEnd: .value("Bis", duration.end),
                        y: .value("Dienst", duration.service),
                        height: .fixed(21)
                    )
                    .foregroundStyle(duration.state.color.opacity(0.85))
                    .accessibilityLabel("\(duration.service), \(duration.state.rawValue): \(LabData.number(duration.end - duration.start, digits: 1)) Stunden")
                }
            default:
                ForEach(spans) { span in
                    RectangleMark(
                        xStart: .value("Ab", span.start),
                        xEnd: .value("Bis", span.end),
                        y: .value("Dienst", span.service),
                        height: .fixed(15)
                    )
                    .foregroundStyle(span.state.color.opacity(span.state == .running ? 0.59 : 0.96))
                    .accessibilityLabel("\(span.service), \(statusTime(span.start)) bis \(statusTime(span.end)), \(span.state.rawValue)")
                }
            }
        }
        .chartXScale(domain: Double(start)...Double(end))
        .chartYScale(domain: LabData.services)
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .foregroundStyle(LabColor.grid)
                if let hour = value.as(Double.self) {
                    AxisValueLabel {
                        AxisText(text: style == .duration ? "\(Int(hour)) Std." : statusTime(hour))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(LabColor.grid)
                if let service = value.as(String.self) {
                    AxisValueLabel { AxisText(text: service) }
                }
            }
        }
        .accessibilityLabel("Dienstestatus · \(style.title)")
    }

    private func statusTime(_ hour: Double) -> String {
        let minutes = Int((hour * 60).rounded())
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}

private struct AxisText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundStyle(LabColor.secondary)
    }
}

private struct LegendItem: View {
    let title: String
    let color: Color
    var fullName: String?

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(LabColor.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fullName.map { "\($0): \(title)" } ?? title)
    }
}

import os
import QuartzCore
import SwiftUI

enum GrafanaRenderSignposts {
    struct Work: Codable, Sendable {
        let stage: String
        let panelID: Int?
        let startedAt: TimeInterval
        let durationMs: Double
        let execution: String
    }

    struct Capture: Codable, Sendable {
        var work: [Work] = []
        var omitted = 0

        mutating func record(_ sample: Work) {
            if work.count < 256 {
                work.append(sample)
            } else {
                omitted += 1
                if let shortest = work.indices.min(by: { work[$0].durationMs < work[$1].durationMs }),
                   work[shortest].durationMs < sample.durationMs {
                    work[shortest] = sample
                }
            }
        }
    }

    private static let signposter = OSSignposter(subsystem: "eu.dwegmann.Kurvenlabor", category: "Grafana rendering")
    private static let captures = OSAllocatedUnfairLock(initialState: [UUID: Capture]())

    static func startCapture() -> UUID {
        let id = UUID()
        captures.withLock { $0[id] = Capture() }
        return id
    }

    static func finishCapture(_ id: UUID) -> Capture? {
        captures.withLock { $0.removeValue(forKey: id) }
    }

    static func measure<Result>(_ name: StaticString, panelID: Int? = nil,
                                _ work: () throws -> Result) rethrows -> Result {
        let active = captures.withLock { Array($0.keys) }
        let interval = signposter.isEnabled ? signposter.beginInterval(name, id: signposter.makeSignpostID()) : nil
        if active.isEmpty && interval == nil { return try work() }
        let startedAt = CACurrentMediaTime()
        defer {
            if let interval { signposter.endInterval(name, interval) }
            record(name, panelID: panelID, startedAt: startedAt, execution: Thread.isMainThread ? "main" : "background",
                   captures: active)
        }
        return try work()
    }

    static func measureWait<Result>(_ name: StaticString, panelID: Int?,
                                    _ work: () async throws -> Result) async rethrows -> Result {
        let active = captures.withLock { Array($0.keys) }
        guard !active.isEmpty else { return try await work() }
        let startedAt = CACurrentMediaTime()
        defer { record(name, panelID: panelID, startedAt: startedAt, execution: "asyncWait", captures: active) }
        return try await work()
    }

    private static func record(_ name: StaticString, panelID: Int?, startedAt: TimeInterval,
                               execution: String, captures active: [UUID]) {
        guard !active.isEmpty else { return }
        let elapsed = (CACurrentMediaTime() - startedAt) * 1_000
        guard elapsed >= 0.5 else { return }
        let sample = Work(stage: name.description, panelID: panelID, startedAt: startedAt,
                          durationMs: elapsed, execution: execution)
        captures.withLock { captures in
            for id in active { captures[id]?.record(sample) }
        }
    }
}

struct GrafanaPlotBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

enum GrafanaTrendForm: String, CaseIterable, Identifiable {
    case original, lines, areas, dots, bars

    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: "Grafana-Form"
        case .lines: "Linien"
        case .areas: "Flächen"
        case .dots: "Punkte"
        case .bars: "Säulen"
        }
    }

    func drawsBars(in line: GrafanaSeries) -> Bool { self == .bars || (self == .original && line.mode == "bars") }
    func drawsLine(in line: GrafanaSeries) -> Bool {
        self == .lines || self == .areas || (self == .original && line.mode != "bars" && line.mode != "points")
    }
    func drawsDots(in line: GrafanaSeries) -> Bool {
        self == .dots || (self == .original && (line.mode == "points" || (!drawsBars(in: line) && line.showsPoints)))
    }
    func fillOpacity(in line: GrafanaSeries) -> Double {
        switch self {
        case .original: line.style.opacity
        case .areas: line.style.opacity > 0 ? line.style.opacity : 0.23
        default: 0
        }
    }
}

actor GrafanaTrendShapeWorker {
    static let shared = GrafanaTrendShapeWorker()

    func completePlot(in layout: GrafanaDrawingLayout, series: [GrafanaSeries], form: GrafanaTrendForm,
                      axes: DrawingMarks, panelID: Int?) -> DrawingMarks? {
        guard !Task.isCancelled else { return nil }
        return GrafanaRenderSignposts.measure("Build chart shapes", panelID: panelID) {
            layout.appendingSeries(series, form: form, to: axes)
        }
    }
}

struct GrafanaTrendData {
    let series: [GrafanaSeries]
    let times: [Date]
    let xDomain: ClosedRange<Date>
    let yDomain: ClosedRange<Double>
    let barInterval: TimeInterval
    let xTicks: [Date]
    let yTicks: [Double]
    let timeZone: TimeZone
    let secondaryAxis: Axis?
    private let stackedValues: [Int: [Int: StackInterval]]
    private let secondarySeries: Set<Int>

    struct Axis {
        let style: GrafanaFieldStyle
        let domain: ClosedRange<Double>

        var showsLabels: Bool { style.custom.string("axisPlacement") != "hidden" }
    }

    struct StackInterval {
        let start: Double
        let end: Double
    }

    private struct StackKey: Hashable {
        let group: String
        let unit: String
        let isSecondaryAxis: Bool
        let time: Date
        let negative: Bool
        let isTimeComparison: Bool
    }

    static func prepare(panel: GrafanaPanel, frames: [GrafanaFrame], time: GrafanaTimeRange?, timeZone: String?,
                        usesDashboardOptions: Bool) -> Self {
        let series = GrafanaRenderSignposts.measure("Read time series", panelID: panel.id) {
            GrafanaSeries.read(frames, panel: panel)
        }
        return GrafanaRenderSignposts.measure("Prepare time series", panelID: panel.id) {
            Self(series: series, frames: frames, time: time, timeZone: timeZone,
                 usesDashboardOptions: usesDashboardOptions)
        }
    }

    init(series: [GrafanaSeries], frames: [GrafanaFrame], time: GrafanaTimeRange?, timeZone: String? = nil,
         usesDashboardOptions: Bool = false) {
        let frameTimes = frames.flatMap { frame in
            frame.fields.first(where: { $0.type == "time" })?.values.compactMap(\.date) ?? []
        }
        let dates = Set(frameTimes).sorted()
        let first = dates.first ?? Date(timeIntervalSince1970: 0)
        let last = dates.last ?? first
        let domain = time?.dates ?? first...(last > first ? last : first.addingTimeInterval(1))
        let times = dates.filter { domain.contains($0) }
        let duration = domain.upperBound.timeIntervalSince(domain.lowerBound)
        // Grafana's aligned bars use the smallest separation between neighboring timestamps.
        let barInterval = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }.min() ?? max(1, duration / 8)
        self.init(series: series, times: times, domain: domain, barInterval: barInterval,
                  timeZone: GrafanaLiveTime.timeZone(timeZone), usesDashboardOptions: usesDashboardOptions)
    }

    func isolating(_ series: GrafanaSeries) -> Self {
        Self(series: [series], times: times, domain: xDomain, barInterval: barInterval, timeZone: timeZone,
             usesDashboardOptions: false)
    }

    private init(series: [GrafanaSeries], times: [Date], domain: ClosedRange<Date>, barInterval: TimeInterval,
                 timeZone: TimeZone, usesDashboardOptions: Bool) {
        self.series = series
        self.times = times
        self.timeZone = timeZone
        self.barInterval = barInterval
        xDomain = domain
        let duration = domain.upperBound.timeIntervalSince(domain.lowerBound)
        xTicks = (0...4).map { domain.lowerBound.addingTimeInterval(duration * Double($0) / 4) }

        let primaryStyle = series.first?.style
        let primaryIsRight = primaryStyle?.custom.string("axisPlacement") == "right"
        let otherSide = primaryIsRight ? "left" : "right"
        let secondary = usesDashboardOptions ? series.dropFirst().filter { line in
            let placement = line.style.custom.string("axisPlacement") ?? "auto"
            return placement == otherSide || (placement == "auto" && line.style.unit != primaryStyle?.unit)
        } : []
        let secondaryIDs = Set(secondary.map(\.id))
        secondarySeries = secondaryIDs
        let stacks = usesDashboardOptions ? Self.stacks(for: series, secondaryIDs: secondaryIDs) : [:]
        stackedValues = stacks
        let bounds = Self.domain(for: series.filter { !secondaryIDs.contains($0.id) }, stacks: stacks, visibleTime: domain)
        yDomain = bounds
        yTicks = Self.ticks(in: bounds)
        if let style = secondary.first?.style {
            let domain = Self.domain(for: secondary, stacks: stacks, visibleTime: domain)
            secondaryAxis = Axis(style: style, domain: domain)
        } else {
            secondaryAxis = nil
        }
    }

    private static func domain(for series: [GrafanaSeries], stacks: [Int: [Int: StackInterval]],
                               visibleTime: ClosedRange<Date>) -> ClosedRange<Double> {
        var minimum = Double.infinity
        var maximum = -Double.infinity
        for line in series {
            for point in line.points where visibleTime.contains(point.time) {
                let plottedValue = stacks[line.id]?[point.id]?.end ?? point.value
                minimum = min(minimum, plottedValue)
                maximum = max(maximum, plottedValue)
            }
            // A line can cross the viewport even when neither endpoint is inside it.
            // Include its clipped boundary values in the axis range, as Grafana does.
            if line.style.custom.string("drawStyle") != "bars" {
                let points = line.points.sorted { $0.time < $1.time }
                for (left, right) in zip(points, points.dropFirst()) where left.segment == right.segment && left.time < right.time {
                    for boundary in [visibleTime.lowerBound, visibleTime.upperBound]
                    where left.time < boundary && boundary < right.time {
                        let start = stacks[line.id]?[left.id]?.end ?? left.value
                        let end = stacks[line.id]?[right.id]?.end ?? right.value
                        let fraction = boundary.timeIntervalSince(left.time) / right.time.timeIntervalSince(left.time)
                        let value: Double
                        switch line.interpolationName {
                        case "stepBefore": value = end
                        case "stepAfter": value = start
                        default: value = start + (end - start) * fraction
                        }
                        minimum = min(minimum, value)
                        maximum = max(maximum, value)
                    }
                }
            }
        }
        if !minimum.isFinite || !maximum.isFinite { (minimum, maximum) = (0, 1) }
        let style = series.first?.style
        if style?.custom["axisCenteredZero"] as? Bool == true {
            let extent = max(abs(minimum), abs(maximum))
            (minimum, maximum) = (-extent, extent)
        }

        let hardMin = series.compactMap { $0.style.min }.min()
        let hardMax = series.compactMap { $0.style.max }.max()
        let span = (hardMax ?? maximum) - (hardMin ?? minimum)
        let padding = span > 0 ? span * 0.1 : max(abs(minimum) * 0.1, 1e-12)
        let increment = pow(10, floor(log10(span > 0 ? span : padding)) - 1)
        let paddedMin = floor((minimum - padding) / increment) * increment
        let paddedMax = ceil((maximum + padding) / increment) * increment
        let softMin = style?.custom.number("axisSoftMin") ?? minimum
        let softMax = style?.custom.number("axisSoftMax") ?? maximum
        let adjustedMin = minimum < 0 && abs(minimum) < padding ? minimum : paddedMin
        let lower = hardMin ?? min(minimum >= 0 ? max(0, paddedMin) : adjustedMin, softMin)
        let upper = hardMax ?? max(maximum <= 0 ? min(0, paddedMax) : paddedMax, softMax)
        guard lower.isFinite, upper.isFinite, upper > lower else { return 0...100 }
        return lower...upper
    }

    var axisStyle: GrafanaFieldStyle? { series.first?.style }
    var showsYAxis: Bool { axisStyle?.custom.string("axisPlacement") != "hidden" }
    var rightAxis: Bool { axisStyle?.custom.string("axisPlacement") == "right" }
    var showsAxisGrid: Bool { axisStyle?.custom["axisGridShow"] as? Bool != false }
    func domain(for line: GrafanaSeries) -> ClosedRange<Double> {
        secondarySeries.contains(line.id) ? secondaryAxis?.domain ?? yDomain : yDomain
    }

    func usesRightAxis(_ line: GrafanaSeries) -> Bool {
        secondarySeries.contains(line.id) ? !rightAxis : rightAxis
    }
    var thresholds: [(value: Double, ink: ChartInk, dash: [CGFloat])] {
        let mode = axisStyle?.thresholdMode ?? "off"
        guard mode.hasPrefix("line") || mode.hasPrefix("dashed") else { return [] }
        let dash: [CGFloat] = mode.hasPrefix("dashed") ? [5, 5] : []
        return (axisStyle?.thresholds(in: yDomain) ?? []).dropFirst().compactMap { step in
            guard let value = step.value, yDomain.contains(value) else { return nil }
            return (value, GrafanaTheme.ink(step.color), dash)
        }
    }

    var thresholdBands: [(range: ClosedRange<Double>, ink: ChartInk)] {
        guard let axisStyle, axisStyle.thresholdMode.contains("area") else { return [] }
        let steps = axisStyle.thresholds(in: yDomain)
        return steps.indices.compactMap { index in
            let start = index == 0 ? yDomain.lowerBound : max(yDomain.lowerBound, steps[index].value ?? yDomain.lowerBound)
            let end = min(yDomain.upperBound, steps.dropFirst(index + 1).first?.value ?? yDomain.upperBound)
            guard start < end else { return nil }
            return (start...end, GrafanaTheme.ink(steps[index].color))
        }
    }

    func label(at date: Date) -> String {
        var format = Date.ISO8601FormatStyle().year().month().day()
            .time(includingFractionalSeconds: false).timeSeparator(.colon).dateTimeSeparator(.space)
        format.timeZone = timeZone
        return date.formatted(format)
    }

    func axisLabel(at date: Date) -> String {
        let duration = xDomain.upperBound.timeIntervalSince(xDomain.lowerBound)
        return GrafanaTimeAxis(domain: xDomain, timeZone: timeZone, width: 0).format(for: duration / 4).string(from: date)
    }

    func time(at index: Int?) -> Date? {
        guard let index, times.indices.contains(index) else { return nil }
        return times[index]
    }

    func nearestIndex(to time: Date) -> Int? {
        guard !times.isEmpty else { return nil }
        var lower = 0
        var upper = times.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if times[middle] < time { lower = middle + 1 } else { upper = middle }
        }
        if lower == 0 { return 0 }
        if lower == times.count { return times.count - 1 }
        return time.timeIntervalSince(times[lower - 1]) <= times[lower].timeIntervalSince(time) ? lower - 1 : lower
    }

    func stack(for point: GrafanaPoint, in line: GrafanaSeries) -> StackInterval? {
        stackedValues[line.id]?[point.id]
    }

    func bar(for point: GrafanaPoint, in line: GrafanaSeries, usesStack: Bool = false) -> (time: ClosedRange<Date>, value: ClosedRange<Double>)? {
        let width = min(max(line.style.custom.number("barWidthFactor") ?? 0.76, 0.1), 1)
        let alignment = min(1, max(-1, line.style.custom.number("barAlignment") ?? 0))
        let half = barInterval * width / 2
        let center = point.time.addingTimeInterval(alignment * barInterval / 2)
        let start = max(xDomain.lowerBound, center.addingTimeInterval(-half))
        let end = min(xDomain.upperBound, center.addingTimeInterval(half))
        let stack = usesStack ? stack(for: point, in: line) : nil
        let base = stack?.start ?? 0
        let value = stack?.end ?? point.value
        let domain = domain(for: line)
        let bottom = max(domain.lowerBound, min(base, value))
        let top = min(domain.upperBound, max(base, value))
        guard start < end, bottom < top || (value == 0 && base == 0 && domain.contains(0) && line.style.lineWidth > 0) else { return nil }
        return (start...end, bottom...top)
    }

    private static func stacks(for series: [GrafanaSeries], secondaryIDs: Set<Int>) -> [Int: [Int: StackInterval]] {
        var totals: [StackKey: Double] = [:]
        var result: [Int: [Int: StackInterval]] = [:]
        for line in series {
            let config = line.style.custom.object("stacking")
            guard config.string("mode") == "normal" else { continue }
            let group = config.string("group") ?? "A"
            for point in line.points {
                let key = StackKey(group: group, unit: line.style.unit, isSecondaryAxis: secondaryIDs.contains(line.id), time: point.time, negative: point.value < 0,
                                   isTimeComparison: line.isTimeComparison)
                let start = totals[key, default: 0]
                let end = start + point.value
                guard end.isFinite else { continue }
                totals[key] = end
                result[line.id, default: [:]][point.id] = StackInterval(start: start, end: end)
            }
        }
        return result
    }

    static func ticks(in domain: ClosedRange<Double>, minimumFraction: Double = 0.25, wholeNumbers: Bool = false,
                      binary: Bool = false) -> [Double] {
        let span = domain.upperBound - domain.lowerBound
        guard span.isFinite, span > 0 else { return [] }
        let ideal = max(wholeNumbers ? 1 : 0, span * minimumFraction)
        let magnitude = pow(10, floor(log10(ideal)))
        let step = binary ? pow(2, ceil(log2(ideal))) : ([1.0, 2, 2.5, 5, 10].first {
            let candidate = $0 * magnitude
            return candidate >= ideal && (!wholeNumbers || candidate == candidate.rounded())
        } ?? 10) * magnitude
        guard step.isFinite, step > 0 else { return [domain.lowerBound, domain.upperBound] }
        let first = ceil(domain.lowerBound / step - 1e-9)
        let last = floor(domain.upperBound / step + 1e-9)
        guard first <= last else { return [domain.lowerBound, domain.upperBound] }
        let ticks = (0...Int(min(last - first, 99))).map { (first + Double($0)) * step }
        return ticks.count >= 2 ? ticks : [domain.lowerBound, domain.upperBound]
    }
}

private extension GrafanaFieldStyle {
    var thresholdMode: String { custom.object("thresholdsStyle").string("mode") ?? "off" }

    func thresholds(in domain: ClosedRange<Double>) -> [(value: Double?, color: String)] {
        if config.object("thresholds").string("mode") != "percentage" { return thresholds }
        let span = domain.upperBound - domain.lowerBound
        return thresholds.map { step in
            (step.value.map { domain.lowerBound + $0 * span / 100 }, step.color)
        }
    }
}

private struct GrafanaTimeAxis {
    let domain: ClosedRange<Date>
    let timeZone: TimeZone
    let width: CGFloat

    private let day: TimeInterval = 86_400

    // Canvas advances of Inter Regular at Grafana's 12-point axis font size.
    private static let timeLabelAdvances: [Character: CGFloat] = [
        "0": 7.570, "1": 4.881, "2": 7.318, "3": 7.412, "4": 7.752,
        "5": 7.119, "6": 7.441, "7": 6.791, "8": 7.424, "9": 7.441,
        "/": 4.324, ":": 3.457, " ": 3.375, ".": 3.457, "-": 5.520
    ]

    private var duration: TimeInterval { domain.upperBound.timeIntervalSince(domain.lowerBound) }

    func format(for step: TimeInterval) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = if step < 1 { "HH:mm:ss.SSS" }
        else if step <= 60 { "HH:mm:ss" }
        else if duration <= day { "HH:mm" }
        else if step <= day { "MM/dd HH:mm" }
        else if duration < 365 * day { "MM/dd" }
        else if step < 365 * day { "yyyy-MM" }
        else { "yyyy" }
        return formatter
    }

    var labels: [(date: Date, title: String)] {
        let sampleFormat = format(for: duration * 40 / max(1, width))
        let sample = sampleFormat.string(from: domain.upperBound)
        let spacing = sample.reduce(CGFloat(18)) { width, character in
            width + (Self.timeLabelAdvances[character] ?? DrawingLabelFont.grafana.width(of: String(character)))
        }
        let minimumStep = duration * spacing / max(1, width)
        let secondSteps: [TimeInterval] = [0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5,
                                           1, 5, 10, 15, 30, 60, 300, 600, 900, 1_800,
                                           3_600, 7_200, 10_800, 14_400, 21_600, 28_800, 43_200]
        let daySteps: [TimeInterval] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15]
        let monthSteps: [TimeInterval] = [1, 2, 3, 4, 6]
        let yearSteps: [TimeInterval] = [1, 2, 5, 10, 25, 50, 100]
        let increments = secondSteps + daySteps.map { $0 * day }
            + monthSteps.map { $0 * 30 * day } + yearSteps.map { $0 * 365 * day }
        let step = increments.first { $0 >= minimumStep } ?? minimumStep
        let fmt = format(for: step)
        return dates(step: step).map { ($0, fmt.string(from: $0)) }
    }

    private func dates(step: TimeInterval) -> [Date] {
        guard step > 0 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let lower = domain.lowerBound
        let upper = domain.upperBound
        let component: Calendar.Component = step >= 365 * day ? .year : step >= 30 * day ? .month : .day
        guard let base = calendar.dateInterval(of: component, for: lower)?.start else { return [] }
        let result: [Date]
        if step >= day {
            let divisor = component == .year ? 365 * day : component == .month ? 30 * day : day
            let amount = max(1, Int(step / divisor))
            let first = lower == base ? 0 : component == .day ? 1 : amount
            result = (0..<100).lazy
                .compactMap { calendar.date(byAdding: component, value: first + $0 * amount, to: base) }
                .prefix(while: { $0 <= upper }).map { $0 }
        } else {
            let first = ceil(lower.timeIntervalSince(base) / step - 1e-9) * step
            result = (0..<100).lazy.map { base.addingTimeInterval(first + Double($0) * step) }
                .prefix(while: { $0 <= upper }).map { $0 }
        }
        return result.isEmpty ? [lower] : result
    }
}

struct GrafanaDrawingLayout {
    let size: CGSize
    let model: GrafanaTrendData
    let plot: CGRect
    let displayScale: CGFloat
    private let compact: Bool
    private let primaryTicks: [(value: Double, title: String)]
    private let secondaryTicks: [(value: Double, title: String)]

    init(size: CGSize, model: GrafanaTrendData, displayScale: CGFloat = 2, compact: Bool = false) {
        self.size = size
        self.model = model
        self.displayScale = displayScale
        self.compact = compact
        let secondaryVisible = model.secondaryAxis?.showsLabels == true
        let top: CGFloat = compact ? 8 : 17
        let bottom: CGFloat = compact ? 18 : 22
        let height = max(1, size.height - top - bottom)
        primaryTicks = model.showsYAxis ? Self.valueTicks(in: model.yDomain, style: model.axisStyle, height: height) : []
        secondaryTicks = if secondaryVisible, let axis = model.secondaryAxis {
            Self.valueTicks(in: axis.domain, style: axis.style, height: height)
        } else { [] }
        if compact {
            plot = CGRect(x: 6, y: top, width: max(1, size.width - 12), height: height)
            return
        }
        let offsets = zip([primaryTicks, secondaryTicks], [model.axisStyle, model.secondaryAxis?.style]).map { ticks, style -> CGFloat in
            guard let widest = ticks.map({ DrawingLabelFont.grafana.width(of: $0.title) }).max() else { return 9 }
            let captionWidth: CGFloat = style?.custom.string("axisLabel")?.isEmpty == false ? 28 : 0
            let ticksWidth = style?.custom.number("axisWidth") ?? (min(size.width * 0.4, ceil(widest)) + 10)
            return max(0, ticksWidth) + captionWidth
        }
        let left = offsets[model.rightAxis ? 1 : 0]
        let right = offsets[model.rightAxis ? 0 : 1]
        plot = CGRect(x: left, y: top, width: max(1, size.width - left - right), height: height)
    }

    private static func valueTicks(in domain: ClosedRange<Double>, style: GrafanaFieldStyle?, height: CGFloat)
        -> [(value: Double, title: String)] {
        guard let style else { return [] }
        let spacing = height <= 150 ? 15.0 : 30.0
        let ticks = GrafanaTrendData.ticks(in: domain, minimumFraction: min(1, spacing / height),
                                          wholeNumbers: style.config.number("decimals") == 0, binary: style.unit == "bytes")
        let step = ticks.count >= 2 ? ticks[1] - ticks[0] : 1
        let decimals = (0...6).first { places in
            let scaled = step * pow(10, Double(places))
            return abs(scaled - scaled.rounded()) < 1e-8
        } ?? 6
        return ticks.map { ($0, style.chartLabel($0, decimals: decimals)) }
    }

    func x(_ date: Date) -> Double {
        let duration = model.xDomain.upperBound.timeIntervalSince(model.xDomain.lowerBound)
        return plot.minX + date.timeIntervalSince(model.xDomain.lowerBound) / duration * plot.width
    }

    func y(_ value: Double, domain: ClosedRange<Double>? = nil) -> Double {
        let domain = domain ?? model.yDomain
        let fraction = (value - domain.lowerBound) / (domain.upperBound - domain.lowerBound)
        return plot.maxY - min(1, max(0, fraction)) * plot.height
    }

    func index(at point: CGPoint) -> Int? {
        let duration = model.xDomain.upperBound.timeIntervalSince(model.xDomain.lowerBound)
        let offset = min(1, max(0, point.x / plot.width))
        return model.nearestIndex(to: model.xDomain.lowerBound.addingTimeInterval(offset * duration))
    }

    func plotMarks(series: [GrafanaSeries], form: GrafanaTrendForm) -> DrawingMarks {
        appendingSeries(series, form: form, to: axisMarks())
    }

    func axisMarks() -> DrawingMarks {
        var marks = DrawingMarks()
        for band in model.thresholdBands {
            let bottom = y(band.range.lowerBound)
            let top = y(band.range.upperBound)
            let points: [DrawingPoint] = [.init(x: plot.minX, y: top), .init(x: plot.maxX, y: top),
                                          .init(x: plot.maxX, y: bottom), .init(x: plot.minX, y: bottom)]
            marks.paths.append(.init(points: points, ink: band.ink, opacity: 0.15, filled: true))
        }
        let xLabels = GrafanaTimeAxis(domain: model.xDomain, timeZone: model.timeZone, width: plot.width).labels
        let gridWidth = 1 / max(1, displayScale)
        for (date, title) in xLabels {
            let column = x(date)
            marks.paths.append(.init(points: [.init(x: column, y: plot.minY), .init(x: column, y: plot.maxY + 4)],
                                     ink: GrafanaTheme.gridInk, width: gridWidth))
            let half = DrawingLabelFont.grafana.width(of: title) / 2
            let labelX = min(max(column, half), max(half, size.width - half))
            marks.labels.append(.init(point: .init(x: labelX, y: plot.maxY + (compact ? 12 : 17)), text: title, alignment: .center))
        }
        for (value, title) in primaryTicks {
            let row = y(value)
            let tickStart = model.rightAxis ? plot.maxX : plot.minX - 4
            let tickEnd = model.rightAxis ? plot.maxX + 4 : plot.minX
            let from = model.showsAxisGrid ? min(tickStart, plot.minX) : tickStart
            let to = model.showsAxisGrid ? max(tickEnd, plot.maxX) : tickEnd
            marks.paths.append(.init(points: [.init(x: from, y: row), .init(x: to, y: row)],
                                     ink: GrafanaTheme.gridInk, width: gridWidth))
            guard !compact else { continue }
            guard row >= plot.minY - 0.1, row <= plot.maxY + 0.1 else { continue }
            let labelX = model.rightAxis ? plot.maxX + 9 : plot.minX - 9
            marks.labels.append(.init(point: .init(x: labelX, y: row), text: title,
                                      alignment: model.rightAxis ? .left : .right))
        }
        if !compact, let axis = model.secondaryAxis {
            let labelX = model.rightAxis ? plot.minX - 9 : plot.maxX + 9
            for (value, title) in secondaryTicks {
                let row = y(value, domain: axis.domain)
                guard row >= plot.minY - 0.1, row <= plot.maxY + 0.1 else { continue }
                marks.labels.append(.init(point: .init(x: labelX, y: row), text: title,
                                          alignment: model.rightAxis ? .right : .left))
            }
        }
        if !compact {
            addAxisTitle(model.axisStyle, right: model.rightAxis, visible: model.showsYAxis, to: &marks)
            addAxisTitle(model.secondaryAxis?.style, right: !model.rightAxis,
                         visible: model.secondaryAxis?.showsLabels == true, to: &marks)
        }
        for step in model.thresholds {
            let row = y(step.value)
            marks.paths.append(.init(points: [.init(x: plot.minX, y: row), .init(x: plot.maxX, y: row)],
                                     ink: step.ink, opacity: 0.7, dash: step.dash))
        }

        return marks
    }

    func appendingSeries(_ series: [GrafanaSeries], form: GrafanaTrendForm, to axes: DrawingMarks) -> DrawingMarks {
        var marks = axes
        let gridWidth = 1 / max(1, displayScale)
        for line in series {
            if form.drawsBars(in: line) {
                for sample in line.points {
                    guard let bounds = model.bar(for: sample, in: line, usesStack: form == .original) else { continue }
                    let domain = model.domain(for: line)
                    let rawFrom = x(bounds.time.lowerBound)
                    let rawTo = x(bounds.time.upperBound)
                    // Adjacent subpixel bars in uPlot fill their time slot rather than
                    // leaving antialiased gaps that make dense stacks look translucent.
                    let narrow = rawTo - rawFrom < 2 * gridWidth
                    let factor = max(0.1, min(1, line.style.custom.number("barWidthFactor") ?? 0.6))
                    let barWidth = narrow ? max(gridWidth, (rawTo - rawFrom) / factor) : rawTo - rawFrom
                    let from = narrow ? (rawFrom + rawTo - barWidth) / 2 : rawFrom
                    let to = from + barWidth
                    let bottom = y(bounds.value.lowerBound, domain: domain)
                    let top = y(bounds.value.upperBound, domain: domain)
                    let barTop = top == bottom ? max(plot.minY, top - gridWidth) : top
                    let barBottom = barTop == bottom ? min(plot.maxY, bottom + gridWidth) : bottom
                    let corners: [DrawingPoint] = [.init(x: from, y: barTop), .init(x: to, y: barTop),
                                                   .init(x: to, y: barBottom), .init(x: from, y: barBottom)]
                    marks.paths.append(.init(points: corners, ink: line.ink,
                                             opacity: line.style.opacity > 0 ? line.style.opacity : 1, filled: true))
                }
            } else {
                if form.drawsLine(in: line) {
                    appendCurves(line, form: form, marks: &marks)
                }
                let automatic = form == .original && (line.style.custom.string("showPoints") ?? "auto") == "auto"
                if form.drawsDots(in: line) || automatic {
                    let all = form.drawsDots(in: line) || showsAutomaticPoints(in: line)
                    let showIsolated = line.style.custom["spanNulls"] as? Bool != true
                    let radius = line.dotRadius
                    let visible = line.points.filter { model.xDomain.contains($0.time) }
                    for (index, sample) in visible.enumerated() where all ||
                        (showIsolated &&
                         (index == 0 || visible[index - 1].segment != sample.segment) &&
                         (index == visible.count - 1 || visible[index + 1].segment != sample.segment)) {
                        marks.dots.append(.init(point: point(sample, in: line, usesStack: form == .original), ink: line.ink, radius: radius))
                    }
                }
            }
        }
        return marks
    }

    private func showsAutomaticPoints(in line: GrafanaSeries) -> Bool {
        guard let first = model.times.first, let last = model.times.last else { return false }
        let minimumSpacing = 2 * line.defaultPointDiameter
        return Double(model.times.count - 1) * minimumSpacing <= x(last) - x(first)
    }

    private func addAxisTitle(_ style: GrafanaFieldStyle?, right: Bool, visible: Bool, to marks: inout DrawingMarks) {
        guard visible, let title = style?.custom.string("axisLabel"), !title.isEmpty else { return }
        marks.labels.append(.init(point: .init(x: right ? size.width - 7 : 7, y: plot.midY),
                                  text: title, alignment: .center, rotation: right ? 90 : -90))
    }

    func cursorMarks(series: [GrafanaSeries], selection: Date?, form: GrafanaTrendForm) -> DrawingMarks {
        guard let selection else { return DrawingMarks() }
        var marks = DrawingMarks()
        let column = x(selection)
        marks.paths = [.init(points: [.init(x: column, y: plot.minY), .init(x: column, y: plot.maxY)],
                             ink: GrafanaTheme.labelInk, opacity: 0.72, dash: [4, 3])]
        marks.dots = series.compactMap { line in
            guard let selected = line.point(at: selection) else { return nil }
            return .init(point: point(selected, in: line, usesStack: form == .original), ink: line.ink, radius: 3)
        }
        return marks
    }

    private func point(_ sample: GrafanaPoint, in line: GrafanaSeries, usesStack: Bool) -> DrawingPoint {
        let value = usesStack ? model.stack(for: sample, in: line)?.end ?? sample.value : sample.value
        return .init(x: x(sample.time), y: y(value, domain: model.domain(for: line)))
    }

    private func appendCurves(_ line: GrafanaSeries, form: GrafanaTrendForm, marks: inout DrawingMarks) {
        let groups = Dictionary(grouping: line.points, by: \.segment)
        let opacity = form.fillOpacity(in: line)
        for key in groups.keys.sorted() {
            let group = (groups[key] ?? []).sorted { $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }
            guard let firstVisible = group.firstIndex(where: { $0.time >= model.xDomain.lowerBound }),
                  let lastVisible = group.lastIndex(where: { $0.time <= model.xDomain.upperBound }),
                  firstVisible <= lastVisible + 1 else { continue }
            let samples = Array(group[max(0, firstVisible - 1)...min(group.count - 1, lastVisible + 1)])
            let points = clipToPlot(interpolate(samples.map { point($0, in: line, usesStack: form == .original) }, mode: line.interpolationName))
            guard let first = points.first, let last = points.last else { continue }
            if opacity > 0 {
                let baseline: [DrawingPoint]
                if form == .original, let firstSample = samples.first, model.stack(for: firstSample, in: line) != nil {
                    let domain = model.domain(for: line)
                    baseline = clipToPlot(interpolate(samples.map { .init(x: x($0.time), y: y(model.stack(for: $0, in: line)?.start ?? 0, domain: domain)) },
                                                      mode: line.interpolationName))
                } else {
                    baseline = [.init(x: first.x, y: plot.maxY), .init(x: last.x, y: plot.maxY)]
                }
                marks.paths.append(.init(points: points + baseline.reversed(), ink: line.ink, opacity: opacity, filled: true))
            }
            if line.style.lineWidth > 0 {
                marks.paths.append(.init(points: points, ink: line.ink, width: line.style.lineWidth,
                                         dash: line.dashes))
            }
        }
    }

    private func clipToPlot(_ points: [DrawingPoint]) -> [DrawingPoint] {
        guard let first = points.first else { return [] }
        var result: [DrawingPoint] = (plot.minX...plot.maxX).contains(first.x) ? [first] : []
        for (start, end) in zip(points, points.dropFirst()) {
            if end.x > start.x {
                for boundary in [plot.minX, plot.maxX] where start.x < boundary && end.x > boundary {
                    let fraction = (boundary - start.x) / (end.x - start.x)
                    result.append(.init(x: boundary, y: start.y + fraction * (end.y - start.y)))
                }
            }
            if (plot.minX...plot.maxX).contains(end.x) { result.append(end) }
        }
        return result
    }

    private func interpolate(_ points: [DrawingPoint], mode: String) -> [DrawingPoint] {
        guard let first = points.first, points.count > 1 else { return points }
        switch mode {
        case "stepBefore", "stepAfter":
            var path = [first]
            for (start, end) in zip(points, points.dropFirst()) {
                let corner = mode == "stepBefore" ? DrawingPoint(x: start.x, y: end.y) : DrawingPoint(x: end.x, y: start.y)
                path.append(corner)
                path.append(end)
            }
            return path
        case "smooth":
            // Match Grafana's monotone cubic interpolation, including uneven sample spacing.
            guard points.count > 2 else { return points }
            let intervals = zip(points, points.dropFirst()).map { $1.x - $0.x }
            let slopes = zip(points, points.dropFirst()).enumerated().map { index, pair in
                intervals[index] > 0 ? (pair.1.y - pair.0.y) / intervals[index] : 0
            }
            var tangents = Array(repeating: 0.0, count: points.count)
            tangents[0] = slopes[0]
            tangents[points.count - 1] = slopes[slopes.count - 1]
            for index in 1..<(points.count - 1) {
                let before = slopes[index - 1], after = slopes[index]
                let left = intervals[index - 1], right = intervals[index]
                if left > 0, right > 0, before != 0, after != 0, (before > 0) == (after > 0) {
                    let tangent = 3 * (left + right) / ((2 * right + left) / before + (right + 2 * left) / after)
                    tangents[index] = tangent.isFinite ? tangent : 0
                }
            }
            var path = [first]
            for (index, next) in points.dropFirst().enumerated() {
                let current = points[index]
                let m0 = tangents[index] * intervals[index]
                let m1 = tangents[index + 1] * intervals[index]
                for step in 1...8 {
                    let t = Double(step) / 8
                    let t2 = t * t
                    let t3 = t2 * t
                    let interpolated = (2 * t3 - 3 * t2 + 1) * current.y + (t3 - 2 * t2 + t) * m0
                        + (-2 * t3 + 3 * t2) * next.y + (t3 - t2) * m1
                    path.append(.init(x: current.x + t * (next.x - current.x), y: interpolated))
                }
            }
            return path
        default:
            return points
        }
    }
}

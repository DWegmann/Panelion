import Foundation
import CoreFoundation

typealias GrafanaJSON = [String: Any]

enum GrafanaImportError: LocalizedError {
    case dashboard, frames, tooLarge

    var errorDescription: String? {
        switch self {
        case .dashboard: "Die Datei enthält kein erkanntes Grafana-Dashboard oder Panel."
        case .frames: "Die Datei enthält keine Grafana-Datenframes. Wähle im Panel-Inspektor „Panel data JSON“."
        case .tooLarge: "Die JSON-Datei ist größer als 25 MB."
        }
    }
}

struct GrafanaDashboard {
    let title: String
    let uid: String?
    let model: String
    let time: GrafanaTimeRange?
    let layout: GrafanaLayout
    var timeZone: String? = nil
    var refreshInterval: String? = nil

    var panelCount: Int { layout.panelCount }
}

struct GrafanaTimeRange {
    let from: String
    let to: String
    var allowsPanelTimeFrom = true

    var dates: ClosedRange<Date>? {
        guard let start = GrafanaCell.text(from).date, let end = GrafanaCell.text(to).date, start < end else { return nil }
        return start...end
    }

    var label: String {
        if let dates {
            let calendar = Calendar(identifier: .gregorian)
            let style = Date.FormatStyle(date: .abbreviated, time: .shortened, calendar: calendar)
            return dates.lowerBound.formatted(style) + " – " + dates.upperBound.formatted(style)
        }
        return from + " – " + to
    }

    var urlParameters: [URLQueryItem] {
        if let dates {
            return [
                URLQueryItem(name: "from", value: String(Int64(dates.lowerBound.timeIntervalSince1970 * 1_000))),
                URLQueryItem(name: "to", value: String(Int64(dates.upperBound.timeIntervalSince1970 * 1_000)))
            ]
        }
        return [URLQueryItem(name: "from", value: from), URLQueryItem(name: "to", value: to)]
    }
}

indirect enum GrafanaLayout {
    case grid([GrafanaPlacement])
    case groups([GrafanaGroup], tabs: Bool)

    var panelCount: Int {
        switch self {
        case .grid(let entries): entries.count
        case .groups(let groups, _): groups.reduce(0) { $0 + $1.layout.panelCount }
        }
    }
}

struct GrafanaGroup: Identifiable {
    let id: Int
    let title: String
    let expanded: Bool
    let layout: GrafanaLayout
    var rowKey: String? = nil
}

struct GrafanaPlacement: Identifiable {
    let id: Int
    let panel: GrafanaPanel
    let x: Int
    let y: Int
    let width: Int
    let height: Int
}

extension GrafanaGroup {
    func path(in parent: String) -> String {
        parent + "/" + (rowKey ?? "group-\(id)")
    }
}

extension GrafanaPlacement {
    func path(in parent: String) -> String {
        let key = panel.id.map(String.init) ?? panel.key
        return parent + "/panel-\(key)-\(id)"
    }
}

struct GrafanaPanel {
    let key: String
    let id: Int?
    let title: String
    let type: String
    let options: GrafanaJSON
    let fieldConfig: GrafanaJSON
    let snapshot: [GrafanaFrame]
    let queries: Int
    let liveQuery: GrafanaLiveQuery

    var isText: Bool { type == "text" }
    var isSupported: Bool {
        ["timeseries", "graph", "barchart", "stat", "gauge", "bargauge", "table", "state-timeline", "text"].contains(type)
    }

    func style(for field: GrafanaField) -> GrafanaFieldStyle {
        var config = field.config.merging(fieldConfig.object("defaults")) { _, dashboard in dashboard }
        for rule in fieldConfig.objects("overrides") {
            let matcher = rule.object("matcher")
            guard matches(matcher, field: field) else { continue }
            for property in rule.objects("properties") {
                if let path = property.string("id"), let value = property["value"] {
                    if path.hasPrefix("custom.") {
                        var custom = config.object("custom")
                        custom[String(path.dropFirst(7))] = value
                        config["custom"] = custom
                    } else {
                        config[path] = value
                    }
                }
            }
        }
        return GrafanaFieldStyle(config: config)
    }

    private func matches(_ matcher: GrafanaJSON, field: GrafanaField) -> Bool {
        let options = matcher.string("options") ?? ""
        switch matcher.string("id") {
        case "byName": return options == field.name || options == field.seriesName
        case "byType": return options == field.type
        case "byFrameRefID": return options == field.refID
        case "byRegexp":
            let pattern = options.hasPrefix("/") && options.hasSuffix("/") && options.count > 1
                ? String(options.dropFirst().dropLast()) : options
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
            let name = field.seriesName
            return regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
        default: return false
        }
    }
}

struct GrafanaLiveQuery {
    let targets: [GrafanaJSON]
    let datasource: GrafanaJSON
    let timeFrom: String?
    let timeShift: String?
    let timeCompare: String?
    let hideTimeOverride: Bool
    let interval: String?
    let maxDataPoints: Int?
    let hasTransformations: Bool
    let transformations: [GrafanaJSON]
}

struct GrafanaFieldStyle {
    let config: GrafanaJSON

    var custom: GrafanaJSON { config.object("custom") }
    var min: Double? { config.number("min") }
    var max: Double? { config.number("max") }
    var unit: String { config.string("unit") ?? "" }
    var lineWidth: Double { Swift.min(Swift.max(custom.number("lineWidth") ?? 1, 0), 12) }
    var opacity: Double { Swift.min(Swift.max(custom.number("fillOpacity") ?? 0, 0), 100) / 100 }
    var showsInLegend: Bool { custom.object("hideFrom")["legend"] as? Bool != true }
    var showsInChart: Bool { custom.object("hideFrom")["viz"] as? Bool != true }
    var thresholds: [(value: Double?, color: String)] {
        config.object("thresholds").objects("steps").compactMap { step in
            guard let color = step.string("color") else { return nil }
            return (step.number("value"), color)
        }
    }

    func thresholdColor(for value: Double) -> String? {
        let thresholdValue: Double
        if config.object("thresholds").string("mode") == "percentage",
           let min, let max, max > min {
            thresholdValue = (value - min) / (max - min) * 100
        } else {
            thresholdValue = value
        }
        return thresholds.last { $0.value.map { thresholdValue >= $0 } ?? true }?.color
    }

    func name(for field: GrafanaField) -> String {
        guard let display = config.string("displayName"), !display.isEmpty else { return field.seriesName }
        var result = display
            .replacingOccurrences(of: "${__field.name}", with: field.name)
            .replacingOccurrences(of: "${__field.displayName}", with: field.seriesName)
        for (key, value) in field.labels {
            result = result.replacingOccurrences(of: "${__field.labels.\(key)}", with: value)
        }
        return result
    }

    func label(_ cell: GrafanaCell) -> String {
        if let text = mapped(cell)?.string("text") { return text }
        switch cell {
        case .empty: return config.string("noValue") ?? "–"
        case .text(let value): return value
        case .bool(let value): return value ? "true" : "false"
        case .number(let value): return formatted(value)
        }
    }

    func chartLabel(_ value: Double, decimals: Int? = nil) -> String {
        guard value.isFinite else { return "–" }
        if let text = mapped(.number(value))?.string("text") { return text }
        return formatted(value, chartDecimals: decimals, usesChartFormat: true)
    }

    func mapped(_ cell: GrafanaCell) -> GrafanaJSON? {
        for mapping in config.objects("mappings") {
            let options = mapping.object("options")
            switch mapping.string("type") {
            case "value":
                if let value = cell.key, let result = options[value] as? GrafanaJSON { return result }
            case "range":
                if let value = cell.number,
                   value >= (options.number("from") ?? -.infinity), value <= (options.number("to") ?? .infinity) {
                    return options.object("result")
                }
            case "special":
                if cell == .empty && options.string("match") == "null" { return options.object("result") }
            default: break
            }
        }
        return nil
    }

    private func formatted(_ value: Double, chartDecimals: Int? = nil, usesChartFormat: Bool = false) -> String {
        let configured = config.number("decimals").map { Int(Swift.min(Swift.max($0, 0), 8)) }
        func number(_ number: Double) -> String {
            guard number.isFinite else { return "–" }
            let format = FloatingPointFormatStyle<Double>.number
            if usesChartFormat {
                let digits = Swift.min(8, Swift.max(0, configured ?? chartDecimals ?? Self.automaticDecimals(number)))
                let decimals = configured == nil && chartDecimals != nil ? 0...digits : digits...digits
                return number.formatted(format.locale(Locale(identifier: "en_US_POSIX"))
                    .grouping(.never).precision(.fractionLength(decimals)).rounded(rule: .toNearestOrAwayFromZero))
            }
            return number.formatted(format.precision(.fractionLength(configured.map { $0...$0 } ?? 0...2)))
        }
        func scaledNumber(_ scaled: Double) -> String {
            guard usesChartFormat, configured == nil, chartDecimals != nil,
                  scaled != value, scaled.rounded(.towardZero) != scaled else { return number(scaled) }
            let digits = Swift.min(8, Swift.max(chartDecimals ?? 0, Self.automaticDecimals(scaled)))
            return scaled.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
                .grouping(.never).precision(.fractionLength(digits)))
        }
        func currency(_ symbol: String) -> String {
            guard usesChartFormat else { return value.formatted(.currency(code: symbol == "$" ? "USD" : "EUR")) }
            let suffixes = ["", "k", "M", "G", "T", "P", "E"]
            let exponent = abs(value) >= 1_000 ? Swift.min(suffixes.count - 1, Int(floor(log10(abs(value)) / 3))) : 0
            return symbol + number(value / pow(1_000, Double(exponent))) + suffixes[exponent]
        }

        if usesChartFormat {
            switch unit {
            case "watt": return scaledSI(value, base: "W", prefix: 0, number: scaledNumber)
            case "kwatt": return scaledSI(value, base: "W", prefix: 1, number: scaledNumber)
            case "megwatt": return scaledSI(value, base: "W", prefix: 2, number: scaledNumber)
            case "gwatt": return scaledSI(value, base: "W", prefix: 3, number: scaledNumber)
            case "mwatt": return scaledSI(value, base: "W", prefix: -1, number: scaledNumber)
            case "watth": return scaledSI(value, base: "Wh", prefix: 0, number: scaledNumber)
            case "kwatth": return scaledSI(value, base: "Wh", prefix: 1, number: scaledNumber)
            case "mwatth": return scaledSI(value, base: "Wh", prefix: 2, number: scaledNumber)
            case "KBs": return scaledSI(value, base: "B/s", prefix: 1, number: scaledNumber)
            case "Bps": return scaledSI(value, base: "B/s", prefix: 0, number: scaledNumber)
            default: break
            }
        }

        switch unit {
        case "locale":
            let digits = usesChartFormat ? (chartDecimals ?? configured ?? Self.automaticDecimals(value)) : (configured ?? 2)
            return value.formatted(.number.precision(.fractionLength(digits)))
        case "litre": return scaledSI(value, base: "L", prefix: 0, number: number)
        case "mlitre": return scaledSI(value, base: "L", prefix: -1, number: number)
        case "celsius": return number(value) + " °C"
        case "fahrenheit": return number(value) + " °F"
        case "percent": return number(value) + (usesChartFormat ? "%" : " %")
        case "percentunit": return number(value * 100) + (usesChartFormat ? "%" : " %")
        case "currencyUSD": return currency("$")
        case "currencyEUR": return currency("€")
        case "watt": return number(value) + " W"
        case "kwatt": return number(value) + " kW"
        case "kwatth": return number(value) + " kWh"
        case "watth": return number(value) + " Wh"
        case "ppm": return number(value) + " ppm"
        case "dBm": return number(value) + " dbm"
        case "lengthkm": return number(value) + " km"
        case "lengthm": return number(value) + " m"
        case "KBs": return number(value) + " kB/s"
        case "Bps": return scaledSI(value, base: "B/s", prefix: 0, number: number)
        case "ms": return number(value) + " ms"
        case "s": return number(value) + " s"
        case "m": return number(value) + " min"
        case "hertz": return number(value) + " Hz"
        case "ops": return number(value) + " ops/s"
        case "bytes", "decbytes":
            let base = unit == "bytes" ? 1024.0 : 1000.0
            let suffixes = unit == "bytes" ? ["B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB"]
                : ["B", "kB", "MB", "GB", "TB", "PB", "EB"]
            let index = value == 0 ? 0 : Swift.min(suffixes.count - 1, Swift.max(0, Int(floor(log(abs(value)) / log(base)))))
            let scaled = value / pow(base, Double(index))
            if usesChartFormat {
                let digits = Swift.min(8, Swift.max(0, configured ?? Self.automaticDecimals(scaled)))
                let formatted = scaled.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
                    .grouping(.never).precision(.fractionLength(digits)))
                return "\(formatted) \(suffixes[index])"
            }
            return "\(number(scaled)) \(suffixes[index])"
        default:
            if unit.hasPrefix("suffix:") {
                let suffix = String(unit.dropFirst(7))
                return number(value) + (usesChartFormat && suffix.first?.isWhitespace == false ? " " : "") + suffix
            }
            if unit.hasPrefix("prefix:") { return String(unit.dropFirst(7)) + number(value) }
            return number(value)
        }
    }

    private func scaledSI(_ value: Double, base: String, prefix: Int, number: (Double) -> String) -> String {
        let prefixes = ["p", "n", "µ", "m", "", "k", "M", "G", "T", "P", "E"]
        let original = prefix + 4
        let step = value == 0 ? 0 : Int(floor(log10(abs(value)) / 3))
        let index = Swift.min(prefixes.count - 1, Swift.max(0, original + step))
        let scaled = value / pow(1_000, Double(index - original))
        return "\(number(scaled)) \(prefixes[index])\(base)"
    }

    private static func automaticDecimals(_ value: Double) -> Int {
        guard value.rounded(.towardZero) != value else { return 0 }
        let magnitude = abs(value)
        let decimals = 1 - floor(log10(magnitude))
        return Int(decimals) + (magnitude * pow(10, decimals) > 2.25 ? 1 : 0)
    }
}

enum GrafanaCell: Equatable {
    case number(Double), text(String), bool(Bool), empty

    init(_ raw: Any) {
        if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            self = .bool(number.boolValue)
        } else if let value = raw as? NSNumber, value.doubleValue.isFinite {
            self = .number(value.doubleValue)
        } else if let value = raw as? String {
            self = .text(value)
        } else {
            self = .empty
        }
    }

    var number: Double? {
        if case .number(let value) = self { return value }
        return nil
    }
    var key: String? {
        switch self {
        case .number(let value): value.rounded() == value && abs(value) < Double(Int64.max) ? String(Int64(value)) : String(value)
        case .text(let value): value
        case .bool(let value): String(value)
        case .empty: nil
        }
    }
    var date: Date? {
        if let number { return Date(timeIntervalSince1970: number / 1_000) }
        guard case .text(let text) = self else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }
}

struct GrafanaField {
    let name: String
    let type: String
    let seriesName: String
    let refID: String?
    let config: GrafanaJSON
    let values: [GrafanaCell]
    var labels: [String: String] = [:]
}

struct GrafanaFrame {
    let fields: [GrafanaField]
    var isTimeComparison = false
    var rowCount: Int { fields.map { $0.values.count }.max() ?? 0 }

    func cell(_ field: GrafanaField, at index: Int) -> GrafanaCell {
        field.values.indices.contains(index) ? field.values[index] : .empty
    }
}

enum GrafanaConverter {
    static func dashboard(from data: Data) throws -> GrafanaDashboard {
        guard data.count <= 25_000_000 else { throw GrafanaImportError.tooLarge }
        let value = try JSONSerialization.jsonObject(with: data)
        guard let root = value as? GrafanaJSON else { throw GrafanaImportError.dashboard }
        let wrapped = root["dashboard"] as? GrafanaJSON ?? root
        let config = wrapped["spec"] as? GrafanaJSON ?? wrapped
        let metadata = wrapped.object("metadata")
        let title = config.string("title") ?? "Grafana-Import"
        let uid = config.string("uid") ?? metadata.string("name") ?? wrapped.string("uid") ?? root.string("uid")
        let time = config["timeSettings"] as? GrafanaJSON ?? config.object("time")
        let timeRange = time.string("from").flatMap { from in
            time.string("to").map { GrafanaTimeRange(from: from, to: $0) }
        }

        if let elements = config["elements"] as? [String: GrafanaJSON] {
            let indexed = Dictionary(uniqueKeysWithValues: elements.compactMap { key, element -> (String, GrafanaPanel)? in
                guard let spec = element["spec"] as? GrafanaJSON else { return nil }
                return (key, convertedPanel(spec, viz: spec.object("vizConfig"), key: key))
            })
            let layout = v2Layout(config.object("layout"), elements: indexed, depth: 0)
            return GrafanaDashboard(title: title, uid: uid, model: "V2", time: timeRange, layout: layout,
                                    timeZone: time.string("timezone"), refreshInterval: time.string("autoRefresh"))
        }

        if let panels = config["panels"] as? [GrafanaJSON] {
            let layout = classicLayout(panels, depth: 0, prefix: "p")
            return GrafanaDashboard(title: title, uid: uid, model: wrapped["spec"] == nil ? "Classic" : "V1",
                                    time: timeRange, layout: layout, timeZone: config.string("timezone"),
                                    refreshInterval: config.string("refresh"))
        }

        if let panel = config["panel"] as? GrafanaJSON ?? (config["type"] != nil ? config : nil),
           panel.string("type") != nil {
            let item = convertedPanel(panel, viz: [:], key: "panel")
            let layout = GrafanaLayout.grid([placement(item, index: 0, width: 24)])
            return GrafanaDashboard(title: item.title, uid: nil, model: "Panel", time: nil, layout: layout)
        }

        throw GrafanaImportError.dashboard
    }

    static func frames(from data: Data) throws -> [GrafanaFrame] {
        guard data.count <= 25_000_000 else { throw GrafanaImportError.tooLarge }
        let frames = frames(in: try JSONSerialization.jsonObject(with: data))
        guard !frames.isEmpty else { throw GrafanaImportError.frames }
        return frames
    }

    static func queryFrames(in results: GrafanaJSON) -> [GrafanaFrame] {
        frames(in: ["results": results])
    }

    private static func convertedPanel(_ config: GrafanaJSON, viz: GrafanaJSON, key: String) -> GrafanaPanel {
        let data = config.object("data").object("spec")
        let queryOptions = data.object("queryOptions")
        let queries = data.objects("queries")
        let classicTargets = config.objects("targets")
        let v2Targets: [GrafanaJSON] = queries.compactMap { item in
            let query = item.object("spec")
            let dataQuery = query.object("query")
            let datasource = dataQuery.object("datasource")
            guard let uid = datasource.string("name"), let type = dataQuery.string("group") else { return nil }
            var target = dataQuery.object("spec")
            target["datasource"] = ["uid": uid, "type": type]
            target["refId"] = query.string("refId") ?? "A"
            target["hide"] = query["hidden"] as? Bool ?? false
            return target
        }
        let v2Snapshots = queries.flatMap { frames(in: $0.object("spec").object("query").object("spec")["snapshot"]) }
        let snapshots = frames(in: config["snapshotData"]) + classicTargets.flatMap { frames(in: $0["snapshot"]) } + v2Snapshots
        let visualization = viz["spec"] as? GrafanaJSON ?? config
        let type = viz.string("group") ?? config.string("type") ?? "library-panel"
        let transformations = config.objects("transformations") + data.objects("transformations")
        let unsupportedTransformations = !transformations.isEmpty && (type != "table" || transformations.contains { $0.string("id") != "organize" })
        return GrafanaPanel(
            key: key, id: config.int("id"), title: config.string("title") ?? "",
            type: type,
            options: visualization.object("options"), fieldConfig: visualization.object("fieldConfig"),
            snapshot: snapshots, queries: queries.count + classicTargets.count,
            liveQuery: GrafanaLiveQuery(targets: classicTargets + v2Targets, datasource: config.object("datasource"),
                                        timeFrom: config.string("timeFrom") ?? queryOptions.string("timeFrom"),
                                        timeShift: config.string("timeShift") ?? queryOptions.string("timeShift"),
                                        timeCompare: ["timeseries", "graph"].contains(type)
                                            ? config.string("timeCompare") ?? queryOptions.string("timeCompare") : nil,
                                        hideTimeOverride: (config["hideTimeOverride"] ?? queryOptions["hideTimeOverride"]) as? Bool ?? false,
                                        interval: config.string("interval") ?? queryOptions.string("interval"),
                                        maxDataPoints: config.int("maxDataPoints") ?? queryOptions.int("maxDataPoints"),
                                        hasTransformations: unsupportedTransformations, transformations: transformations)
        )
    }

    private static func classicLayout(_ items: [GrafanaJSON], depth: Int, prefix: String) -> GrafanaLayout {
        guard depth < 8 else { return .grid([]) }
        var groups: [GrafanaGroup] = []
        var entries: [GrafanaPlacement] = []
        var title = ""
        var expanded = true
        var rowKey: String?
        func flush() {
            guard !entries.isEmpty || !title.isEmpty else { return }
            groups.append(.init(id: groups.count, title: title, expanded: expanded, layout: .grid(entries), rowKey: rowKey))
            entries = []
        }

        for (index, item) in items.enumerated() {
            if item.string("type") == "row" {
                flush()
                title = item.string("title") ?? "Zeile"
                expanded = item["collapsed"] as? Bool != true
                rowKey = item.int("id").map { "row-\($0)" }
                let children = item.objects("panels")
                if !children.isEmpty {
                    let child = classicLayout(children, depth: depth + 1, prefix: "\(prefix)-\(index)")
                    groups.append(.init(id: groups.count, title: title, expanded: expanded, layout: child, rowKey: rowKey))
                    title = ""
                    rowKey = nil
                }
                continue
            }
            let panel = convertedPanel(item, viz: [:], key: "\(prefix)-\(index)")
            let grid = item.object("gridPos")
            entries.append(placement(panel, index: entries.count, x: grid.int("x"), y: grid.int("y"), width: grid.int("w"), height: grid.int("h")))
        }
        flush()
        if groups.count == 1, let first = groups.first, first.title.isEmpty { return first.layout }
        return .groups(groups, tabs: false)
    }

    private static func v2Layout(_ layout: GrafanaJSON, elements: [String: GrafanaPanel], depth: Int) -> GrafanaLayout {
        guard depth < 8 else { return .grid([]) }
        let kind = layout.string("kind")
        let spec = layout.object("spec")
        if kind == "TabsLayout" || kind == "RowsLayout" {
            let tabs = kind == "TabsLayout"
            let children = spec.objects(tabs ? "tabs" : "rows").enumerated().map { index, item in
                let child = item.object("spec")
                return GrafanaGroup(
                    id: index, title: child.string("title") ?? "Bereich \(index + 1)",
                    expanded: child["collapse"] as? Bool != true && child["collapsed"] as? Bool != true,
                    layout: v2Layout(child.object("layout"), elements: elements, depth: depth + 1)
                )
            }
            return .groups(children, tabs: tabs)
        }
        if kind == "GridLayout" || kind == "AutoGridLayout" {
            let columns = min(6, max(1, spec.int("maxColumnCount") ?? 2))
            return .grid(spec.objects("items").enumerated().compactMap { index, item in
                let position = item.object("spec")
                guard let reference = position.object("element").string("name"), let panel = elements[reference] else { return nil }
                if kind == "AutoGridLayout" {
                    let width = 24 / columns
                    return placement(panel, index: index, x: (index % columns) * width, y: index / columns * 8, width: width, height: 8)
                }
                return placement(panel, index: index, x: position.int("x"), y: position.int("y"), width: position.int("width"), height: position.int("height"))
            })
        }
        return .grid(elements.values.sorted { ($0.id ?? 0, $0.key) < ($1.id ?? 0, $1.key) }.enumerated().map {
            placement($0.element, index: $0.offset, width: 24)
        })
    }

    private static func placement(_ panel: GrafanaPanel, index: Int, x: Int? = nil, y: Int? = nil, width: Int? = nil, height: Int? = nil) -> GrafanaPlacement {
        let width = min(24, max(1, width ?? 24))
        return .init(id: index, panel: panel, x: min(24 - width, max(0, x ?? 0)),
                     y: min(50_000, max(0, y ?? index * 8)), width: width, height: min(60, max(1, height ?? 8)))
    }

    private static func frames(in raw: Any?, depth: Int = 0) -> [GrafanaFrame] {
        guard let raw, depth < 7 else { return [] }
        if let items = raw as? [Any] { return items.flatMap { frames(in: $0, depth: depth + 1) } }
        guard let object = raw as? GrafanaJSON else { return [] }
        let schema = object.object("schema")
        let schemas = schema.objects("fields")
        let columns = object.object("data")["values"] as? [[Any]] ?? []
        let direct = object.objects("fields")
        let definitions = schemas.isEmpty ? direct : schemas
        if !definitions.isEmpty {
            let name = schema.string("name") ?? object.string("name")
            let ref = schema.string("refId") ?? object.string("refId")
            let fields = definitions.enumerated().map { index, field in
                let fieldName = field.string("name") ?? "Feld \(index + 1)"
                let config = field.object("config")
                let labels = field.object("labels")
                let labelString = labels.keys.sorted().compactMap { labels[$0] as? String }.joined(separator: ", ")
                let display = config.string("displayNameFromDS")
                    ?? (labelString.isEmpty ? (fieldName == "Value" ? name ?? fieldName : fieldName) : labelString)
                let values = columns.indices.contains(index) ? columns[index] : (field["values"] as? [Any] ?? [])
                return GrafanaField(name: fieldName, type: field.string("type") ?? "", seriesName: display,
                                    refID: ref, config: config, values: values.map(GrafanaCell.init),
                                    labels: labels.compactMapValues { $0 as? String })
            }
            if fields.contains(where: { !$0.values.isEmpty }) { return [.init(fields: fields)] }
        }
        for key in ["series", "frames", "data", "dataFrame", "dataFrames"] where object[key] != nil {
            let collected = frames(in: object[key], depth: depth + 1)
            if !collected.isEmpty { return collected }
        }
        let results = object.object("results")
        return results.keys.sorted().flatMap { frames(in: results[$0], depth: depth + 1) }
    }
}

extension Dictionary where Key == String, Value == Any {
    func object(_ key: String) -> GrafanaJSON { self[key] as? GrafanaJSON ?? [:] }
    func objects(_ key: String) -> [GrafanaJSON] { self[key] as? [GrafanaJSON] ?? [] }
    func string(_ key: String) -> String? { self[key] as? String }
    func number(_ key: String) -> Double? {
        guard let entry = self[key] as? NSNumber, CFGetTypeID(entry) != CFBooleanGetTypeID(), entry.doubleValue.isFinite else { return nil }
        return entry.doubleValue
    }
    func int(_ key: String) -> Int? {
        guard let value = number(key), value >= -1_000_000, value <= 1_000_000 else { return nil }
        return Int(value)
    }
}

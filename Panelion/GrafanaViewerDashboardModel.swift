import Foundation

enum GrafanaViewerPeriod: String, CaseIterable, Codable {
    case dashboard, quarterHour, hour, sixHours, day, today, yesterday, twoDays, week, month, sixtyDays, ninetyDays

    var title: String {
        switch self {
        case .dashboard: "Dashboard-Zeitraum"
        case .quarterHour: "Letzte 15 Minuten"
        case .hour: "Letzte Stunde"
        case .sixHours: "Letzte 6 Stunden"
        case .day: "Letzte 24 Stunden"
        case .today: "Heute"
        case .yesterday: "Gestern"
        case .twoDays: "Letzte 2 Tage"
        case .week: "Letzte 7 Tage"
        case .month: "Letzte 30 Tage"
        case .sixtyDays: "Letzte 60 Tage"
        case .ninetyDays: "Letzte 90 Tage"
        }
    }

    func range(defaultTime: GrafanaTimeRange?) -> GrafanaTimeRange {
        switch self {
        case .dashboard: defaultTime ?? GrafanaTimeRange(from: "now-2d", to: "now")
        case .quarterHour: GrafanaTimeRange(from: "now-15m", to: "now")
        case .hour: GrafanaTimeRange(from: "now-1h", to: "now")
        case .sixHours: GrafanaTimeRange(from: "now-6h", to: "now")
        case .day: GrafanaTimeRange(from: "now-24h", to: "now")
        case .today: GrafanaTimeRange(from: "now/d", to: "now", allowsPanelTimeFrom: false)
        case .yesterday: GrafanaTimeRange(from: "now-1d/d", to: "now/d", allowsPanelTimeFrom: false)
        case .twoDays: GrafanaTimeRange(from: "now-2d", to: "now")
        case .week: GrafanaTimeRange(from: "now-7d", to: "now")
        case .month: GrafanaTimeRange(from: "now-30d", to: "now")
        case .sixtyDays: GrafanaTimeRange(from: "now-60d", to: "now")
        case .ninetyDays: GrafanaTimeRange(from: "now-90d", to: "now")
        }
    }
}

struct GrafanaPanelDestination: Identifiable {
    let id: String
    let title: String
    let detail: String
    let rows: [String]
    let tabs: [String: Int]

    static func index(_ layout: GrafanaLayout, parent: String = "", titles: [String] = [],
                      rows: [String] = [], tabs: [String: Int] = [:]) -> [Self] {
        switch layout {
        case .grid(let entries):
            return entries.sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) }.map { entry in
                let panel = entry.panel
                let number = panel.id.map { "#\($0)" } ?? "Nr. \(entry.id + 1)"
                return Self(id: entry.path(in: parent), title: panel.title.isEmpty ? "Panel \(number)" : panel.title,
                            detail: (titles + [panel.type, number]).joined(separator: " · "), rows: rows, tabs: tabs)
            }
        case .groups(let groups, let isTabs):
            return groups.flatMap { group in
                let path = group.path(in: parent)
                var selections = tabs
                if isTabs { selections[parent] = group.id }
                return index(group.layout, parent: path, titles: group.title.isEmpty ? titles : titles + [group.title],
                             rows: isTabs ? rows : rows + [path], tabs: selections)
            }
        }
    }

    func matches(_ text: String) -> Bool {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || title.localizedStandardContains(query) || detail.localizedStandardContains(query)
    }
}

enum GrafanaViewerRefreshOption: Int, CaseIterable, Codable {
    case dashboard = -1, off = 0, seconds30 = 30, minute = 60, minutes2 = 120
    case minutes5 = 300, minutes10 = 600, minutes15 = 900, minutes30 = 1800

    func seconds(_ configured: String?) -> Int? {
        switch self {
        case .off: return nil
        case .dashboard:
            guard let configured, configured.wholeMatch(of: #/[0-9]{1,6}[smhdw]/#) != nil,
                  let seconds = GrafanaLiveTime.intervalSeconds(configured), seconds > 0 else { return nil }
            return max(30, Int(seconds))
        default: return rawValue
        }
    }

    static func label(_ seconds: Int?) -> String {
        guard let seconds else { return "Aus" }
        if seconds.isMultiple(of: 3600) { return "\(seconds / 3600) Std." }
        if seconds.isMultiple(of: 60) { return "\(seconds / 60) Min." }
        return "\(seconds) Sek."
    }

    func title(_ configured: String?) -> String {
        let value = Self.label(seconds(configured))
        return self == .dashboard ? "Grafana (\(value))" : value
    }
}

// Use the same time boundaries for all panels, including panels scrolled into view later.
struct GrafanaViewerSchedule {
    let start: Date
    let seconds: Int?

    func cycle(at now: Date) -> Date {
        guard let seconds, seconds > 0 else { return start }
        let interval = Double(seconds)
        let elapsed = max(0, now.timeIntervalSince(start))
        return start.addingTimeInterval((elapsed / interval).rounded(.down) * interval)
    }

    func next(after now: Date) -> Date? {
        guard let seconds, seconds > 0 else { return nil }
        return cycle(at: now).addingTimeInterval(Double(seconds))
    }
}

// HTTP/2 can multiplex many queries over a single connection. Limit panel work independently.
actor GrafanaPanelLimiter {
    private var available = 4
    private var waiting: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    func run<T>(_ operation: () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        if available > 0 {
            available -= 1
        } else {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    waiting.append((id, continuation))
                }
            } onCancel: {
                Task { await self.cancel(id) }
            }
        }
        defer {
            if waiting.isEmpty { available += 1 }
            else { waiting.removeFirst().continuation.resume() }
        }
        try Task.checkCancellation()
        return try await operation()
    }

    private func cancel(_ id: UUID) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: index).continuation.resume(throwing: CancellationError())
        }
    }
}

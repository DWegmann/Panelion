import CryptoKit
import Foundation

struct GrafanaViewerPanelKey: Equatable {
    let dashboardUID: String
    let filename: String
    let signature: Data

    init(dashboardUID: String, panel: GrafanaPanel, period: GrafanaViewerPeriod, range: GrafanaTimeRange, timeZone: String?) {
        self.dashboardUID = dashboardUID
        let query = panel.liveQuery
        let identity = panel.id.map(String.init) ?? panel.key
        filename = "\(period.rawValue)-\(SHA256.hash(data: Data(identity.utf8)).hex).plist"
        var input: GrafanaJSON = [
            "targets": query.targets,
            "datasource": query.datasource,
            "type": panel.type,
            "from": range.from,
            "to": range.to,
            "timeZone": timeZone ?? TimeZone.current.identifier,
            "hasTransformations": query.hasTransformations,
            "transformations": query.transformations
        ]
        input["timeFrom"] = query.timeFrom
        input["timeShift"] = query.timeShift
        input["timeCompare"] = query.timeCompare
        input["interval"] = query.interval
        input["maxDataPoints"] = query.maxDataPoints
        // All values originate in JSON or the app's fixed period definitions.
        let canonical = (try? JSONSerialization.data(withJSONObject: input, options: .sortedKeys)) ?? Data()
        signature = Data(SHA256.hash(data: canonical))
    }
}

struct GrafanaViewerPanelSnapshot {
    let id = UUID()
    let dates: ClosedRange<Date>
    let fetchedAt: Date
    let measurements: GrafanaLiveMeasurements
}

struct GrafanaViewerPreparedTrend {
    let id = UUID()
    let model: GrafanaTrendData
}

actor GrafanaViewerTrendPreparation {
    private final class CachedTrend {
        let fetchedAt: Date
        let dates: ClosedRange<Date>
        let trend: GrafanaViewerPreparedTrend

        init(snapshot: GrafanaViewerPanelSnapshot, trend: GrafanaViewerPreparedTrend) {
            fetchedAt = snapshot.fetchedAt
            dates = snapshot.dates
            self.trend = trend
        }
    }

    private let cache = NSCache<NSString, CachedTrend>()

    init() {
        cache.totalCostLimit = 160_000
    }

    func trend(for snapshot: GrafanaViewerPanelSnapshot, panel: GrafanaPanel, key: GrafanaViewerPanelKey,
               timeZone: String?) -> GrafanaViewerPreparedTrend? {
        guard !Task.isCancelled, panel.type == "timeseries" || panel.type == "graph",
              !snapshot.measurements.frames.isEmpty else { return nil }
        let style = try? JSONSerialization.data(withJSONObject: panel.fieldConfig, options: .sortedKeys)
        let cacheKey = style.map { style in
            let signature = SHA256.hash(data: key.signature + style).hex
            return (key.dashboardUID + "/" + key.filename + signature) as NSString
        }
        if let cacheKey, let existing = cache.object(forKey: cacheKey),
           existing.dates == snapshot.dates, existing.fetchedAt == snapshot.fetchedAt {
            return existing.trend
        }
        let model = GrafanaTrendData.prepare(panel: panel, frames: snapshot.measurements.frames,
                                             time: GrafanaLiveTime.displayRange(snapshot.dates), timeZone: timeZone,
                                             usesDashboardOptions: true)
        let trend = GrafanaViewerPreparedTrend(model: model)
        if !Task.isCancelled, let cacheKey {
            let cost = model.series.reduce(model.times.count) { $0 + $1.points.count }
            cache.setObject(CachedTrend(snapshot: snapshot, trend: trend), forKey: cacheKey, cost: max(1, cost))
        }
        return trend
    }
}

actor GrafanaViewerCache {
    nonisolated let trendPreparation = GrafanaViewerTrendPreparation()
    nonisolated let preferencesKey: String

    private struct PanelRecord: Codable {
        let signature: Data
        let start: Date
        let end: Date
        let fetchedAt: Date
        let response: Data
    }

    private let folder: URL
    private let legacyFolder: URL
    private var wasCleared = false

    init(server: URL, user: String, directory: URL = .cachesDirectory) {
        var origin = URLComponents(url: server, resolvingAgainstBaseURL: false)
        let scheme = origin?.scheme?.lowercased()
        let host = origin?.host?.lowercased()
        origin?.scheme = scheme
        origin?.host = host
        if origin?.port == 443 { origin?.port = nil }
        let address = (origin?.string ?? server.absoluteString).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let scope = SHA256.hash(data: Data([address, user].joined(separator: "\0").utf8)).hex
        let legacyScope = Data([address, user, GrafanaOrigin.defaultDashboardUID ?? ""].joined(separator: "\0").utf8)
        folder = directory.appending(path: "GrafanaViewer-v2", directoryHint: .isDirectory)
            .appending(path: scope, directoryHint: .isDirectory)
        legacyFolder = directory.appending(path: "GrafanaViewer-v1", directoryHint: .isDirectory)
            .appending(path: SHA256.hash(data: legacyScope).hex, directoryHint: .isDirectory)
        preferencesKey = "grafanaViewer.dashboards." + scope
    }

    func dashboards() -> [GrafanaDashboardLink]? {
        guard !wasCleared, let data = try? Data(contentsOf: catalogFile) else { return nil }
        return try? JSONDecoder().decode([GrafanaDashboardLink].self, from: data)
    }

    func storeDashboards(_ dashboards: [GrafanaDashboardLink]) throws {
        try write(JSONEncoder().encode(dashboards), to: catalogFile)
    }

    func dashboard(uid: String) -> GrafanaDashboard? {
        guard !wasCleared,
              let data = try? Data(contentsOf: dashboardFolder(uid).appending(path: "dashboard.json")),
              let dashboard = try? GrafanaConverter.dashboard(from: data),
              dashboard.uid == uid else { return nil }
        return dashboard
    }

    func storeDashboard(_ data: Data, uid: String) throws {
        try write(data, to: dashboardFolder(uid).appending(path: "dashboard.json"))
    }

    func panel(for key: GrafanaViewerPanelKey, panelID: Int? = nil) -> GrafanaViewerPanelSnapshot? {
        GrafanaRenderSignposts.measure("Read panel cache", panelID: panelID) {
            guard !wasCleared,
                  let data = try? Data(contentsOf: panelFile(key)),
                  let record = try? PropertyListDecoder().decode(PanelRecord.self, from: data),
                  record.signature == key.signature, record.start < record.end,
                  let measurements = try? GrafanaLiveMeasurements.decode(record.response) else { return nil }
            return GrafanaViewerPanelSnapshot(dates: record.start...record.end, fetchedAt: record.fetchedAt,
                                              measurements: measurements)
        }
    }

    func storePanel(_ snapshot: GrafanaViewerPanelSnapshot, for key: GrafanaViewerPanelKey, panelID: Int? = nil) throws {
        guard !snapshot.measurements.incomplete else { return }
        try GrafanaRenderSignposts.measure("Write panel cache", panelID: panelID) {
            let record = PanelRecord(signature: key.signature, start: snapshot.dates.lowerBound, end: snapshot.dates.upperBound,
                                     fetchedAt: snapshot.fetchedAt, response: snapshot.measurements.response)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try write(encoder.encode(record), to: panelFile(key))
        }
    }

    struct PanelStorage {
        var count = 0
        var bytes: Int64 = 0
        var oldest: Date?
        var newest: Date?
    }

    func panelStorage(uid: String) throws -> PanelStorage {
        var result = PanelStorage()
        guard !wasCleared else { return result }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        do {
            let files = try FileManager.default.contentsOfDirectory(at: dashboardFolder(uid),
                                                                   includingPropertiesForKeys: Array(keys),
                                                                   options: .skipsHiddenFiles)
            for file in files where file.pathExtension == "plist" {
                try Task.checkCancellation()
                let info = try file.resourceValues(forKeys: keys)
                guard info.isRegularFile == true, let size = info.fileSize else { continue }
                result.count += 1
                result.bytes += Int64(size)
                if let date = info.contentModificationDate {
                    result.oldest = min(result.oldest ?? date, date)
                    result.newest = max(result.newest ?? date, date)
                }
            }
        } catch CocoaError.fileReadNoSuchFile {
            return PanelStorage()
        }
        return result
    }

    func removePanel(for key: GrafanaViewerPanelKey) throws {
        try Task.checkCancellation()
        guard !wasCleared else { return }
        try FileManager.default.removeItem(at: panelFile(key))
    }

    func removeDashboard(uid: String) throws {
        try Task.checkCancellation()
        try removeFolder(dashboardFolder(uid))
    }

    func clear() throws {
        wasCleared = true
        do {
            try removeFolder(folder)
        } catch {
            try? removeFolder(legacyFolder)
            throw error
        }
        try removeFolder(legacyFolder)
    }

    private func removeFolder(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }

    private var catalogFile: URL { folder.appending(path: "dashboards.json") }

    private func dashboardFolder(_ uid: String) -> URL {
        // Keep the original single-dashboard cache available after updating the app.
        if uid == GrafanaOrigin.defaultDashboardUID { return legacyFolder }
        let name = SHA256.hash(data: Data(uid.utf8)).hex
        return folder.appending(path: name, directoryHint: .isDirectory)
    }

    private func panelFile(_ key: GrafanaViewerPanelKey) -> URL {
        dashboardFolder(key.dashboardUID).appending(path: key.filename)
    }

    private func write(_ data: Data, to file: URL) throws {
        try Task.checkCancellation()
        guard !wasCleared else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }
}

private extension SHA256.Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

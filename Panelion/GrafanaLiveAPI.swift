import Foundation
import Security

struct GrafanaLiveCredentials: Codable {
    let user: String
    let password: String
}

enum GrafanaCredentialStore {
    // Keep the original Keychain service so updates can reuse saved logins and widget sessions.
    private static let service = "eu.dwegmann.Kurvenlabor.grafana"

    enum Failure: Error { case locked, storage }

    static func load(for baseURL: URL) throws -> GrafanaLiveCredentials? {
        try data(matching: query(for: baseURL)).map { try JSONDecoder().decode(GrafanaLiveCredentials.self, from: $0) }
    }

    static func widgetSession(for scope: String, server: URL) throws -> [HTTPCookie] {
        guard let data = try data(matching: widgetSessionQuery(scope)) else { return [] }
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let stored = plist as? [String: Any],
              stored["server"] as? String == server.absoluteString,
              let entries = stored["cookies"] as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            HTTPCookie(properties: Dictionary(uniqueKeysWithValues: entry.map { (HTTPCookiePropertyKey($0.key), $0.value) }))
        }
    }

    static func saveWidgetSession(_ cookies: [HTTPCookie], for scope: String, server: URL) throws {
        if cookies.isEmpty { return try removeWidgetSession(for: scope) }
        let entries = cookies.compactMap(\.properties).map { properties in
            Dictionary(uniqueKeysWithValues: properties.map { ($0.key.rawValue, $0.value) })
        }
        let data = try PropertyListSerialization.data(fromPropertyList: ["server": server.absoluteString, "cookies": entries],
                                                      format: .binary, options: 0)
        try save(data, matching: widgetSessionQuery(scope),
                 accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }

    static func removeWidgetSession(for scope: String) throws {
        try remove(matching: widgetSessionQuery(scope))
    }

    static func removeLegacyWidgetToken(for scope: String) throws {
        try remove(matching: keychainQuery(service: service + ".widget-access", account: scope))
    }

    private static func data(matching query: [String: Any]) throws -> Data? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data else { throw Failure.storage }
        return data
    }

    static func save(_ credentials: GrafanaLiveCredentials, for baseURL: URL) throws {
        try save(try JSONEncoder().encode(credentials), matching: query(for: baseURL),
                 accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
    }

    private static func save(_ data: Data, matching attributes: [String: Any], accessibility: CFString) throws {
        let values = [kSecValueData as String: data]
        let status = SecItemUpdate(attributes as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return try check(status) }
        var item = attributes
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = accessibility
        let added = SecItemAdd(item as CFDictionary, nil)
        if added == errSecDuplicateItem {
            try check(SecItemUpdate(attributes as CFDictionary, values as CFDictionary))
        } else {
            try check(added)
        }
    }

    static func remove(for baseURL: URL) throws {
        try remove(matching: query(for: baseURL))
    }

    private static func remove(matching query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func query(for baseURL: URL) -> [String: Any] {
        var url = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        let scheme = url?.scheme?.lowercased()
        let host = url?.host?.lowercased()
        url?.scheme = scheme
        url?.host = host
        if url?.port == 443 { url?.port = nil }
        let server = (url?.string ?? baseURL.absoluteString).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return keychainQuery(service: service, account: server)
    }

    private static func widgetSessionQuery(_ scope: String) -> [String: Any] {
        keychainQuery(service: service + ".widget-session", account: scope)
    }

    private static func keychainQuery(service: String, account: String) -> [String: Any] {
        var attributes: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                         kSecAttrService as String: service,
                                         kSecAttrAccount as String: account]
        #if os(macOS)
        attributes[kSecUseDataProtectionKeychain as String] = true
        #endif
        return attributes
    }

    private static func check(_ status: OSStatus) throws {
        if status == errSecInteractionNotAllowed { throw Failure.locked }
        guard status == errSecSuccess else { throw Failure.storage }
    }
}

enum GrafanaLiveError: LocalizedError {
    case unauthorized, forbidden, response, http(Int), query, unsupportedQuery, timeRange

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Bitte melde dich mit deinem Grafana-Konto an."
        case .forbidden: "Dein Grafana-Konto hat dafür keine Berechtigung."
        case .response: "Grafana hat keine gültige API-Antwort geliefert."
        case .http(let code): "Grafana antwortet mit HTTP \(code)."
        case .query: "Grafana konnte die Panel-Abfrage nicht ausführen."
        case .unsupportedQuery: "Diese Panel-Abfrage wird von Panelion noch nicht unterstützt."
        case .timeRange: "Der Zeitraum dieses Panels wird noch nicht unterstützt."
        }
    }
}

struct GrafanaLiveMeasurements {
    let frames: [GrafanaFrame]
    let incomplete: Bool
    let response: Data

    static func decode(_ data: Data) throws -> Self {
        guard let response = try JSONSerialization.jsonObject(with: data) as? GrafanaJSON,
              let results = response["results"] as? GrafanaJSON else { throw GrafanaLiveError.query }
        var frames = GrafanaConverter.queryFrames(in: results)
        var incomplete = hasQueryErrors(results)
        guard !incomplete || !frames.isEmpty else { throw GrafanaLiveError.query }
        if let comparison = response["timeComparison"] as? GrafanaJSON {
            if let previous = comparison["results"] as? GrafanaJSON, let offset = comparison.number("offset") {
                frames += GrafanaConverter.queryFrames(in: previous).map { frame in
                    let fields = frame.fields.map { field in
                        guard field.type == "time" else { return field }
                        let times: [GrafanaCell] = field.values.map {
                            guard let date = $0.date else { return .empty }
                            return .number(date.addingTimeInterval(offset).timeIntervalSince1970 * 1_000)
                        }
                        return GrafanaField(name: field.name, type: field.type, seriesName: field.seriesName,
                                            refID: field.refID, config: field.config, values: times, labels: field.labels)
                    }
                    return GrafanaFrame(fields: fields, isTimeComparison: true)
                }
                incomplete = incomplete || hasQueryErrors(previous)
            } else {
                incomplete = true
            }
        }
        return Self(frames: frames, incomplete: incomplete, response: data)
    }

    private static func hasQueryErrors(_ results: GrafanaJSON) -> Bool {
        results.values.compactMap { $0 as? GrafanaJSON }.contains {
            ($0.int("status") ?? 200) >= 400 || !($0.string("error") ?? "").isEmpty
        }
    }
}

struct GrafanaDashboardLink: Codable, Identifiable {
    let uid: String
    let title: String
    let folderTitle: String?

    var id: String { uid }
}

struct GrafanaLiveAPI {
    let baseURL: URL
    private let session: URLSession

    init(baseURL: URL, cookies: [HTTPCookie] = []) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 25
        for cookie in cookies { configuration.httpCookieStorage?.setCookie(cookie) }
        self.init(baseURL: baseURL, session: URLSession(configuration: configuration, delegate: RedirectPolicy(), delegateQueue: nil))
    }

    init(baseURL: URL, session: URLSession) {
        self.baseURL = baseURL
        self.session = session
    }

    func signIn(user: String, password: String) async throws {
        _ = try await request("login", body: ["user": user, "password": password])
    }

    @discardableResult
    func checkSignIn() async throws -> Bool {
        do {
            _ = try await request("api/user", detectsSessionRotation: true)
            return false
        } catch is SessionRotationRequired {
            _ = try await request("api/user/auth-tokens/rotate", body: [:])
            _ = try await request("api/user")
            return true
        }
    }

    var sessionCookies: [HTTPCookie] {
        session.configuration.httpCookieStorage?.cookies(for: baseURL.appendingPathComponent("api/user")) ?? []
    }

    func close() {
        session.invalidateAndCancel()
    }

    func dashboard(uid: String) async throws -> GrafanaDashboard {
        try await dashboardDocument(uid: uid).dashboard
    }

    func dashboardDocument(uid: String) async throws -> (dashboard: GrafanaDashboard, data: Data) {
        guard GrafanaOrigin.isDashboardUID(uid) else { throw GrafanaLiveError.response }
        let data = try await request("api/dashboards/uid/" + uid)
        let dashboard = try GrafanaConverter.dashboard(from: data)
        guard dashboard.uid == uid else { throw GrafanaLiveError.response }
        return (dashboard, data)
    }

    func dashboards() async throws -> [GrafanaDashboardLink] {
        let pageSize = 1_000
        var page = 1
        var dashboards: [GrafanaDashboardLink] = []
        var seen = Set<String>()
        while true {
            let data = try await request("api/search", parameters: [
                URLQueryItem(name: "type", value: "dash-db"),
                URLQueryItem(name: "limit", value: String(pageSize)),
                URLQueryItem(name: "page", value: String(page))
            ])
            let entries = try JSONDecoder().decode([GrafanaDashboardLink].self, from: data)
            let newEntries = entries.filter { GrafanaOrigin.isDashboardUID($0.uid) && seen.insert($0.uid).inserted }
            dashboards.append(contentsOf: newEntries)
            guard entries.count == pageSize, !newEntries.isEmpty else { break }
            page += 1
        }
        return dashboards.sorted { first, second in
            let order = first.title.localizedStandardCompare(second.title)
            return order == .orderedSame ? first.uid < second.uid : order == .orderedAscending
        }
    }

    func measurements(for query: GrafanaLiveQuery, in dates: ClosedRange<Date>) async throws -> GrafanaLiveMeasurements {
        guard !query.hasTransformations else { throw GrafanaLiveError.unsupportedQuery }
        let maxPoints = min(3_000, max(1, query.maxDataPoints ?? 1_000))
        let step = max(GrafanaLiveTime.intervalSeconds(query.interval) ?? 1,
                       dates.upperBound.timeIntervalSince(dates.lowerBound) / Double(maxPoints))
        let visible = query.targets.filter { $0["hide"] as? Bool != true }
        let comparable = visible.filter { $0["timeRangeCompare"] as? Bool != false }
        let comparisonOffset = GrafanaLiveTime.comparisonOffset(query.timeCompare, in: dates)
        let required = Self.requiredTargets(for: visible, among: query.targets, datasource: query.datasource)
        let targets = try required.map { target -> GrafanaJSON in
            var result = target
            let ownDatasource = target.object("datasource")
            let source = ownDatasource.isEmpty ? query.datasource : ownDatasource
            guard let uid = source.string("uid"), !uid.isEmpty,
                  let type = source.string("type"), ["influxdb", "__expr__"].contains(type) else {
                throw GrafanaLiveError.unsupportedQuery
            }
            if type == "influxdb", target["rawQuery"] as? Bool == true {
                let expression = target.string("query") ?? ""
                let influxQL = expression.range(of: #"\A\s*SELECT\b"#, options: [.regularExpression, .caseInsensitive]) != nil &&
                    expression.range(of: #";|\bINTO\b"#, options: [.regularExpression, .caseInsensitive]) == nil
                let fluxPattern = #"\A\s*from\s*\(\s*bucket\s*:\s*"[A-Za-z0-9_-]+"\s*\)\s*\|>\s*range\s*\(\s*start\s*:\s*v\.timeRangeStart\s*,\s*stop\s*:\s*v\.timeRangeStop\s*\)\s*\|>\s*filter\s*\(\s*fn\s*:\s*\(\s*r\s*\)\s*=>[A-Za-z0-9_ ."=()<>!-]+\)\s*\|>\s*(?:aggregateWindow\s*\(\s*every\s*:\s*v\.windowPeriod\s*,\s*fn\s*:\s*(mean|last|sum|min|max)\s*,\s*createEmpty\s*:\s*false\s*\)|last\s*\(\s*\))\s*(?:\|>\s*map\s*\(\s*fn\s*:\s*\(\s*r\s*\)\s*=>\s*\(\s*\{\s*r\s+with\s+_value\s*:\s*if\s+r\._value\s+then\s+1\s+else\s+0\s*\}\s*\)\s*\)\s*)?\|>\s*keep\s*\(\s*columns\s*:\s*\[[A-Za-z0-9_", ]+\]\s*\)\s*\z"#
                let safeFlux = expression.range(of: fluxPattern, options: .regularExpression) != nil &&
                    expression.range(of: #"\b[A-Za-z_][A-Za-z0-9_]*\s*\("#, options: .regularExpression).map { _ in
                        let calls = try? NSRegularExpression(pattern: #"\b([A-Za-z_][A-Za-z0-9_]*)\s*\("#)
                        let range = NSRange(expression.startIndex..., in: expression)
                        return calls?.matches(in: expression, range: range).allSatisfy { match in
                            guard let name = Range(match.range(at: 1), in: expression) else { return false }
                            return ["from", "range", "filter", "aggregateWindow", "last", "map", "keep", "and", "or"].contains(String(expression[name]))
                        } ?? false
                    } == true
                // Permit common read-only Flux transformations while rejecting imports,
                // assignments, comments and calls outside the pure-function allowlist.
                let withoutStrings = expression.replacingOccurrences(of: #""(?:\\.|[^"\\])*""#, with: "\"\"", options: .regularExpression)
                let pureCalls = try? NSRegularExpression(pattern: #"\b([A-Za-z_][A-Za-z0-9_]*)\s*\("#)
                let callRange = NSRange(withoutStrings.startIndex..., in: withoutStrings)
                let allowedCalls: Set<String> = ["from", "range", "filter", "aggregateWindow", "last", "map", "keep", "and", "or", "group", "pivot", "rename", "float", "uint", "now"]
                let readOnlyFlux = withoutStrings.range(of: #"\A\s*from\s*\(\s*bucket\s*:\s*""\s*\)"#, options: .regularExpression) != nil &&
                    withoutStrings.range(of: #";|//|/\*|\b(?:import|option|package|builtin)\b|(?<![=<>!])=(?![=>])"#, options: .regularExpression) == nil &&
                    (pureCalls?.matches(in: withoutStrings, range: callRange).allSatisfy { match in
                        guard let name = Range(match.range(at: 1), in: withoutStrings) else { return false }
                        return allowedCalls.contains(String(withoutStrings[name]))
                    } ?? false)
                guard influxQL || safeFlux || readOnlyFlux else {
                    throw GrafanaLiveError.unsupportedQuery
                }
            }
            result["datasource"] = source
            result["maxDataPoints"] = maxPoints
            // Flux duration literals do not accept fractional seconds (for example 21.6s).
            result["intervalMs"] = Int64(step.rounded(.up) * 1_000)
            return result
        }
        guard !targets.isEmpty else { return try GrafanaLiveMeasurements.decode(Data(#"{"results":{}}"#.utf8)) }
        let hidden = Set(targets.filter { $0["hide"] as? Bool == true }.compactMap { $0.string("refId") })
        guard !comparable.isEmpty, let offset = comparisonOffset else {
            return try GrafanaLiveMeasurements.decode(await queryData(targets, in: dates, hiding: hidden))
        }
        let previousDates = dates.lowerBound.addingTimeInterval(-offset)...dates.upperBound.addingTimeInterval(-offset)
        let comparisonTargets = Self.requiredTargets(for: comparable, among: targets, datasource: query.datasource)
        let comparisonVisible = Set(comparable.compactMap { $0.string("refId") })
        let comparisonHidden = Set(comparisonTargets.compactMap { $0.string("refId") }).subtracting(comparisonVisible)
        async let previousData = queryData(comparisonTargets, in: previousDates, hiding: comparisonHidden)
        let currentData = try await queryData(targets, in: dates, hiding: hidden)
        guard var response = try JSONSerialization.jsonObject(with: currentData) as? GrafanaJSON else {
            throw GrafanaLiveError.query
        }
        var comparison: GrafanaJSON = ["offset": offset]
        if let data = try? await previousData,
           let previous = (try? JSONSerialization.jsonObject(with: data)) as? GrafanaJSON {
            comparison["results"] = previous["results"]
        }
        try Task.checkCancellation()
        response["timeComparison"] = comparison
        let cachedData = try JSONSerialization.data(withJSONObject: response)
        return try GrafanaLiveMeasurements.decode(cachedData)
    }

    private static func requiredTargets(for visible: [GrafanaJSON], among targets: [GrafanaJSON],
                                        datasource: GrafanaJSON) -> [GrafanaJSON] {
        var required = Set(visible.compactMap { $0.string("refId") })
        var pending = visible
        let indexed = Dictionary(targets.compactMap { target in target.string("refId").map { ($0, target) } },
                                 uniquingKeysWith: { first, _ in first })
        while let target = pending.popLast() {
            let type = target.object("datasource").string("type") ?? datasource.string("type")
            guard type == "__expr__", let expression = target.string("expression") else { continue }
            let references: [String]
            switch target.string("type") {
            case "reduce", "resample":
                references = [expression.hasPrefix("$") ? String(expression.dropFirst()) : expression]
            default:
                references = expression.matches(of: #/\$\{([^}]+)\}|\$([a-zA-Z0-9_]+)/#)
                    .compactMap { ($0.1 ?? $0.2).map(String.init) }
            }
            for ref in references where required.insert(ref).inserted {
                if let dependency = indexed[ref] { pending.append(dependency) }
            }
        }
        return targets.filter { target in
            target.string("refId").map { required.contains($0) } ?? (target["hide"] as? Bool != true)
        }
    }

    private func queryData(_ targets: [GrafanaJSON], in dates: ClosedRange<Date>, hiding hidden: Set<String>) async throws -> Data {
        let data = try await request("api/ds/query", body: [
            "from": String(Int64(dates.lowerBound.timeIntervalSince1970 * 1_000)),
            "to": String(Int64(dates.upperBound.timeIntervalSince1970 * 1_000)),
            "queries": targets.map { target -> GrafanaJSON in
                var target = target
                target.removeValue(forKey: "hide")
                return target
            }
        ], acceptsQueryErrors: true)
        guard !hidden.isEmpty else { return data }
        guard var response = try JSONSerialization.jsonObject(with: data) as? GrafanaJSON,
              var results = response["results"] as? GrafanaJSON else { throw GrafanaLiveError.query }
        for ref in hidden {
            guard var result = results[ref] as? GrafanaJSON else { continue }
            result.removeValue(forKey: "frames")
            results[ref] = result
        }
        response["results"] = results
        return try JSONSerialization.data(withJSONObject: response)
    }

    private func request(_ path: String, parameters: [URLQueryItem] = [], body: GrafanaJSON? = nil,
                         acceptsQueryErrors: Bool = false, detectsSessionRotation: Bool = false) async throws -> Data {
        let url = path.split(separator: "/").reduce(baseURL) { $0.appendingPathComponent(String($1)) }
        var request = URLRequest(url: parameters.isEmpty ? url : url.appending(queryItems: parameters))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GrafanaLiveError.response }
        switch http.statusCode {
        case 200...299: break
        case 400 where acceptsQueryErrors: break
        case 401:
            // Grafana 13 uses a distinct HTTP 401 response for a session that can still be rotated.
            if detectsSessionRotation, data.count <= 16_384, http.mimeType == "application/json",
               let error = try? JSONSerialization.jsonObject(with: data) as? GrafanaJSON,
               error.string("messageId") == "session.token.rotate" {
                throw SessionRotationRequired()
            }
            throw GrafanaLiveError.unauthorized
        case 403: throw GrafanaLiveError.forbidden
        default: throw GrafanaLiveError.http(http.statusCode)
        }
        guard http.mimeType == "application/json", data.count <= 25_000_000 else { throw GrafanaLiveError.response }
        return data
    }

    private struct SessionRotationRequired: Error {}

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

enum GrafanaLiveTime {
    private static let units: [String: Calendar.Component] = [
        "s": .second, "m": .minute, "h": .hour, "d": .day, "w": .weekOfYear, "M": .month, "y": .year
    ]
    private static let dateMath = #/^(now)?(?:([+-]?)([0-9]{1,6})([smhdwMy]))?(?:\/([smhdwMy]))?$/#

    static func timeZone(_ name: String?) -> TimeZone {
        guard let name else { return .current }
        if name.caseInsensitiveCompare("UTC") == .orderedSame {
            return TimeZone(secondsFromGMT: 0) ?? .current
        }
        return TimeZone(identifier: name) ?? .current
    }

    static func range(_ range: GrafanaTimeRange, panel: GrafanaLiveQuery, now: Date, zone: String?) throws -> ClosedRange<Date> {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone(zone)
        calendar.firstWeekday = 2
        let from = range.allowsPanelTimeFrom && range.dates == nil ? panel.timeFrom ?? range.from : range.from
        guard var start = resolve(from, base: now, calendar: calendar),
              var end = resolve(range.to, base: now, calendar: calendar) else { throw GrafanaLiveError.timeRange }
        if let shift = panel.timeShift, !shift.isEmpty {
            guard let shiftedStart = resolve(shift, base: start, calendar: calendar),
                  let shiftedEnd = resolve(shift, base: end, calendar: calendar) else { throw GrafanaLiveError.timeRange }
            start = shiftedStart
            end = shiftedEnd
        }
        guard start < end else { throw GrafanaLiveError.timeRange }
        return start...end
    }

    static func displayRange(_ dates: ClosedRange<Date>) -> GrafanaTimeRange {
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return GrafanaTimeRange(from: dates.lowerBound.formatted(style), to: dates.upperBound.formatted(style))
    }

    static func panelTimeLabel(_ panel: GrafanaLiveQuery, dashboardRange: GrafanaTimeRange) -> String? {
        guard !panel.hideTimeOverride else { return nil }
        var labels: [String] = []
        if let from = panel.timeFrom, !from.isEmpty, dashboardRange.allowsPanelTimeFrom, dashboardRange.dates == nil {
            labels.append(relativeTimeLabel(from))
        }
        if let shift = panel.timeShift, !shift.isEmpty {
            let offset = shift.hasPrefix("now") ? String(shift.dropFirst(3)) : shift
            labels.append("Zeitverschiebung \(offset.hasPrefix("-") || offset.hasPrefix("+") ? offset : "-" + offset)")
        }
        if let comparison = panel.timeCompare, !comparison.isEmpty {
            labels.append(comparison == "__previousPeriod" ? "Vergleich mit vorherigem Zeitraum" : "Vergleich vor \(comparison)")
        }
        return labels.isEmpty ? nil : labels.joined(separator: " + ")
    }

    private static func relativeTimeLabel(_ expression: String) -> String {
        guard let match = expression.wholeMatch(of: dateMath) else { return expression }
        if let raw = match.3, let count = Int(raw), let unit = match.4 {
            let label: (singular: String, plural: String, ending: String) = switch unit {
            case "s": ("Sekunde", "Sekunden", "")
            case "m": ("Minute", "Minuten", "")
            case "h": ("Stunde", "Stunden", "")
            case "d": ("Tag", "Tage", "r")
            case "w": ("Woche", "Wochen", "")
            case "M": ("Monat", "Monate", "r")
            case "y": ("Jahr", "Jahre", "s")
            default: ("", "", "")
            }
            let prefix = match.2 == "+" ? "Nächste" : "Letzte"
            return count == 1 ? "\(prefix)\(label.ending) \(label.singular)" : "\(prefix) \(count) \(label.plural)"
        }
        switch expression {
        case "now/d": return "Heute bisher"
        case "now/w": return "Diese Woche bisher"
        case "now/M": return "Dieser Monat bisher"
        case "now/y": return "Dieses Jahr bisher"
        default: return expression
        }
    }

    static func intervalSeconds(_ interval: String?) -> Double? {
        guard let interval, let match = interval.wholeMatch(of: dateMath),
              let raw = match.3, let value = Double(raw), let unit = match.4,
              let scale = ["s": 1.0, "m": 60.0, "h": 3_600.0, "d": 86_400.0, "w": 604_800.0][String(unit)] else { return nil }
        return value * scale
    }

    static func comparisonOffset(_ comparison: String?, in dates: ClosedRange<Date>) -> TimeInterval? {
        if comparison == "__previousPeriod" {
            return dates.upperBound.timeIntervalSince(dates.lowerBound)
        }
        guard let comparison,
              let match = comparison.wholeMatch(of: #/([0-9]+(?:\.[0-9]+)?)(ms|[smhdwMy])/#),
              let count = Double(match.1), count > 0 else { return nil }
        // Grafana's comparison uses fixed durations, including 30 days for a month.
        let seconds = ["ms": 0.001, "s": 1.0, "m": 60.0, "h": 3_600.0, "d": 86_400.0,
                       "w": 604_800.0, "M": 2_592_000.0, "y": 31_536_000.0]
        let offset = count * seconds[String(match.2), default: 0]
        let earliest = dates.lowerBound.timeIntervalSince1970 - offset
        return earliest * 1_000 > Double(Int64.min) ? offset : nil
    }

    private static func resolve(_ expression: String, base: Date, calendar: Calendar) -> Date? {
        if let date = GrafanaCell.text(expression).date { return date }
        guard !expression.isEmpty, let match = expression.wholeMatch(of: dateMath) else { return nil }
        var result = base
        if let raw = match.3, let amount = Int(raw), let unit = match.4, let component = units[String(unit)] {
            guard let adjusted = calendar.date(byAdding: component, value: match.2 == "+" ? amount : -amount, to: result) else { return nil }
            result = adjusted
        }
        if let rounding = match.5, let component = units[String(rounding)] {
            return calendar.dateInterval(of: component, for: result)?.start
        }
        return result
    }
}

import BackgroundTasks
import os
import UIKit
import WidgetKit

struct GrafanaWidgetRefreshActivity: Codable {
    struct Event: Codable, Identifiable {
        var id = UUID()
        let date: Date
        let message: String
    }

    var earliestStart: Date?
    var lastSystemStart: Date?
    var lastSuccess: Date?
    var result: String?
    var schedulingIssue: String?
    var events: [Event]?
}

final class GrafanaWidgetRefreshDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        GrafanaWidgetRefresh.register()
        return true
    }
}

@MainActor
enum GrafanaWidgetRefresh {
    static let activityKey = "grafanaViewer.widgetRefreshActivity"
    private static let log = Logger(subsystem: "eu.dwegmann.Kurvenlabor", category: "WidgetRefresh")
    private static let identifier = (Bundle.main.bundleIdentifier ?? "eu.dwegmann.GrafanaViewer") + ".widget-refresh"
    private static let minimumInterval: TimeInterval = 30 * 60
    private static var refreshing = false
    private static var preparation: Task<Void, Never>?
    private static var generation = UUID()

    private enum SessionFailure: Error { case unavailable, expired, inactive }

    enum ScheduleTrigger: String {
        case catalogChanged = "Panelauswahl"
        case appBackgrounded = "App im Hintergrund"
        case settingsOpened = "Einstellungen"
    }

    @MainActor private struct Trace {
        let source: String
        let id = String(UUID().uuidString.prefix(6))
        let start = ContinuousClock.now

        func note(_ message: String) {
            let elapsed = (ContinuousClock.now - start).formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated))
            GrafanaWidgetRefresh.note("[\(source) \(id), \(elapsed)] \(message)")
        }
    }

    private static var server: URL? {
        let address = UserDefaults.standard.string(forKey: "grafanaViewer.server") ?? GrafanaOrigin.defaultServer
        return GrafanaOrigin.base(address)?.url
    }

    static func register() {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated {
                let trace = Trace(source: "iPadOS")
                let work = Task {
                    trace.note("Hintergrundauftrag gestartet. Geschützte Daten verfügbar: \(UIApplication.shared.isProtectedDataAvailable). Stromsparmodus: \(ProcessInfo.processInfo.isLowPowerModeEnabled).")
                    record {
                        $0.lastSystemStart = .now
                        $0.result = "Hintergrundabruf läuft."
                    }
                    await schedule(trace: trace)
                    let success = await refresh(trace: trace)
                    task.expirationHandler = nil
                    let completed = success && !Task.isCancelled
                    trace.note("Hintergrundauftrag an iPadOS zurückgemeldet. Erfolg: \(completed).")
                    task.setTaskCompleted(success: completed)
                }
                task.expirationHandler = {
                    work.cancel()
                    Task { @MainActor in trace.note("iPadOS hat das Zeitbudget beendet.") }
                }
            }
        }
        note(registered ? "Hintergrundauftrag bei iPadOS registriert." : "Registrierung des Hintergrundauftrags bei iPadOS fehlgeschlagen.")
    }

    static func updateSchedule(_ trigger: ScheduleTrigger) {
        Task { await schedule(trace: Trace(source: trigger.rawValue)) }
    }

    static func cancel() {
        generation = UUID()
        preparation?.cancel()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        record { $0.earliestStart = nil }
        note("Geplanten Hintergrundauftrag storniert.")
    }

    static func prepareSession(validateExisting: Bool) {
        guard preparation == nil, !refreshing, UIApplication.shared.applicationState == .active,
              let server, let catalog = try? GrafanaWidgetStore.catalog(), !catalog.graphs.isEmpty else { return }
        let scope = catalog.accountScope
        try? GrafanaCredentialStore.removeLegacyWidgetToken(for: scope)
        if !validateExisting,
           let cookies = try? GrafanaCredentialStore.widgetSession(for: scope, server: server), !cookies.isEmpty { return }
        let revision = generation
        preparation = Task {
            defer { preparation = nil }
            let trace = Trace(source: "Sitzung")
            trace.note("Widget-Sitzung beim Öffnen vorbereiten.")
            do {
                let api = try await openSession(server: server, scope: scope, revision: revision, trace: trace)
                defer { api.close() }
                if isCurrent(server: server, scope: scope, revision: revision) {
                    try GrafanaCredentialStore.saveWidgetSession(api.sessionCookies, for: scope, server: server)
                    trace.note("Widget-Sitzung gespeichert.")
                }
            } catch {
                trace.note("Vorbereitung fehlgeschlagen: \(diagnosticError(error)).")
            }
        }
    }

    private static func schedule(trace: Trace) async {
        let status = UIApplication.shared.backgroundRefreshStatus
        trace.note("Planung geprüft. Hintergrundaktualisierung: \(backgroundStatus(status)). Stromsparmodus: \(ProcessInfo.processInfo.isLowPowerModeEnabled).")
        guard status == .available else {
            record {
                $0.earliestStart = nil
                $0.schedulingIssue = "Die Hintergrundaktualisierung ist in iPadOS deaktiviert oder eingeschränkt."
            }
            return
        }
        trace.note("Ausstehende iPadOS-Aufträge abfragen.")
        let pending = await BGTaskScheduler.shared.pendingTaskRequests()
        guard !Task.isCancelled else { return }
        do {
            guard let catalog = try GrafanaWidgetStore.catalog(), !catalog.graphs.isEmpty else {
                trace.note("Planung ohne markierte Panels.")
                if pending.contains(where: { $0.identifier == identifier }) { cancel() }
                return
            }
            if let existing = pending.first(where: { $0.identifier == identifier }) {
                trace.note("Auftrag bereits ausstehend. Frühester Start: \(startDate(existing.earliestBeginDate)).")
                record {
                    $0.earliestStart = existing.earliestBeginDate
                    $0.schedulingIssue = nil
                }
                return
            }
            let request = BGAppRefreshTaskRequest(identifier: identifier)
            request.earliestBeginDate = .now.addingTimeInterval(minimumInterval)
            try BGTaskScheduler.shared.submit(request)
            trace.note("iPadOS hat den Auftrag angenommen. Frühester Start: \(startDate(request.earliestBeginDate)).")
            record {
                $0.earliestStart = request.earliestBeginDate
                $0.schedulingIssue = nil
            }
        } catch {
            record {
                $0.earliestStart = nil
                $0.schedulingIssue = "iPadOS hat die nächste Hintergrundaufgabe nicht angenommen."
            }
            trace.note("Planung fehlgeschlagen: \(diagnosticError(error)).")
        }
    }

    static func refresh() async -> Bool {
        await refresh(trace: Trace(source: "Manuell"))
    }

    private static func refresh(trace: Trace) async -> Bool {
        guard !refreshing else {
            trace.note("Abruf übersprungen. Ein anderer Widget-Abruf läuft.")
            return true
        }
        refreshing = true
        defer { refreshing = false }
        let revision = generation
        do {
            trace.note("Datenabruf begonnen.")
            if preparation != nil { trace.note("Warte auf Vorbereitung der Widget-Sitzung.") }
            await preparation?.value
            try Task.checkCancellation()
            guard let catalog = try GrafanaWidgetStore.catalog(), !catalog.graphs.isEmpty else {
                return finish("Keine markierten Panels.", success: true, trace: trace)
            }
            trace.note("Widget-Katalog gelesen. Markierte Panels: \(catalog.graphs.count). Installierte Widgets abfragen.")
            let widgets: [WidgetInfo] = try await withCheckedThrowingContinuation { continuation in
                WidgetCenter.shared.getCurrentConfigurations { continuation.resume(with: $0) }
            }
            let installed = widgets.filter { $0.kind == GrafanaWidgetStore.kind }
            var unreadable = 0
            var unavailable = 0
            let selectedIDs = Set(installed.compactMap { widget in
                let configuration = widget.widgetConfigurationIntent(of: GrafanaWidgetConfiguration.self)
                if configuration == nil { unreadable += 1 }
                let selected = (configuration ?? GrafanaWidgetConfiguration()).selectedGraph(in: catalog.graphs)
                if selected == nil { unavailable += 1 }
                return selected?.id
            })
            let graphs = catalog.graphs.filter { selectedIDs.contains($0.id) }
            trace.note("Installierte Grafana-Widgets: \(installed.count). Unterschiedliche ausgewählte Panels: \(graphs.count).")
            if unreadable > 0 || unavailable > 0 {
                trace.note("Ohne lesbare Konfiguration: \(unreadable). Ohne zuordenbares Panel: \(unavailable).")
            }
            guard !graphs.isEmpty else {
                return finish("Kein installiertes Widget mit ausgewähltem Panel.", success: true, trace: trace)
            }
            guard let server else {
                return finish("Grafana-Adresse fehlt.", success: false, trace: trace)
            }

            let scope = catalog.accountScope
            let api = try await openSession(server: server, scope: scope, revision: revision, trace: trace)
            var sessionRejected = false
            defer {
                if isCurrent(server: server, scope: scope, revision: revision) {
                    do {
                        if sessionRejected {
                            try GrafanaCredentialStore.removeWidgetSession(for: scope)
                        } else {
                            try GrafanaCredentialStore.saveWidgetSession(api.sessionCookies, for: scope, server: server)
                        }
                    } catch {
                        trace.note("Sitzungsstand konnte nicht gespeichert werden: \(diagnosticError(error)).")
                    }
                }
                api.close()
            }
            let preferences = GrafanaViewerDashboardPreferences.load(key: catalog.accountScope)
            let trendPreparation = GrafanaViewerTrendPreparation()
            let due = graphs.map { graph in
                (graph, (try? GrafanaWidgetStore.snapshot(for: graph.id))?.fetchedAt ?? .distantPast)
            }.sorted { $0.1 < $1.1 }
            var dashboards: [String: Result<GrafanaDashboard, Error>] = [:]
            var success = true
            var updated = false
            for (index, item) in due.enumerated() {
                let (graph, _) = item
                let panelLabel = "Panel \(index + 1)/\(due.count)"
                try Task.checkCancellation()
                guard isCurrent(server: server, scope: scope, revision: revision) else { throw SessionFailure.inactive }
                guard try GrafanaWidgetStore.catalog()?.graphs.contains(where: { $0.id == graph.id }) == true else { continue }
                if dashboards[graph.dashboardUID] == nil {
                    trace.note("\(panelLabel): Dashboard abrufen.")
                    do {
                        dashboards[graph.dashboardUID] = .success(try await api.dashboard(uid: graph.dashboardUID))
                        trace.note("\(panelLabel): Dashboard erhalten.")
                    } catch {
                        dashboards[graph.dashboardUID] = .failure(error)
                        trace.note("\(panelLabel): Dashboard-Abruf fehlgeschlagen: \(diagnosticError(error)).")
                    }
                }
                do {
                    guard let dashboard = try dashboards[graph.dashboardUID]?.get(),
                          let panel = dashboard.layout.widgetPanel(id: graph.panelID), GrafanaWidgetGraph.supports(panel) else {
                        trace.note("\(panelLabel): Panel fehlt oder wird als Widget nicht unterstützt.")
                        GrafanaViewerWidget.removeSnapshot(for: graph)
                        continue
                    }
                    let period = preferences.period(for: graph.dashboardUID)
                    let range = period.range(defaultTime: dashboard.time)
                    let dates = try GrafanaLiveTime.range(range, panel: panel.liveQuery, now: .now, zone: dashboard.timeZone)
                    trace.note("\(panelLabel): Messwerte abrufen.")
                    let measurements = try await api.measurements(for: panel.liveQuery, in: dates)
                    trace.note("\(panelLabel): Abfrage erhalten. Reihen: \(measurements.frames.count). Unvollständig: \(measurements.incomplete).")
                    try Task.checkCancellation()
                    let snapshot = GrafanaViewerPanelSnapshot(dates: dates, fetchedAt: .now, measurements: measurements)
                    let key = GrafanaViewerPanelKey(dashboardUID: graph.dashboardUID, panel: panel, period: period,
                                                   range: range, timeZone: dashboard.timeZone)
                    let trend = await trendPreparation.trend(for: snapshot, panel: panel, key: key, timeZone: dashboard.timeZone)
                    trace.note("\(panelLabel): Vorschau erzeugen und speichern.")
                    let published = await GrafanaViewerWidget.publish(snapshot, graph: graph, panel: panel, trend: trend?.model) {
                        trace.note("\(panelLabel): \($0)")
                    }
                    success = published && success
                    updated = published || updated
                } catch {
                    try Task.checkCancellation()
                    trace.note("\(panelLabel): Verarbeitung fehlgeschlagen: \(diagnosticError(error)).")
                    switch error {
                    case GrafanaLiveError.unauthorized:
                        sessionRejected = true
                        throw SessionFailure.expired
                    case GrafanaLiveError.forbidden, GrafanaLiveError.http(404):
                        GrafanaViewerWidget.removeSnapshot(for: graph)
                    default: break
                    }
                    success = false
                }
            }
            let message = if success && updated {
                "Widget-Vorschauen aktualisiert."
            } else {
                success ? "Keine neuen Vorschauen vorhanden." : "Ein Teil des Widget-Abrufs ist fehlgeschlagen."
            }
            return finish(message, success: success, trace: trace, updated: updated)
        } catch let error where error is GrafanaCredentialStore.Failure || error is SessionFailure {
            trace.note("Abruf abgebrochen: \(diagnosticError(error)).")
            switch error {
            case GrafanaCredentialStore.Failure.locked, SessionFailure.unavailable, SessionFailure.expired:
                return finish("Öffne Panelion, um die Grafana-Sitzung für Widgets zu erneuern.", success: false, trace: trace)
            case SessionFailure.inactive:
                return finish("Der Widget-Abruf wurde beendet.", success: false, trace: trace)
            default:
                return finish("Der Widget-Abruf ist fehlgeschlagen.", success: false, trace: trace)
            }
        } catch is CancellationError {
            return finish("Der Widget-Abruf wurde beendet.", success: false, trace: trace)
        } catch {
            trace.note("Abruf fehlgeschlagen: \(diagnosticError(error)).")
            return finish("Der Widget-Abruf ist fehlgeschlagen.", success: false, trace: trace)
        }
    }

    private static func openSession(server: URL, scope: String, revision: UUID, trace: Trace) async throws -> GrafanaLiveAPI {
        trace.note("Widget-Sitzung aus dem Schlüsselbund lesen.")
        let cookies = try GrafanaCredentialStore.widgetSession(for: scope, server: server)
        if !cookies.isEmpty {
            let api = GrafanaLiveAPI(baseURL: server, cookies: cookies)
            do {
                trace.note("Gespeicherte Sitzung bei Grafana prüfen.")
                let rotated = try await api.checkSignIn()
                trace.note(rotated ? "Grafana-Sitzung per Cookie-Wechsel erneuert." : "Grafana hat die Sitzung bestätigt.")
                return api
            } catch {
                api.close()
                switch error {
                case GrafanaLiveError.unauthorized, GrafanaLiveError.http(302), GrafanaLiveError.http(303), GrafanaLiveError.http(307):
                    trace.note("Grafana hat die gespeicherte Sitzung abgelehnt: \(diagnosticError(error)).")
                    guard isCurrent(server: server, scope: scope, revision: revision) else { throw SessionFailure.inactive }
                    try GrafanaCredentialStore.removeWidgetSession(for: scope)
                default:
                    throw error
                }
            }
        } else {
            trace.note("Keine gespeicherte Widget-Sitzung verfügbar.")
        }
        return try await signIn(server: server, scope: scope, revision: revision, trace: trace)
    }

    private static func signIn(server: URL, scope: String, revision: UUID, trace: Trace) async throws -> GrafanaLiveAPI {
        try Task.checkCancellation()
        guard isCurrent(server: server, scope: scope, revision: revision) else { throw SessionFailure.inactive }
        trace.note("Gespeicherte Anmeldung für neue Sitzung lesen.")
        guard let credentials = try GrafanaCredentialStore.load(for: server),
              GrafanaViewerCache(server: server, user: credentials.user).preferencesKey == scope else {
            throw SessionFailure.unavailable
        }
        let api = GrafanaLiveAPI(baseURL: server)
        do {
            trace.note("Bei Grafana anmelden.")
            try await api.signIn(user: credentials.user, password: credentials.password)
            try Task.checkCancellation()
            guard isCurrent(server: server, scope: scope, revision: revision) else { throw SessionFailure.inactive }
            let cookies = api.sessionCookies
            guard !cookies.isEmpty else {
                trace.note("Grafana hat kein Sitzungscookie geliefert.")
                throw SessionFailure.unavailable
            }
            try GrafanaCredentialStore.saveWidgetSession(cookies, for: scope, server: server)
            trace.note("Neue Widget-Sitzung gespeichert.")
            return api
        } catch {
            api.close()
            throw error
        }
    }

    private static func isCurrent(server: URL, scope: String, revision: UUID) -> Bool {
        guard generation == revision, Self.server == server, let catalog = try? GrafanaWidgetStore.catalog() else { return false }
        return catalog.accountScope == scope && !catalog.graphs.isEmpty
    }

    @discardableResult
    private static func finish(_ message: String, success: Bool, trace: Trace, updated: Bool = false) -> Bool {
        trace.note(message)
        record {
            $0.result = message
            if updated { $0.lastSuccess = .now }
        }
        return success
    }

    static func diagnosticError(_ error: Error) -> String {
        switch error {
        case GrafanaCredentialStore.Failure.locked: return "Schlüsselbund gesperrt"
        case GrafanaCredentialStore.Failure.storage: return "Schlüsselbundfehler bei der Anmeldung"
        case let failure as GrafanaWidgetStore.Failure:
            return failure.status.map { "Widget-Schlüsselbund (\($0))" } ?? "Widget-Schlüsselbund"
        case SessionFailure.unavailable: return "Sitzung oder passende gespeicherte Anmeldung fehlt"
        case SessionFailure.expired: return "Grafana-Sitzung abgelaufen"
        case SessionFailure.inactive: return "Widget-Auswahl oder Anmeldung hat sich geändert"
        case GrafanaLiveError.unauthorized: return "HTTP 401"
        case GrafanaLiveError.forbidden: return "HTTP 403"
        case GrafanaLiveError.http(let status): return "HTTP \(status)"
        case GrafanaLiveError.response: return "Ungültige Grafana-Antwort"
        case GrafanaLiveError.query: return "Grafana-Panel-Abfrage fehlgeschlagen"
        case GrafanaLiveError.unsupportedQuery: return "Panel-Abfrage nicht unterstützt"
        case GrafanaLiveError.timeRange: return "Ungültiger Panel-Zeitraum"
        case let error as URLError: return "Netzwerkfehler (\(error.code.rawValue))"
        case is CancellationError: return "Abgebrochen"
        default:
            let nsError = error as NSError
            if nsError.domain == "BGTaskSchedulerErrorDomain" { return "iPadOS-Planungsfehler (\(nsError.code))" }
            return "\(type(of: error)) (\(nsError.code))"
        }
    }

    private static func backgroundStatus(_ status: UIBackgroundRefreshStatus) -> String {
        switch status {
        case .available: "verfügbar"
        case .denied: "deaktiviert"
        case .restricted: "eingeschränkt"
        @unknown default: "unbekannt"
        }
    }

    private static func startDate(_ date: Date?) -> String {
        date?.formatted(.iso8601) ?? "ohne Vorgabe"
    }

    private static func note(_ message: String) {
        log.notice("\(message, privacy: .public)")
        record {
            var events = $0.events ?? []
            events.append(.init(date: .now, message: message))
            $0.events = Array(events.suffix(240))
        }
    }

    private static func record(_ update: (inout GrafanaWidgetRefreshActivity) -> Void) {
        let defaults = UserDefaults.standard
        var activity = defaults.data(forKey: activityKey)
            .flatMap { try? JSONDecoder().decode(GrafanaWidgetRefreshActivity.self, from: $0) }
            ?? GrafanaWidgetRefreshActivity()
        update(&activity)
        if let data = try? JSONEncoder().encode(activity) { defaults.set(data, forKey: activityKey) }
    }
}

private extension GrafanaLayout {
    func widgetPanel(id: Int) -> GrafanaPanel? {
        switch self {
        case .grid(let entries):
            entries.first { $0.panel.id == id }?.panel
        case .groups(let groups, _):
            groups.lazy.compactMap { $0.layout.widgetPanel(id: id) }.first
        }
    }
}

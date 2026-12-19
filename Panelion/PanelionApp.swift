import CoreFoundation
import Darwin
import os
import QuartzCore
import SwiftUI
import UIKit

@main
struct PanelionApp: App {
    @UIApplicationDelegateAdaptor(GrafanaWidgetRefreshDelegate.self) private var widgetRefreshDelegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("grafanaViewer.server") private var server = GrafanaOrigin.defaultServer
    @State private var showsServerSettings = false

    var body: some Scene {
        WindowGroup {
            Group {
                if let url = GrafanaOrigin.base(server)?.url {
                    GrafanaViewer(server: url) { showsServerSettings = true }
                        .id(url)
                } else {
                    ContentUnavailableView {
                        Label("Grafana-Instanz fehlt", systemImage: "server.rack")
                    } actions: {
                        Button("HTTPS-Adresse eintragen") { showsServerSettings = true }
                    }
                }
            }
            .preferredColorScheme(.dark)
            .sheet(isPresented: $showsServerSettings) {
                GrafanaViewerSettings(server: $server)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { GrafanaWidgetRefresh.updateSchedule(.appBackgrounded) }
            }
        }
    }
}

private struct GrafanaViewerSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var server: String
    @State private var address = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("HTTPS-Adresse", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .navigationTitle("Grafana-Instanz")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        guard let url = GrafanaOrigin.base(address)?.url else { return }
                        server = url.absoluteString
                        dismiss()
                    }
                    .disabled(GrafanaOrigin.base(address)?.url == nil)
                }
            }
            .onAppear { address = server }
        }
    }
}

private struct GrafanaViewer: View {
    let server: URL
    let openSettings: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("grafanaViewer.period") private var previousPeriod = GrafanaViewerPeriod.dashboard
    @AppStorage("grafanaViewer.dashboardZoom") private var dashboardZoom = GrafanaViewerZoom.percent100
    @State private var account: Account?
    @State private var session: GrafanaViewerSession?
    @State private var dashboard: GrafanaDashboard?
    @State private var catalog: [GrafanaDashboardLink]?
    @State private var preferences = GrafanaViewerDashboardPreferences()
    @State private var showsDashboardSettings = false
    @State private var showsPanelSearch = false
    @State private var showsWidgetSettings = false
    @State private var loadingCatalog = false
    @State private var catalogIssue: String?
    @State private var request: GrafanaViewerRequest?
    @State private var refreshMonitor = GrafanaViewerRefreshMonitor()
    @State private var refreshID = UUID()
    @State private var restoring = true
    @State private var refreshing = false
    @State private var signingOut = false
    @State private var wasInBackground = false
    @State private var inactiveSince: ContinuousClock.Instant?
    @State private var user = ""
    @State private var password = ""
    @State private var issue: String?
    @State private var notice: String?
    @State private var scrollDiagnosticsEnabled = false
    @State private var scrollDiagnostics = GrafanaScrollDiagnostics()

    private struct Account {
        let credentials: GrafanaLiveCredentials
        let cache: GrafanaViewerCache
        var saved: Bool

        init(credentials: GrafanaLiveCredentials, server: URL, saved: Bool) {
            self.credentials = credentials
            self.saved = saved
            cache = GrafanaViewerCache(server: server, user: credentials.user)
        }
    }

    var body: some View {
        let revision = refreshID
        let currentSession = session
        VStack(spacing: 0) {
            header
            Divider().overlay(GrafanaTheme.border)
            dashboardContent
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    let favorites = preferences.favorites(in: catalog ?? [])
                    if !favorites.isEmpty {
                        GrafanaViewerDashboardSwitcher(favorites: favorites, selectedUID: selectedUID, open: openDashboard)
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GrafanaTheme.canvas.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(GrafanaTheme.accent)
        .task(id: revision) { await load(revision: revision) }
        .task(id: reconnectDelay) {
            guard let seconds = reconnectDelay else { return }
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            if reconnectDelay == seconds { refresh() }
        }
        .task(id: currentSession?.id) {
            if let currentSession { await loadCatalog(using: currentSession) }
        }
        .sheet(isPresented: $showsDashboardSettings) { dashboardSettings }
        .sheet(isPresented: $showsWidgetSettings) {
            GrafanaWidgetRefreshSettings()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if restoring { refreshID = UUID() }
        }
        .onChange(of: scrollDiagnosticsEnabled) { _, enabled in
            if !enabled { scrollDiagnostics.stop() }
        }
        .onChange(of: scenePhase) { _, newPhase in handleScenePhase(newPhase) }
        .alert("Panelion", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") { notice = nil }
        } message: {
            Text(notice ?? "")
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        guard phase == .active else {
            scrollDiagnostics.stop()
            if inactiveSince == nil { inactiveSince = .now }
            if phase == .background { wasInBackground = true }
            return
        }

        let wasInactiveLongEnough = inactiveSince.map { $0.duration(to: .now) >= .seconds(30) } ?? false
        let shouldRefresh = wasInBackground || wasInactiveLongEnough
        wasInBackground = false
        inactiveSince = nil
        if shouldRefresh, account != nil, !signingOut {
            // Replace an interrupted refresh with a request for the current time range.
            refresh()
        }
    }

    @ViewBuilder private var dashboardContent: some View {
        if let dashboard, let uid = dashboard.uid, let account {
            dashboardScroll(dashboard, uid: uid, cache: account.cache)
                .id(uid)
        } else if restoring || (refreshing && account != nil) || signingOut {
            ProgressView(restoring ? "Letzten Datenstand laden" : "Grafana wird geladen")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if account?.saved == true || session != nil {
            ContentUnavailableView {
                Label("Dashboard nicht verfügbar", systemImage: "rectangle.grid.2x2")
            } description: {
                Text(issue ?? catalogIssue ?? "Für dieses Konto sind keine Dashboards verfügbar.")
            } actions: {
                Button("Dashboards auswählen") { showsDashboardSettings = true }
                Button("Erneut versuchen") { refresh() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            signInForm
        }
    }

    private var dashboardSettings: some View {
        let currentSession = session
        return GrafanaViewerDashboardSettings(catalog: catalog, favoriteUIDs: Set(preferences.favoriteUIDs),
                                              selectedUID: selectedUID, loading: loadingCatalog || refreshing && session == nil,
                                              issue: catalogIssue, open: openDashboard, toggleFavorite: toggleFavorite,
                                              refresh: refreshCatalog)
            .task(id: currentSession?.id) {
                if let currentSession { await loadCatalog(using: currentSession) }
            }
    }

    private var selectedUID: String? { dashboard?.uid ?? preferences.selectedUID }

    private var preferredDashboardUID: String? {
        selectedUID ?? GrafanaOrigin.initialDashboard(in: catalog)
    }

    private var reconnectDelay: Int? {
        guard scenePhase == .active, !refreshing, !signingOut, request == nil, issue != nil,
              let dashboard, let uid = dashboard.uid else { return nil }
        return preferences.refreshOption(for: uid).seconds(dashboard.refreshInterval)
    }

    private func refreshSelection(for uid: String) -> Binding<GrafanaViewerRefreshOption> {
        Binding {
            preferences.refreshOption(for: uid)
        } set: { option in
            guard let account, dashboard?.uid == uid else { return }
            preferences.setRefreshOption(option, for: uid)
            preferences.save(key: account.cache.preferencesKey)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            let pendingTitle = catalog?.first { $0.uid == selectedUID }?.title
            VStack(alignment: .leading, spacing: 0) {
                Text(dashboard?.title ?? pendingTitle ?? "Panelion")
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("grafana-viewer-title")
                if let dashboard, let uid = dashboard.uid {
                    GrafanaViewerRefreshStatus(monitor: refreshMonitor, configured: dashboard.refreshInterval,
                                               option: refreshSelection(for: uid))
                }
            }
            Spacer(minLength: 0)
            if let uid = dashboard?.uid {
                Button("Panel suchen", systemImage: "magnifyingglass") { showsPanelSearch = true }
                    .labelStyle(.iconOnly)
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityIdentifier("grafana-viewer-search")
                Picker("Zeitraum", selection: periodSelection(for: uid)) {
                    ForEach(GrafanaViewerPeriod.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .accessibilityLabel("Zeitraum")
                .accessibilityIdentifier("grafana-viewer-period")
                Button("Aktualisieren", systemImage: "arrow.clockwise") { refresh() }
                    .labelStyle(.iconOnly)
                    .disabled(refreshing)
                    .accessibilityIdentifier("grafana-viewer-refresh")
            }
            Menu("Einstellungen", systemImage: "gearshape") {
                Button("Grafana-Instanz", systemImage: "server.rack", action: openSettings)
                if account?.saved == true || session != nil {
                    Button("Dashboards", systemImage: "rectangle.grid.2x2") { showsDashboardSettings = true }
                }
                if let dashboard, let uid = dashboard.uid {
                    Picker("Automatisch aktualisieren", selection: refreshSelection(for: uid)) {
                        ForEach(GrafanaViewerRefreshOption.allCases, id: \.self) { item in
                            Text(item.title(dashboard.refreshInterval)).tag(item)
                        }
                    }
                    .pickerStyle(.menu)
                    Picker("Dashboard-Zoom", selection: $dashboardZoom) {
                        ForEach(GrafanaViewerZoom.allCases, id: \.self) { zoom in
                            Text(zoom.title).tag(zoom)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("grafana-viewer-zoom")
                    Button("Panel-Cache", systemImage: "internaldrive") {
                        Task { await showPanelStorage(uid: uid) }
                    }
                }
                if #available(iOS 18, *), dashboard != nil {
                    Toggle("Scroll-Diagnose", isOn: $scrollDiagnosticsEnabled)
                }
                if account != nil {
                    Button("Widget-Aktualisierung", systemImage: "rectangle.grid.1x2") { showsWidgetSettings = true }
                    Button("Abmelden", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        Task { await signOut() }
                    }
                }
            }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("grafana-viewer-settings")
        }
        .buttonStyle(.bordered)
        .tint(GrafanaTheme.subdued)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func showPanelStorage(uid: String) async {
        guard let cache = account?.cache else { return }
        let result = try? await cache.panelStorage(uid: uid)
        guard dashboard?.uid == uid, account?.cache === cache else { return }
        guard let result else {
            notice = "Der Panel-Cache konnte nicht gelesen werden."
            return
        }
        let size = ByteCountFormatter.string(fromByteCount: result.bytes, countStyle: .file)
        var lines = ["Panel-Cache dieses Dashboards für alle Zeiträume", "\(result.count) Dateien · \(size)"]
        if let oldest = result.oldest, let newest = result.newest {
            lines.append("Älteste Speicherung: \(oldest.formatted(date: .abbreviated, time: .shortened))")
            lines.append("Neueste Speicherung: \(newest.formatted(date: .abbreviated, time: .shortened))")
        }
        notice = lines.joined(separator: "\n")
    }

    private func dashboardScroll(_ dashboard: GrafanaDashboard, uid: String, cache: GrafanaViewerCache) -> some View {
        let period = preferences.period(for: uid)
        let interval = preferences.refreshOption(for: uid).seconds(dashboard.refreshInterval)
        let starredGraphs = Dictionary(preferences.starredGraphs.filter { $0.dashboardUID == uid }.map { ($0.panelID, $0) },
                                       uniquingKeysWith: { first, _ in first })
        let rowExpansion = Binding {
            preferences.rowExpansion(for: uid)
        } set: { rows in
            preferences.setRowExpansion(rows, for: uid)
            preferences.save(key: cache.preferencesKey)
        }
        return GrafanaViewerNavigation(layout: dashboard.layout, storageKey: cache.preferencesKey + ".position." + uid,
                                       showsSearch: $showsPanelSearch, rowExpansion: rowExpansion) { navigation in
            let scroll = ScrollView {
                if let issue {
                    Label("Aktualisierung fehlgeschlagen: \(issue)", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(GrafanaTheme.subdued)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding([.horizontal, .top], 12)
                } else if refreshing {
                    ProgressView("Verbindung zu Grafana")
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding([.horizontal, .top], 12)
                }
                GrafanaViewerGrid(layout: dashboard.layout, zoom: dashboardZoom, rowExpansion: rowExpansion, navigation: navigation) { panel in
                    let widgetAction: (() -> Void)? = if GrafanaWidgetGraph.supports(panel) {
                        { toggleWidgetGraph(panel, dashboard: dashboard, uid: uid) }
                    } else {
                        nil
                    }
                    return GrafanaViewerPanel(dashboardUID: uid, panel: panel, period: period, range: period.range(defaultTime: dashboard.time),
                                              timeZone: dashboard.timeZone, cache: cache, request: request, connecting: refreshing,
                                              widgetGraph: panel.id.flatMap { starredGraphs[$0] }, toggleWidgetStar: widgetAction,
                                              monitor: refreshMonitor, interval: interval,
                                              reconnect: { if !refreshing { refresh() } })
                }
                .padding(8 * dashboardZoom.scale)
            }
            .refreshable { if !refreshing { refresh() } }
            return measuredScroll(scroll)
        }
    }

    @ViewBuilder private func measuredScroll<Content: View>(_ scroll: Content) -> some View {
        if #available(iOS 18, *), scrollDiagnosticsEnabled {
            scroll.onScrollPhaseChange { _, phase in
                switch phase {
                case .interacting:
                    scrollDiagnostics.start(phase: "interacting")
                case .decelerating:
                    scrollDiagnostics.start(phase: "decelerating")
                case .animating:
                    scrollDiagnostics.start(phase: "animating")
                default:
                    scrollDiagnostics.stop()
                }
            }
            .onDisappear { scrollDiagnostics.stop() }
        } else {
            scroll
        }
    }

    private var signInForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Anmelden").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(server.host() ?? server.absoluteString)
                    .font(.subheadline)
                    .foregroundStyle(GrafanaTheme.subdued)
                TextField("E-Mail oder Benutzername", text: $user)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("grafana-viewer-user")
                SecureField("Passwort", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("grafana-viewer-password")
                if let issue { Text(issue).font(.subheadline).foregroundStyle(LabColor.coral) }
                HStack {
                    Button("Anmelden", action: signIn)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSignIn)
                        .accessibilityIdentifier("grafana-viewer-sign-in")
                    if account != nil, issue != nil {
                        Button("Erneut versuchen") { refresh() }
                            .buttonStyle(.bordered)
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            .onSubmit(signIn)
            .padding(24)
            .frame(maxWidth: 420)
            .background(GrafanaTheme.panel, in: RoundedRectangle(cornerRadius: 8))
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private var canSignIn: Bool {
        !refreshing && !signingOut && !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    private func signIn() {
        guard canSignIn else { return }
        let credentials = GrafanaLiveCredentials(user: user.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        setAccount(credentials, saved: false)
        password = ""
        refresh()
    }

    private func setAccount(_ credentials: GrafanaLiveCredentials, saved: Bool) {
        let account = Account(credentials: credentials, server: server, saved: saved)
        self.account = account
        preferences = .load(key: account.cache.preferencesKey)
        catalog = nil
        catalogIssue = nil
        if saved { try? publishWidgetCatalog() }
        else { try? GrafanaViewerWidget.clear() }
    }

    private func openDashboard(_ uid: String) {
        guard let account else { return }
        let alreadyLoading = refreshing && selectedUID == uid
        preferences.selectedUID = uid
        preferences.save(key: account.cache.preferencesKey)
        guard dashboard?.uid != uid, !alreadyLoading else { return }
        dashboard = nil
        refreshMonitor = GrafanaViewerRefreshMonitor()
        refresh(reconnect: false)
    }

    private func toggleFavorite(_ uid: String) {
        guard let account else { return }
        preferences.toggleFavorite(uid)
        preferences.save(key: account.cache.preferencesKey)
    }

    private func toggleWidgetGraph(_ panel: GrafanaPanel, dashboard: GrafanaDashboard, uid: String) {
        guard let account, self.dashboard?.uid == uid,
              let graph = GrafanaWidgetGraph(panel: panel, dashboardUID: uid, dashboardTitle: dashboard.title,
                                             accountScope: account.cache.preferencesKey) else { return }
        var updated = preferences
        updated.toggleWidgetGraph(graph)
        do {
            try publishWidgetCatalog(preferences: updated)
            preferences = updated
            updated.save(key: account.cache.preferencesKey)
        } catch {
            notice = "Die Widget-Auswahl konnte nicht gespeichert werden."
        }
    }

    private func publishWidgetCatalog(preferences updated: GrafanaViewerDashboardPreferences? = nil, validateSession: Bool = false) throws {
        guard let account else { return }
        let graphs = (updated ?? preferences).starredGraphs
        let allowed = catalog.map { Set($0.map(\.uid)) }
        let visible = allowed.map { allowed in graphs.filter { allowed.contains($0.dashboardUID) } } ?? graphs
        try GrafanaViewerWidget.publish(GrafanaWidgetCatalog(accountScope: account.cache.preferencesKey, graphs: visible))
        if self.account?.saved == true, !visible.isEmpty { GrafanaWidgetRefresh.prepareSession(validateExisting: validateSession) }
    }

    private func periodSelection(for uid: String) -> Binding<GrafanaViewerPeriod> {
        Binding {
            preferences.period(for: uid)
        } set: { period in
            guard let account, dashboard?.uid == uid, preferences.period(for: uid) != period else { return }
            preferences.setPeriod(period, for: uid)
            preferences.save(key: account.cache.preferencesKey)
            if let request { self.request = GrafanaViewerRequest(session: request.session) }
        }
    }

    private func displayDashboard(_ dashboard: GrafanaDashboard, account: Account) {
        if let uid = dashboard.uid, preferences.migratePeriod(previousPeriod, to: uid) {
            preferences.save(key: account.cache.preferencesKey)
        }
        self.dashboard = dashboard
    }

    private func refresh(reconnect: Bool = true) {
        issue = nil
        refreshing = true
        request = nil
        if reconnect {
            session = nil
            loadingCatalog = false
            catalogIssue = nil
        }
        refreshID = UUID()
    }

    private func refreshCatalog() async {
        if let session {
            await loadCatalog(using: session)
        } else if !refreshing {
            refresh()
        }
    }

    private func loadCatalog(using session: GrafanaViewerSession) async {
        guard let account, self.session === session, !loadingCatalog else { return }
        loadingCatalog = true
        catalogIssue = nil
        defer { if self.session === session { loadingCatalog = false } }
        do {
            let entries = try await session.api.dashboards()
            guard !Task.isCancelled, self.session === session else { return }
            catalog = entries
            try? publishWidgetCatalog()
            try? await account.cache.storeDashboards(entries)
        } catch {
            guard !Task.isCancelled, self.session === session else { return }
            catalogIssue = grafanaViewerErrorMessage(error)
        }
    }

    private func load(revision: UUID) async {
        if restoring {
            do {
                if let credentials = try GrafanaCredentialStore.load(for: server) {
                    user = credentials.user
                    setAccount(credentials, saved: true)
                } else {
                    try? GrafanaViewerWidget.clear()
                }
            } catch GrafanaCredentialStore.Failure.locked {
                return
            } catch {
                try? GrafanaViewerWidget.clear()
                issue = "Die gespeicherten Anmeldedaten konnten nicht gelesen werden."
            }
            restoring = false
        }
        guard let account else { return }
        refreshing = true
        defer { if refreshID == revision { refreshing = false } }

        if account.saved, catalog == nil {
            let cached = await account.cache.dashboards()
            guard active(revision) else { return }
            catalog = cached
            try? publishWidgetCatalog()
        }
        var uid = preferredDashboardUID
        if let uid, account.saved, dashboard == nil {
            let cached = await account.cache.dashboard(uid: uid)
            guard active(revision) else { return }
            if let cached { displayDashboard(cached, account: account) }
        }

        let connection: GrafanaViewerSession
        do {
            if let session {
                connection = session
            } else {
                connection = GrafanaViewerSession(server: server)
                try await connection.api.signIn(user: account.credentials.user, password: account.credentials.password)
                guard active(revision) else { return }
                session = connection
                if !account.saved { saveCredentials(account.credentials) }
                try? publishWidgetCatalog(validateSession: true)
            }
        } catch {
            guard active(revision) else { return }
            switch error {
            case GrafanaLiveError.unauthorized, GrafanaLiveError.forbidden:
                await signOut(reason: error.localizedDescription)
            default:
                issue = grafanaViewerErrorMessage(error)
                catalogIssue = issue
            }
            return
        }

        if catalog == nil || uid == nil {
            await loadCatalog(using: connection)
            guard active(revision) else { return }
            uid = preferredDashboardUID
        }
        guard let uid else { return }

        do {
            let document = try await connection.api.dashboardDocument(uid: uid)
            guard active(revision) else { return }
            do {
                try await account.cache.storeDashboard(document.data, uid: uid)
            } catch where !Task.isCancelled {
                if active(revision) { notice = "Das Dashboard konnte nicht lokal gespeichert werden." }
            }
            guard active(revision) else { return }
            displayDashboard(document.dashboard, account: account)
            request = GrafanaViewerRequest(session: connection)
        } catch {
            guard active(revision) else { return }
            switch error {
            case GrafanaLiveError.unauthorized:
                await signOut(reason: error.localizedDescription)
            case GrafanaLiveError.forbidden, GrafanaLiveError.http(404):
                dashboard = nil
                issue = grafanaViewerErrorMessage(error)
                for graph in preferences.starredGraphs where graph.dashboardUID == uid {
                    GrafanaViewerWidget.removeSnapshot(for: graph)
                }
                try? await account.cache.removeDashboard(uid: uid)
                guard active(revision) else { return }
                await loadCatalog(using: connection)
                if active(revision), let fallback = preferredDashboardUID, fallback != uid {
                    refresh(reconnect: false)
                }
            default:
                issue = grafanaViewerErrorMessage(error)
            }
        }
    }

    private func saveCredentials(_ credentials: GrafanaLiveCredentials) {
        do {
            try GrafanaCredentialStore.save(credentials, for: server)
            account?.saved = true
        } catch {
            notice = "Grafana ist verbunden. Die Anmeldung konnte nicht im Schlüsselbund gespeichert werden."
        }
    }

    private func active(_ revision: UUID) -> Bool {
        !Task.isCancelled && refreshID == revision && !signingOut
    }

    private func signOut(reason: String? = nil) async {
        guard !signingOut else { return }
        signingOut = true
        defer { signingOut = false }
        GrafanaWidgetRefresh.cancel()
        let oldAccount = account
        account = nil
        session = nil
        request = nil
        dashboard = nil
        catalog = nil
        catalogIssue = nil
        loadingCatalog = false
        preferences = GrafanaViewerDashboardPreferences()
        refreshMonitor = GrafanaViewerRefreshMonitor()
        showsDashboardSettings = false
        showsPanelSearch = false
        showsWidgetSettings = false
        refreshID = UUID()
        refreshing = false
        issue = reason
        password = ""
        do {
            try GrafanaViewerWidget.clear()
        } catch {
            notice = "Der Datenstand des Widgets konnte nicht gelöscht werden."
        }
        do {
            try GrafanaCredentialStore.remove(for: server)
        } catch {
            notice = "Die gespeicherten Anmeldedaten konnten nicht aus dem Schlüsselbund entfernt werden."
        }
        if let scope = oldAccount?.cache.preferencesKey {
            try? GrafanaCredentialStore.removeLegacyWidgetToken(for: scope)
            do {
                try GrafanaCredentialStore.removeWidgetSession(for: scope)
            } catch {
                notice = "Die Widget-Sitzung konnte nicht aus dem Schlüsselbund entfernt werden."
            }
        }
        do {
            try await oldAccount?.cache.clear()
        } catch {
            notice = "Der lokale Datenstand konnte nicht gelöscht werden."
        }
    }
}

func grafanaViewerErrorMessage(_ error: Error) -> String {
    switch (error as? URLError)?.code {
    case .notConnectedToInternet: "Das iPad ist offline."
    case .timedOut: "Grafana antwortet nicht."
    case .cannotFindHost, .cannotConnectToHost, .networkConnectionLost: "Grafana ist gerade nicht erreichbar."
    default: error.localizedDescription
    }
}

private struct GrafanaScrollRunLoop {
    struct Snapshot {
        let waiting: TimeInterval
        let beforeWaitingObservers: TimeInterval
        let wakeups: Int
    }

    private var waiting: TimeInterval = 0
    private var beforeWaitingObservers: TimeInterval = 0
    private var wakeups = 0
    private var waitingSince: TimeInterval?
    private var notifyingSince: TimeInterval?

    mutating func willNotifyBeforeWaiting(at time: TimeInterval) {
        notifyingSince = time
    }

    mutating func willWait(at time: TimeInterval) {
        if let notifyingSince {
            beforeWaitingObservers += max(0, time - notifyingSince)
        }
        notifyingSince = nil
        waitingSince = time
    }

    mutating func resume(at time: TimeInterval, wokeUp: Bool) {
        if let waitingSince { waiting += max(0, time - waitingSince) }
        waitingSince = nil
        if wokeUp { wakeups += 1 }
    }

    func snapshot(at time: TimeInterval) -> Snapshot {
        Snapshot(waiting: waiting + (waitingSince.map { max(0, time - $0) } ?? 0),
                 beforeWaitingObservers: beforeWaitingObservers + (notifyingSince.map { max(0, time - $0) } ?? 0),
                 wakeups: wakeups)
    }
}

private struct GrafanaScrollTiming: Codable, Sendable {
    struct Sample {
        let callback: TimeInterval
        let budget: TimeInterval
        let displayTimestamp: TimeInterval
        let mainCPUTime: UInt64
        let runLoop: GrafanaScrollRunLoop.Snapshot
        let phase: String
    }

    struct Activity: Codable, Sendable {
        let displayIntervalMs: Double
        let callbackDelayMs: Double
        let mainCPUMs: Double?
        let runLoopWaitingMs: Double
        let beforeWaitingObserversMs: Double
        let runLoopWakeups: Int
        let phase: String
    }

    struct Gap: Codable, Sendable {
        let startedAt: TimeInterval
        let durationMs: Double
        let budgetMs: Double
        let activity: Activity?
    }

    private(set) var callbacks = 0
    private(set) var lateIntervals = 0
    private(set) var longestIntervalMs = 0.0
    private(set) var shortestBudgetMs: Double?
    private(set) var longestBudgetMs = 0.0
    private(set) var gaps: [Gap]? = []
    private var previousSample: Sample?

    private enum CodingKeys: String, CodingKey {
        case callbacks, lateIntervals, longestIntervalMs, shortestBudgetMs, longestBudgetMs, gaps
    }

    mutating func record(_ sample: Sample) -> Gap? {
        guard sample.budget > 0 else { return nil }
        let previous = previousSample
        previousSample = sample
        callbacks += 1
        let milliseconds = sample.budget * 1_000
        shortestBudgetMs = min(shortestBudgetMs ?? milliseconds, milliseconds)
        longestBudgetMs = max(longestBudgetMs, milliseconds)
        guard let previous else { return nil }
        let interval = sample.callback - previous.callback
        longestIntervalMs = max(longestIntervalMs, interval * 1_000)
        // A refresh-rate change can legitimately lengthen the next interval.
        let expected = max(previous.budget, sample.budget)
        guard interval > 1.5 * expected else { return nil }
        lateIntervals += 1
        let mainCPU = previous.mainCPUTime > 0 && sample.mainCPUTime >= previous.mainCPUTime
            ? Double(sample.mainCPUTime - previous.mainCPUTime) / 1_000_000 : nil
        let activity = Activity(displayIntervalMs: (sample.displayTimestamp - previous.displayTimestamp) * 1_000,
                                callbackDelayMs: (sample.callback - sample.displayTimestamp) * 1_000,
                                mainCPUMs: mainCPU,
                                runLoopWaitingMs: (sample.runLoop.waiting - previous.runLoop.waiting) * 1_000,
                                beforeWaitingObserversMs: (sample.runLoop.beforeWaitingObservers -
                                                            previous.runLoop.beforeWaitingObservers) * 1_000,
                                runLoopWakeups: sample.runLoop.wakeups - previous.runLoop.wakeups,
                                phase: sample.phase)
        let gap = Gap(startedAt: previous.callback, durationMs: interval * 1_000, budgetMs: expected * 1_000,
                      activity: activity)
        if (gaps?.count ?? 0) < 32 {
            gaps?.append(gap)
        } else if let shortest = gaps?.enumerated().min(by: { $0.element.durationMs < $1.element.durationMs }),
                  shortest.element.durationMs < gap.durationMs {
            gaps?[shortest.offset] = gap
        }
        return gap
    }
}

@MainActor private final class GrafanaScrollDiagnostics: NSObject {
    private struct Report: Codable, Sendable {
        let startedAt: Date
        let startMediaTime: TimeInterval
        let durationMs: Double
        let timing: GrafanaScrollTiming
        let rendering: GrafanaRenderSignposts.Capture?
    }

    private static let writer = DispatchQueue(label: "GrafanaScrollDiagnostics")
    private static let log = Logger(subsystem: "eu.dwegmann.Kurvenlabor", category: "Scroll")
    private static let signposter = OSSignposter(subsystem: "eu.dwegmann.Kurvenlabor", category: "Scroll")
    private var link: CADisplayLink?
    private var startedAt = Date()
    private var startMediaTime = 0.0
    private var timing = GrafanaScrollTiming()
    private var capture: UUID?
    private var scrollInterval: OSSignpostIntervalState?
    private var phase = ""
    private var runLoop = GrafanaScrollRunLoop()
    private var observers: [CFRunLoopObserver] = []

    func start(phase: String) {
        self.phase = phase
        guard link == nil else { return }
        startedAt = .now
        startMediaTime = CACurrentMediaTime()
        timing = GrafanaScrollTiming()
        runLoop = GrafanaScrollRunLoop()
        capture = GrafanaRenderSignposts.startCapture()
        if Self.signposter.isEnabled {
            scrollInterval = Self.signposter.beginInterval("Dashboard scroll", id: Self.signposter.makeSignpostID())
        }
        observeRunLoop()
        let link = CADisplayLink(target: self, selector: #selector(sample(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        for observer in observers { CFRunLoopObserverInvalidate(observer) }
        observers.removeAll()
        if let scrollInterval {
            Self.signposter.endInterval("Dashboard scroll", scrollInterval)
            self.scrollInterval = nil
        }
        let rendering = capture.flatMap(GrafanaRenderSignposts.finishCapture)
        capture = nil
        guard timing.callbacks >= 2 else { return }
        let report = Report(startedAt: startedAt, startMediaTime: startMediaTime,
                            durationMs: (CACurrentMediaTime() - startMediaTime) * 1_000,
                            timing: timing, rendering: rendering)
        let url = URL.cachesDirectory.appending(path: "grafana-scroll-diagnostics.json")
        let log = Self.log
        Self.writer.async {
            let existing = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Report].self, from: $0) } ?? []
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try encoder.encode(Array((existing + [report]).suffix(30))).write(to: url, options: [.atomic, .completeFileProtection])
                log.info("Scroll: \(report.timing.callbacks, privacy: .public) callbacks, \(report.timing.lateIntervals, privacy: .public) late intervals, max \(report.timing.longestIntervalMs, privacy: .public) ms")
            } catch {
                log.error("Scroll report could not be saved: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    @objc private func sample(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let sample = GrafanaScrollTiming.Sample(callback: now, budget: link.targetTimestamp - link.timestamp,
                                                displayTimestamp: link.timestamp,
                                                mainCPUTime: clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID),
                                                runLoop: runLoop.snapshot(at: now), phase: phase)
        if let gap = timing.record(sample), Self.signposter.isEnabled {
            Self.signposter.emitEvent("Late scroll callback", "\(gap.durationMs) ms")
        }
    }

    private func observeRunLoop() {
        let earlyPhases: CFRunLoopActivity = [.entry, .afterWaiting, .beforeWaiting]
        if let early = CFRunLoopObserverCreateWithHandler(nil, earlyPhases.rawValue, true, CFIndex.min, { [weak self] _, phase in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                if phase == .beforeWaiting {
                    self.runLoop.willNotifyBeforeWaiting(at: now)
                } else {
                    self.runLoop.resume(at: now, wokeUp: phase == .afterWaiting)
                }
            }
        }) {
            observers.append(early)
        }
        if let late = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max, { [weak self] _, _ in
            MainActor.assumeIsolated { self?.runLoop.willWait(at: CACurrentMediaTime()) }
        }) {
            observers.append(late)
        }
        for observer in observers { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes) }
    }
}

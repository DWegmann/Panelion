import SwiftUI

final class GrafanaLiveConnection {
    let api: GrafanaLiveAPI
    let dashboard: GrafanaDashboard

    init(api: GrafanaLiveAPI, dashboard: GrafanaDashboard) {
        self.api = api
        self.dashboard = dashboard
    }

    deinit { api.close() }
}

struct GrafanaLiveView: View {
    let server: String
    @Binding var connection: GrafanaLiveConnection?
    @State private var user = ""
    @State private var password = ""
    @State private var checkedCredentials = false
    @State private var attempt: SignInAttempt?
    @State private var error: String?
    @State private var keychainMessage: String?

    private struct SignInAttempt {
        let id = UUID()
        let credentials: GrafanaLiveCredentials
        let restored: Bool
    }

    var body: some View {
        Group {
            if let baseURL = GrafanaOrigin.base(server)?.url {
                if let connection, connection.api.baseURL == baseURL {
                    GrafanaNativeDashboard(connection: connection) { signOut(baseURL: baseURL) }
                } else {
                    signInForm(host: baseURL.host() ?? server)
                        .task(id: baseURL) { restoreCredentials(baseURL: baseURL) }
                        .task(id: attempt?.id) {
                            guard let attempt else { return }
                            await signIn(baseURL: baseURL, attempt: attempt)
                        }
                }
            } else {
                ContentUnavailableView("Grafana-Server fehlt", systemImage: "gearshape",
                                       description: Text("Trage unter dem Zahnrad eine gültige HTTPS-Adresse ein."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LabColor.canvas)
        .tint(LabColor.mint)
        .alert("Grafana-Schlüsselbund", isPresented: Binding(get: { keychainMessage != nil }, set: { if !$0 { keychainMessage = nil } })) {
            Button("OK") { keychainMessage = nil }
        } message: {
            Text(keychainMessage ?? "")
        }
    }

    private func signInForm(host: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Dashboard", systemImage: "chart.xyaxis.line")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Melde dich bei \(host) mit deinem Grafana-Konto an.")
                    .font(.subheadline)
                    .foregroundStyle(LabColor.secondary)

                VStack(spacing: 10) {
                    TextField("E-Mail oder Benutzername", text: $user)
                        .textContentType(.username)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("grafana-live-user")
                    SecureField("Passwort", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("grafana-live-password")
                }
                .textFieldStyle(.roundedBorder)
                .disabled(attempt != nil)
                .onSubmit(submit)

                if let error {
                    Text(error).font(.subheadline).foregroundStyle(LabColor.coral)
                }

                Button("Anmelden", action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSignIn)
                    .accessibilityIdentifier("grafana-live-sign-in")
                if attempt != nil { ProgressView("Dashboard wird geladen") }
                Text("Die App merkt sich deine Anmeldung im Schlüsselbund dieses Geräts.")
                    .font(.footnote)
                    .foregroundStyle(LabColor.secondary)
            }
            .padding(24)
            .frame(maxWidth: 450, alignment: .leading)
            .background(LabColor.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(LabColor.border).allowsHitTesting(false) }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.top)
    }

    private var canSignIn: Bool {
        attempt == nil && !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    private func submit() {
        guard canSignIn else { return }
        error = nil
        let credentials = GrafanaLiveCredentials(user: user.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        password = ""
        attempt = SignInAttempt(credentials: credentials, restored: false)
    }

    private func restoreCredentials(baseURL: URL) {
        guard !checkedCredentials else { return }
        checkedCredentials = true
        do {
            if let credentials = try GrafanaCredentialStore.load(for: baseURL) {
                user = credentials.user
                attempt = SignInAttempt(credentials: credentials, restored: true)
            }
        } catch {
            self.error = "Die gespeicherten Anmeldedaten konnten nicht gelesen werden."
        }
    }

    private func signIn(baseURL: URL, attempt: SignInAttempt) async {
        let api = GrafanaLiveAPI(baseURL: baseURL)
        defer { self.attempt = nil }
        do {
            try await api.signIn(user: attempt.credentials.user, password: attempt.credentials.password)
            let uid: String
            if let preferred = GrafanaOrigin.defaultDashboardUID {
                uid = preferred
            } else if let first = try await api.dashboards().first {
                uid = first.uid
            } else {
                api.close()
                error = "Für dieses Konto sind keine Dashboards verfügbar."
                return
            }
            let dashboard = try await api.dashboard(uid: uid)
            try Task.checkCancellation()
            if !attempt.restored {
                do {
                    try GrafanaCredentialStore.save(attempt.credentials, for: baseURL)
                } catch {
                    keychainMessage = "Die Anmeldung gilt für diese Sitzung. Speichern im Schlüsselbund ist fehlgeschlagen."
                }
            }
            connection = GrafanaLiveConnection(api: api, dashboard: dashboard)
        } catch {
            api.close()
            guard !Task.isCancelled else { return }
            if case GrafanaLiveError.unauthorized = error {
                if attempt.restored { try? GrafanaCredentialStore.remove(for: baseURL) }
                self.error = "Die Anmeldung bei Grafana ist fehlgeschlagen. Prüfe deine Anmeldedaten."
            } else {
                self.error = error.localizedDescription
            }
        }
    }

    private func signOut(baseURL: URL) {
        do {
            try GrafanaCredentialStore.remove(for: baseURL)
            connection = nil
        } catch {
            keychainMessage = "Die Anmeldedaten konnten nicht aus dem Schlüsselbund entfernt werden."
        }
    }
}

private struct GrafanaNativeDashboard: View {
    let connection: GrafanaLiveConnection
    let signOut: () -> Void
    @State private var period = Period.dashboard
    @State private var refreshDate = Date()

    private enum Period: String, CaseIterable {
        case dashboard = "Dashboard-Zeitraum"
        case day = "Letzte 24 Stunden"
        case week = "Letzte 7 Tage"
        case month = "Letzte 30 Tage"

        func range(defaultTime: GrafanaTimeRange?) -> GrafanaTimeRange {
            switch self {
            case .dashboard: defaultTime ?? GrafanaTimeRange(from: "now-2d", to: "now")
            case .day: GrafanaTimeRange(from: "now-24h", to: "now")
            case .week: GrafanaTimeRange(from: "now-7d", to: "now")
            case .month: GrafanaTimeRange(from: "now-30d", to: "now")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            dashboardHeader
            Divider().overlay(GrafanaTheme.border)
            ScrollView {
                GrafanaLayoutView(layout: connection.dashboard.layout, usesDashboardGrid: true) { panel in
                    GrafanaLivePanel(panel: panel, api: connection.api,
                                     time: period.range(defaultTime: connection.dashboard.time),
                                     timeZone: connection.dashboard.timeZone, refreshDate: refreshDate)
                }
                .padding(8)
            }
            .refreshable { refreshDate = Date() }
        }
        .background(GrafanaTheme.canvas)
        .tint(GrafanaTheme.subdued)
        .onChange(of: period) { _, _ in refreshDate = Date() }
    }

    private var dashboardHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack { dashboardTitle; Spacer(minLength: 16); dashboardActions }
            VStack(alignment: .leading, spacing: 10) { dashboardTitle; dashboardActions }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var dashboardTitle: some View {
        Text(connection.dashboard.title)
            .font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("grafana-live-title")
    }

    private var dashboardActions: some View {
        HStack(spacing: 10) {
            Picker("Zeitraum", selection: $period) {
                ForEach(Period.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel("Zeitraum")

            Button("Aktualisieren", systemImage: "arrow.clockwise") { refreshDate = Date() }
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("grafana-live-refresh")

            Button("Abmelden", systemImage: "rectangle.portrait.and.arrow.right", action: signOut)
                .labelStyle(.iconOnly)
                .accessibilityIdentifier("grafana-live-sign-out")
        }
        .buttonStyle(.bordered)
        .fixedSize()
    }
}

private struct GrafanaLivePanel: View {
    let panel: GrafanaPanel
    let api: GrafanaLiveAPI
    let time: GrafanaTimeRange
    let timeZone: String?
    let refreshDate: Date
    @State private var frames: [GrafanaFrame] = []
    @State private var displayTime: GrafanaTimeRange?
    @State private var status = GrafanaLivePanelStatus.loading

    var body: some View {
        GrafanaPanelCard(panel: panel, frames: frames, time: displayTime, loadData: nil, openOriginal: nil, liveStatus: status,
                         timeZone: timeZone, dashboardRange: time)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("grafana-live-panel-\(panel.id ?? 0)")
            .task(id: refreshDate) { await load() }
    }

    private func load() async {
        guard panel.isSupported, !panel.isText else { return }
        status = .loading
        frames = []
        do {
            let dates = try GrafanaLiveTime.range(time, panel: panel.liveQuery, now: refreshDate, zone: timeZone)
            let result = try await api.measurements(for: panel.liveQuery, in: dates)
            try Task.checkCancellation()
            displayTime = GrafanaLiveTime.displayRange(dates)
            frames = result.frames
            status = result.incomplete ? .partial : .loaded
        } catch {
            guard !Task.isCancelled else { return }
            status = .failed(error.localizedDescription)
        }
    }
}

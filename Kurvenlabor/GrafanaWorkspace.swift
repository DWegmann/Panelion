import SwiftUI
import UniformTypeIdentifiers
import WebKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

private struct GrafanaDocument: Codable, Identifiable {
    var id = UUID()
    let filename: String
    let json: Data
    var panelData: [String: Data] = [:]
}

private enum GrafanaLibrary {
    static func url() throws -> URL {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            .appendingPathComponent("Kurvenlabor", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("Grafana-Library.json")
    }

    static func load() throws -> [GrafanaDocument] {
        let file = try url()
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([GrafanaDocument].self, from: Data(contentsOf: file))
    }

    static func save(_ documents: [GrafanaDocument]) throws {
        try JSONEncoder().encode(documents).write(to: url(), options: .atomic)
    }

    static func testSelection() throws -> GrafanaDocument? {
        let directory = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: false)
        let file = directory.appendingPathComponent("Dashboard-Vergleich.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try Data(contentsOf: file)
        let dashboard = try GrafanaConverter.dashboard(from: data)
        return GrafanaDocument(filename: dashboard.title, json: data)
    }
}

struct GrafanaWorkspace: View {
    private enum FileTarget { case dashboard, panel(document: UUID, key: String) }
    private enum Mode { case live, imported }

    let onClose: () -> Void
    @AppStorage("kurvenlabor.grafana.server") private var server = GrafanaOrigin.defaultServer
    @State private var mode = Mode.live
    @State private var liveConnection: GrafanaLiveConnection?
    @State private var documents: [GrafanaDocument] = []
    @State private var testSelection: GrafanaDocument?
    @State private var activeID: UUID?
    @State private var dashboard: GrafanaDashboard?
    @State private var attachments: [String: [GrafanaFrame]] = [:]
    @State private var fileTarget = FileTarget.dashboard
    @State private var opensFile = false
    @State private var error: String?
    @State private var opensServerSettings = false
    @State private var serverInput = ""
    @State private var original: URL?
    @State private var loaded = false

    private var availableDocuments: [GrafanaDocument] {
        guard let testSelection, !documents.contains(where: { $0.json == testSelection.json }) else { return documents }
        return [testSelection] + documents
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(GrafanaTheme.border)
            if mode == .live {
                GrafanaLiveView(server: server, connection: $liveConnection)
                    .id(server)
            } else if let original {
                GrafanaOriginalView(url: original)
                    .id(original)
            } else if let dashboard {
                localDashboard(dashboard)
                    .id(activeID)
            } else {
                welcome
            }
        }
        .background(GrafanaTheme.canvas)
        .foregroundStyle(.white)
        .tint(GrafanaTheme.accent)
        .fileImporter(isPresented: $opensFile, allowedContentTypes: [.json]) { result in
            importFile(result)
        }
        .alert("Grafana-Import", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
        .sheet(isPresented: $opensServerSettings) {
            serverSettings
        }
        .onChange(of: server) { _, _ in liveConnection = nil }
        .task(id: mode) {
            guard mode == .imported else { return }
            guard !loaded else { return }
            loaded = true
            do {
                documents = try GrafanaLibrary.load()
                if let recent = documents.last { select(recent) }
                testSelection = try GrafanaLibrary.testSelection()
                if dashboard == nil, let testSelection { select(testSelection) }
            } catch {
                self.error = "Die lokale Grafana-Bibliothek konnte nicht geladen werden. \(error.localizedDescription)"
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Button(action: onClose) {
                    Label("Kurvenlabor", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("grafana-close")
                Spacer(minLength: 0)
                if mode == .imported, let original {
                    Link(destination: original) {
                        Label("Im Browser", systemImage: "safari")
                    }
                    .buttonStyle(.borderless)
                }
                Button {
                    serverInput = server
                    opensServerSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .padding(4)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Grafana-Server einstellen")
            }
            .font(.system(size: 13, weight: .semibold))

            Picker("Grafana-Ansicht", selection: $mode) {
                Text("Live").tag(Mode.live)
                Text("Import").tag(Mode.imported)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 280)
            .accessibilityIdentifier("grafana-mode")

            if mode == .imported {
                ViewThatFits(in: .horizontal) {
                    HStack { title; Spacer(minLength: 14); dashboardActions }
                    VStack(alignment: .leading, spacing: 8) { title; dashboardActions }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(original != nil ? "Grafana-Original" : dashboard?.title ?? "Grafana-Import")
                .font(.system(size: 23, weight: .semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if original != nil {
                Text("Gespeicherte Server-Version").font(.caption).foregroundStyle(GrafanaTheme.subdued)
            }
        }
    }

    private var dashboardActions: some View {
        HStack(spacing: 8) {
            if original != nil {
                Button("Zur Vorschau") { original = nil }.buttonStyle(.bordered)
            } else {
                if !availableDocuments.isEmpty {
                    Menu {
                        ForEach(availableDocuments) { document in
                            Button(document.filename) { select(document) }
                        }
                    } label: {
                        Label("Bibliothek", systemImage: "folder")
                    }
                    .accessibilityIdentifier("grafana-library")
                }
                Button("JSON importieren", systemImage: "square.and.arrow.down") {
                    fileTarget = .dashboard
                    opensFile = true
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("grafana-import-file")
                if let uid = dashboard?.uid, GrafanaOrigin.dashboard(server: server, uid: uid) != nil {
                    Button("Original", systemImage: "arrow.up.right.square") { openOriginal(uid, time: dashboard?.time) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("grafana-open-original")
                }
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .fixedSize(horizontal: true, vertical: false)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 17) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(GrafanaTheme.accent)
                .accessibilityHidden(true)
            Text("Deine Grafana-Dashboards auf dem iPad")
                .font(.title2.weight(.semibold))
            Text("Importiere einen Classic-, V1- oder V2-Export. Für die lokale Vorschau kannst du Messwerte aus dem Panel-Inspektor dazuladen.")
                .foregroundStyle(GrafanaTheme.subdued)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack { demoButton; originalButton }
                VStack(alignment: .leading) { demoButton; originalButton }
            }
        }
        .padding(25)
        .frame(maxWidth: 570, alignment: .leading)
        .background(GrafanaTheme.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(GrafanaTheme.border) }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var demoButton: some View {
        Button("Beispiel mit Messwerten") {
            do {
                let demo = GrafanaDocument(filename: "Raumklima (Beispiel)", json: try Self.example())
                select(demo)
            } catch {
                self.error = error.localizedDescription
            }
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("grafana-example")
    }

    @ViewBuilder private var originalButton: some View {
        if let uid = GrafanaOrigin.defaultDashboardUID {
            Button("Dashboard im Original", systemImage: "arrow.up.right.square") {
                openOriginal(uid)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("grafana-original")
        }
    }

    private func localDashboard(_ item: GrafanaDashboard) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack { dashboardDetails(item); Spacer(); previewLabel }
                    VStack(alignment: .leading, spacing: 4) { dashboardDetails(item); previewLabel }
                }
                GrafanaLayoutView(layout: item.layout) { panel in
                    let url = item.uid.flatMap { uid in
                        panel.id.flatMap { GrafanaOrigin.dashboard(server: server, uid: uid, panelID: $0, time: item.time) }
                    }
                    return GrafanaPanelCard(
                        panel: panel,
                        frames: attachments[panel.key] ?? panel.snapshot,
                        time: item.time,
                        loadData: {
                            guard let activeID, documents.contains(where: { $0.id == activeID }) else {
                                error = "Importiere zuerst ein Dashboard als JSON-Datei."
                                return
                            }
                            fileTarget = .panel(document: activeID, key: panel.key)
                            opensFile = true
                        },
                        openOriginal: url.map { target in { original = target } }
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: 1800)
            .frame(maxWidth: .infinity)
        }
    }

    private func dashboardDetails(_ item: GrafanaDashboard) -> some View {
        let count = item.panelCount == 1 ? "1 Panel" : "\(item.panelCount) Panels"
        let details = [item.model, count, item.time?.label].compactMap { $0 }.joined(separator: "  ·  ")
        return Text(details).font(.system(size: 12, design: .monospaced)).foregroundStyle(GrafanaTheme.subdued)
    }

    private var previewLabel: some View {
        Text("Lokale Vorschau").font(.system(size: 12, weight: .semibold)).foregroundStyle(GrafanaTheme.subdued)
    }

    private var serverSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Grafana-Server").font(.title2.weight(.semibold))
            Text("Adresse der Instanz für Live-Dashboards und die Originalansicht.")
                .font(.subheadline).foregroundStyle(GrafanaTheme.subdued)
            TextField("https://grafana.example", text: $serverInput)
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            HStack {
                Button("Abbrechen") { opensServerSettings = false }.buttonStyle(.borderless)
                Spacer()
                Button("Speichern") {
                    server = serverInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    opensServerSettings = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(GrafanaOrigin.base(serverInput) == nil)
            }
        }
        .padding(24)
        .frame(minWidth: 320, maxWidth: 500)
        .background(GrafanaTheme.panel)
        .preferredColorScheme(.dark)
    }

    private func importFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 25_000_000 {
                throw GrafanaImportError.tooLarge
            }
            let data = try Data(contentsOf: url)
            var changed = documents
            switch fileTarget {
            case .dashboard:
                let imported = try GrafanaConverter.dashboard(from: data)
                if let match = changed.firstIndex(where: { $0.json == data }) {
                    select(changed[match])
                    return
                }
                let document = GrafanaDocument(filename: imported.title, json: data)
                changed.append(document)
                try GrafanaLibrary.save(changed)
                documents = changed
                select(document)
            case .panel(let id, let key):
                guard let index = changed.firstIndex(where: { $0.id == id }) else { return }
                let frames = try GrafanaConverter.frames(from: data)
                changed[index].panelData[key] = data
                try GrafanaLibrary.save(changed)
                documents = changed
                if activeID == id { attachments[key] = frames }
            }
        } catch {
            if (error as NSError).code != NSUserCancelledError {
                self.error = error.localizedDescription
            }
        }
    }

    private func select(_ document: GrafanaDocument) {
        do {
            dashboard = try GrafanaConverter.dashboard(from: document.json)
            attachments = document.panelData.compactMapValues { try? GrafanaConverter.frames(from: $0) }
            activeID = document.id
            original = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openOriginal(_ uid: String, time: GrafanaTimeRange? = nil) {
        guard let url = GrafanaOrigin.dashboard(server: server, uid: uid, time: time) else {
            error = "Für diese Konfiguration fehlt eine gültige Dashboard-UID oder Server-Adresse."
            return
        }
        original = url
    }

    private static func example() throws -> Data {
        let start = 1_786_435_200_000
        let hours = (0..<24).map { start + $0 * 3_600_000 }
        let living: [Double] = (0..<24).map { index in
            let hour = Double(index)
            let daily = cos(hour * Double.pi / 12) * 0.9
            let variation = sin(hour * 0.9) * 0.12
            return 21.3 - daily + variation
        }
        let bed: [Double] = (0..<24).map { index in
            let daily = cos(Double(index) * Double.pi / 12 + 0.5)
            return 19.8 - daily * 0.65
        }
        let combined: GrafanaJSON = [
            "schema": ["fields": [["name": "Time", "type": "time"], ["name": "Wohnzimmer", "type": "number"],
                                  ["name": "Schlafzimmer", "type": "number"]]],
            "data": ["values": [hours as [Any], living as [Any], bed as [Any]]]
        ]
        let stat: GrafanaJSON = ["fields": [["name": "Wohnzimmer", "type": "number", "values": [21.4]]]]
        let gauge: GrafanaJSON = ["fields": [["name": "Luftfeuchte", "type": "number", "values": [58]]]]
        let dashboard: GrafanaJSON = [
            "title": "Raumklima · Beispiel",
            "schemaVersion": 41,
            "panels": [
                ["id": 1, "type": "timeseries", "title": "Temperaturverlauf",
                 "gridPos": ["x": 0, "y": 0, "w": 24, "h": 11],
                 "fieldConfig": ["defaults": ["unit": "celsius", "min": 18, "max": 24,
                                              "custom": ["lineWidth": 2, "fillOpacity": 14]]],
                 "snapshotData": [combined]],
                ["id": 2, "type": "stat", "title": "Temperatur aktuell",
                 "gridPos": ["x": 0, "y": 11, "w": 12, "h": 6],
                 "fieldConfig": ["defaults": ["unit": "celsius", "decimals": 1]],
                 "snapshotData": [stat]],
                ["id": 3, "type": "gauge", "title": "Luftfeuchte",
                 "gridPos": ["x": 12, "y": 11, "w": 12, "h": 6],
                 "fieldConfig": ["defaults": ["unit": "percent", "min": 0, "max": 100]],
                 "snapshotData": [gauge]]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: dashboard)
    }
}

private struct GrafanaOriginalView: View {
    let url: URL
    @State private var issue: String?
    @State private var isLoading = true
    @State private var retry = 0

    var body: some View {
        Group {
            if let issue {
                VStack(spacing: 10) {
                    Text("Grafana konnte nicht geladen werden").font(.headline)
                    Text(issue).font(.subheadline).foregroundStyle(GrafanaTheme.subdued).multilineTextAlignment(.center)
                    Button("Erneut laden") {
                        isLoading = true
                        retry += 1
                        self.issue = nil
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GrafanaWebView(url: url, error: $issue, isLoading: $isLoading)
                    .id(retry)
                    .overlay {
                        if isLoading {
                            ProgressView("Grafana wird geladen")
                                .padding(16)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
    }
}

#if os(iOS)
private typealias GrafanaWebRepresentable = UIViewRepresentable
#elseif os(macOS)
private typealias GrafanaWebRepresentable = NSViewRepresentable
#endif

private struct GrafanaWebView: GrafanaWebRepresentable {
    let url: URL
    @Binding var error: String?
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator { Coordinator(error: $error, isLoading: $isLoading) }

    #if os(iOS)
    func makeUIView(context: Context) -> WKWebView { webView(context.coordinator) }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    #elseif os(macOS)
    func makeNSView(context: Context) -> WKWebView { webView(context.coordinator) }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    #endif

    private func webView(_ delegate: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = delegate
        view.load(URLRequest(url: url))
        return view
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var error: String?
        @Binding var isLoading: Bool

        init(error: Binding<String?>, isLoading: Binding<Bool>) {
            _error = error
            _isLoading = isLoading
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            show(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            show(error)
        }

        private func show(_ error: any Error) {
            let error = error as NSError
            if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
            self.error = error.localizedDescription
        }
    }
}

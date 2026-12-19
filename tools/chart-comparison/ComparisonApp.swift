import SwiftUI
import WebKit

// This entry point replaces the production entry point only in the staged simulator build.
@main
struct ComparisonApp: App {
    var body: some Scene {
        WindowGroup {
            ComparisonView()
                .preferredColorScheme(.dark)
        }
    }
}

private struct ComparisonView: View {
    private let origin = URL(string: ProcessInfo.processInfo.environment["COMPARISON_ORIGIN"] ?? "http://localhost:31332")!
    private let stacked = ProcessInfo.processInfo.environment["COMPARISON_STACKED"] == "1"
    @State private var fixture: ComparisonFixture?
    @State private var nativeSize = CGSize.zero
    @State private var nativePlot = CGRect.zero
    @State private var webSize: WebMeasurement?
    @State private var issue: String?

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = stacked ? geometry.size.width : (geometry.size.width - 12) / 2
            let requestedWidth = ProcessInfo.processInfo.environment["COMPARISON_WIDTH"].flatMap(Double.init)
            let paneWidth = floor(min(availableWidth, requestedWidth.map { CGFloat($0) } ?? availableWidth))
            let arrangement = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            VStack(alignment: .leading, spacing: 12) {
                if let issue {
                    Text(issue).foregroundStyle(.red)
                }
                if let fixture {
                    arrangement {
                        VStack(spacing: 8) {
                            paneHeader("Panelion", width: nativeSize.width, height: nativeSize.height)
                            GrafanaViewerGrid(layout: fixture.dashboard.layout) { panel in
                                GrafanaPanelCard(panel: panel, frames: fixture.measurements.frames,
                                                 time: fixture.dashboard.time, loadData: nil, openOriginal: nil,
                                                 liveStatus: .loaded, timeZone: fixture.dashboard.timeZone,
                                                 allowsComparison: false, preparedTrend: fixture.trend)
                                    .onGeometryChange(for: CGSize.self) { $0.size } action: { nativeSize = $0 }
                            }
                            .frame(width: webSize?.panelWidth ?? max(1, paneWidth - 16))
                            .overlayPreferenceValue(GrafanaPlotBounds.self) { bounds in
                                GeometryReader { geometry in
                                    Color.clear.onGeometryChange(for: CGRect.self) { _ in
                                        bounds.map { geometry[$0] } ?? .zero
                                    } action: { nativePlot = $0 }
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        .frame(width: paneWidth, alignment: .top)
                        VStack(spacing: 8) {
                            paneHeader("Grafana OSS · WebView", width: webSize?.panelWidth ?? 0, height: webSize?.panelHeight ?? 0)
                            ComparisonWebView(url: fixture.webURL, gauge: fixture.gauge) { result in
                                switch result {
                                case .success(let size): webSize = size
                                case .failure(let error): recordError(error)
                                }
                            }
                            .frame(height: 760)
                            .offset(y: -(webSize?.panelTop ?? 0))
                            .frame(height: webSize?.panelHeight ?? 760, alignment: .top)
                            .clipped()
                        }
                        .frame(width: paneWidth, alignment: .top)
                    }
                    if let report {
                        Text("Panelhöhe iPad − Web: \(Int(report.panelHeightDifference.rounded()).formatted(.number.sign(strategy: .always())))")
                            .monospacedDigit()
                    }
                } else if issue == nil {
                    ProgressView("Test-Chart wird geladen")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(GrafanaTheme.canvas.ignoresSafeArea())
        .task {
            do { fixture = try await ComparisonFixture.load(from: origin) }
            catch { recordError(error) }
        }
        .onChange(of: report) { _, report in
            guard let report else { return }
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(report).write(to: .documentsDirectory.appending(path: "comparison.json"), options: .atomic)
            } catch {
                recordError(error)
            }
        }
    }

    private var report: ComparisonReport? {
        guard let webSize, let fixture, nativeSize.height > 0, fixture.gauge || nativePlot.height > 0,
              abs(nativeSize.width - webSize.panelWidth) < 1,
              abs(webSize.viewportScale - 1) < 0.01 else { return nil }
        return ComparisonReport(nativePanelWidth: nativeSize.width, nativePanelHeight: nativeSize.height,
                                nativePlotWidth: fixture.gauge ? nil : nativePlot.width,
                                nativePlotHeight: fixture.gauge ? nil : nativePlot.height,
                                nativePlotLeft: fixture.gauge ? nil : nativePlot.minX,
                                nativePlotTop: fixture.gauge ? nil : nativePlot.minY,
                                web: webSize, sampleCount: fixture.measurements.frames.reduce(0) { $0 + $1.rowCount },
                                panelHeightDifference: nativeSize.height - webSize.panelHeight)
    }

    private func paneHeader(_ title: String, width: CGFloat, height: CGFloat) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            if width > 0, height > 0 {
                Text("\(Int(width.rounded())) × \(Int(height.rounded()))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 26)
    }

    private func recordError(_ error: Error) {
        issue = error.localizedDescription
        try? error.localizedDescription.write(to: .documentsDirectory.appending(path: "comparison-error.txt"),
                                             atomically: true, encoding: .utf8)
    }
}

private struct ComparisonFixture {
    let dashboard: GrafanaDashboard
    let measurements: GrafanaLiveMeasurements
    let webURL: URL
    let gauge: Bool
    let trend: GrafanaTrendData?

    static func load(from origin: URL) async throws -> Self {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (dashboardData, response) = try await session.data(from: origin.appending(path: "api/dashboards/uid/chart-comparison"))
        try validate(response)
        let dashboard = try GrafanaConverter.dashboard(from: dashboardData)
        guard case let .grid(entries) = dashboard.layout, entries.count == 1,
              let panel = entries.first?.panel, let time = dashboard.time, let dates = time.dates,
              !panel.liveQuery.targets.isEmpty, !panel.liveQuery.hasTransformations else {
            throw ComparisonError.fixture
        }
        let from = String(Int64(dates.lowerBound.timeIntervalSince1970 * 1000))
        let to = String(Int64(dates.upperBound.timeIntervalSince1970 * 1000))
        let targets = panel.liveQuery.targets.map { target in
            target.merging(["intervalMs": 60_000, "maxDataPoints": 1_000]) { _, fixture in fixture }
        }
        let body: GrafanaJSON = ["from": from, "to": to, "queries": targets]
        var request = URLRequest(url: origin.appending(path: "api/ds/query"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (queryData, queryResponse) = try await session.data(for: request)
        try validate(queryResponse)
        let measurements = try GrafanaLiveMeasurements.decode(queryData)
        let isTimeSeries = panel.type == "timeseries" || panel.type == "graph"
        guard !measurements.incomplete, measurements.frames.contains(where: {
            $0.rowCount >= (isTimeSeries ? 2 : 1)
                && (!isTimeSeries || $0.fields.contains(where: { $0.type == "time" }))
        }) else { throw ComparisonError.fixture }
        let route = origin.appending(path: "d/chart-comparison/chartvergleich")
        let webURL = route.appending(queryItems: [
            URLQueryItem(name: "kiosk", value: nil),
            URLQueryItem(name: "from", value: from),
            URLQueryItem(name: "to", value: to),
            URLQueryItem(name: "timezone", value: dashboard.timeZone ?? "utc"),
            URLQueryItem(name: "theme", value: "dark")
        ])
        let snapshot = GrafanaViewerPanelSnapshot(dates: dates, fetchedAt: .now, measurements: measurements)
        let key = GrafanaViewerPanelKey(dashboardUID: dashboard.uid ?? "", panel: panel, period: .dashboard,
                                       range: time, timeZone: dashboard.timeZone)
        let trend = await GrafanaViewerTrendPreparation().trend(for: snapshot, panel: panel, key: key,
                                                               timeZone: dashboard.timeZone)
        return Self(dashboard: dashboard, measurements: measurements, webURL: webURL, gauge: panel.type != "timeseries" && panel.type != "graph",
                    trend: trend?.model)
    }

    private static func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode) else {
            throw ComparisonError.response((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }
}

private struct WebMeasurement: Codable, Equatable {
    let panelWidth: CGFloat
    let panelHeight: CGFloat
    let panelTop: CGFloat
    let plotWidth: CGFloat?
    let plotHeight: CGFloat?
    let plotLeft: CGFloat?
    let plotTop: CGFloat?
    let viewportScale: CGFloat
}

private struct ComparisonReport: Codable, Equatable {
    let nativePanelWidth: CGFloat
    let nativePanelHeight: CGFloat
    let nativePlotWidth: CGFloat?
    let nativePlotHeight: CGFloat?
    let nativePlotLeft: CGFloat?
    let nativePlotTop: CGFloat?
    let web: WebMeasurement
    let sampleCount: Int
    let panelHeightDifference: CGFloat
}

private enum ComparisonError: LocalizedError {
    case fixture, response(Int), webPanel

    var errorDescription: String? {
        switch self {
        case .fixture: "Die Testdaten enthalten kein einzelnes Panel mit Zeitreihendaten."
        case .response(let status): "Lokales Grafana antwortet mit HTTP \(status)."
        case .webPanel: "Die WebView konnte das gerenderte Grafana-Panel nicht messen."
        }
    }
}

private struct ComparisonWebView: UIViewRepresentable {
    let url: URL
    let gauge: Bool
    let measured: (Result<WebMeasurement, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(gauge: gauge, measured: measured) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.scrollView.bounces = false
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let gauge: Bool
        let measured: (Result<WebMeasurement, Error>) -> Void

        init(gauge: Bool, measured: @escaping (Result<WebMeasurement, Error>) -> Void) {
            self.gauge = gauge
            self.measured = measured
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                if gauge { try? await Task.sleep(for: .seconds(2)) }
                for _ in 0..<80 {
                    do {
                        let result = try await webView.evaluateJavaScript("""
                        (() => {
                          const gauge = \(gauge);
                          const visualization = document.querySelector(gauge ? '.react-grid-item' : '.u-over');
                          const panel = visualization?.closest('.react-grid-item');
                          if (!panel || document.fonts.status !== 'loaded') return null;
                          const box = panel.getBoundingClientRect();
                          const area = visualization.getBoundingClientRect();
                          if (!box.height || !area.height) return null;
                          return JSON.stringify({
                            panelWidth: box.width, panelHeight: box.height, panelTop: box.top,
                            plotWidth: gauge ? null : area.width, plotHeight: gauge ? null : area.height,
                            plotLeft: gauge ? null : area.left - box.left, plotTop: gauge ? null : area.top - box.top,
                            viewportScale: window.visualViewport.scale
                          });
                        })()
                        """)
                        if let json = result as? String {
                            measured(.success(try JSONDecoder().decode(WebMeasurement.self, from: Data(json.utf8))))
                            return
                        }
                    } catch {
                        measured(.failure(error))
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                measured(.failure(ComparisonError.webPanel))
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            measured(.failure(error))
        }
    }
}

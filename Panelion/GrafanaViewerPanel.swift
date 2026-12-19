import SwiftUI

enum GrafanaViewerZoom: Int, CaseIterable {
    case percent60 = 60
    case percent65 = 65
    case percent70 = 70
    case percent75 = 75
    case percent80 = 80
    case percent85 = 85
    case percent90 = 90
    case percent95 = 95
    case percent100 = 100

    var scale: CGFloat { CGFloat(rawValue) / 100 }
    var title: String { Double(scale).formatted(.percent) }
}

struct GrafanaViewerGrid<Card: View>: View {
    let layout: GrafanaLayout
    var zoom = GrafanaViewerZoom.percent100
    var rowExpansion: Binding<[String: Bool]>? = nil
    var navigation: GrafanaLayoutNavigation? = nil
    let card: (GrafanaPanel) -> Card

    var body: some View {
        GrafanaLayoutView(layout: layout, usesDashboardGrid: true, dashboardScale: zoom.scale,
                          rowExpansion: rowExpansion, navigation: navigation, card: card)
            .onGeometryChange(for: Bool.self) { geometry in
                geometry.frame(in: .scrollView(axis: .vertical)).minY >= 0
            } action: { atStart in
                if atStart { navigation?.record(nil) }
            }
    }
}

final class GrafanaViewerSession {
    let id = UUID()
    let api: GrafanaLiveAPI
    let limiter = GrafanaPanelLimiter()

    init(server: URL) { api = GrafanaLiveAPI(baseURL: server) }

    deinit { api.close() }
}

struct GrafanaViewerRequest {
    let startedAt = Date()
    let id = UUID()
    let session: GrafanaViewerSession
}

struct GrafanaViewerPanel: View {
    let panel: GrafanaPanel
    let range: GrafanaTimeRange
    let timeZone: String?
    let cache: GrafanaViewerCache
    let request: GrafanaViewerRequest?
    let connecting: Bool
    let widgetGraph: GrafanaWidgetGraph?
    let toggleWidgetStar: (() -> Void)?
    let monitor: GrafanaViewerRefreshMonitor
    let interval: Int?
    let reconnect: () -> Void
    private let key: GrafanaViewerPanelKey
    @Environment(\.scenePhase) private var scenePhase
    @State private var visibility = Visibility.hidden
    @State private var instance = UUID()
    @State private var retryAt: Date?
    @State private var stale = false
    @State private var displayed: Displayed?
    private var showsFullScreen: Bool { monitor.fullScreen == instance }

    private var fullScreenPresentation: Binding<Bool> {
        Binding {
            showsFullScreen
        } set: { open in
            if open { monitor.fullScreen = instance }
            else if showsFullScreen { monitor.fullScreen = nil }
        }
    }

    init(dashboardUID: String, panel: GrafanaPanel, period: GrafanaViewerPeriod, range: GrafanaTimeRange,
         timeZone: String?, cache: GrafanaViewerCache, request: GrafanaViewerRequest?, connecting: Bool,
         widgetGraph: GrafanaWidgetGraph?, toggleWidgetStar: (() -> Void)?,
         monitor: GrafanaViewerRefreshMonitor, interval: Int?, reconnect: @escaping () -> Void) {
        self.monitor = monitor
        self.interval = interval
        self.reconnect = reconnect
        self.panel = panel
        self.range = range
        self.timeZone = timeZone
        self.cache = cache
        self.request = request
        self.connecting = connecting
        self.widgetGraph = widgetGraph
        self.toggleWidgetStar = toggleWidgetStar
        key = GrafanaViewerPanelKey(dashboardUID: dashboardUID, panel: panel, period: period, range: range, timeZone: timeZone)
    }

    private enum Visibility { case hidden, nearby, visible }

    private struct RefreshKey: Equatable {
        let panel: GrafanaViewerPanelKey
        let requestID: UUID?
        let visibility: Visibility
        let interval: Int?
        let retryAt: Date?
    }

    private struct Displayed: Equatable {
        let key: GrafanaViewerPanelKey
        let snapshot: GrafanaViewerPanelSnapshot?
        var trend: GrafanaViewerPreparedTrend? = nil
        var error: String? = nil
        var isFromCache = false
        var needsLogin = false

        var warning: Bool { error != nil || snapshot?.measurements.incomplete == true }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.key == rhs.key && lhs.snapshot?.id == rhs.snapshot?.id && lhs.trend?.id == rhs.trend?.id
                && lhs.error == rhs.error && lhs.isFromCache == rhs.isFromCache && lhs.needsLogin == rhs.needsLogin
        }

        var status: GrafanaLivePanelStatus {
            if let snapshot { return snapshot.measurements.incomplete ? .partial : .loaded }
            if let error { return .failed(error) }
            return .loading
        }
    }

    private func retryPanel() {
        if request == nil || displayed?.needsLogin == true { reconnect() }
        else { retryAt = .now }
    }

    private func card(_ current: Displayed?, fullScreen: Bool) -> some View {
        let snapshot = current?.snapshot
        let status: GrafanaLivePanelStatus = if let current, snapshot == nil, current.error == nil,
                                               request == nil, !connecting {
            .failed("Kein gespeicherter Datenstand für diesen Zeitraum")
        } else {
            current?.status ?? .loading
        }
        let canRetry = panel.isSupported && !panel.isText && !connecting
            && (current?.warning == true || stale || request == nil)
        return GrafanaPanelCard(
            panel: panel,
            frames: snapshot?.measurements.frames ?? [],
            time: snapshot.map { GrafanaLiveTime.displayRange($0.dates) },
            loadData: nil, openOriginal: nil,
            liveStatus: status, timeZone: timeZone, dashboardRange: range,
            allowsComparison: false,
            dataRevision: current?.trend?.id ?? snapshot?.id,
            cachedAt: current?.isFromCache == true || stale ? snapshot?.fetchedAt : nil,
            cacheIssue: current?.error,
            preparedTrend: current?.trend?.model,
            widgetStarred: widgetGraph != nil,
            toggleWidgetStar: toggleWidgetStar,
            openFullScreen: fullScreen ? nil : { monitor.fullScreen = instance },
            retry: canRetry ? retryPanel : nil
        )
    }

    var body: some View {
        let current = displayed?.key == key ? displayed : nil
        let snapshot = current?.snapshot
        let active = scenePhase == .active && panel.isSupported && !panel.isText
        let visible = active && monitor.fullScreen == nil && !showsFullScreen ? visibility : .hidden
        let isReporting = visible == .visible || (active && showsFullScreen)
        let report = isReporting ? GrafanaViewerRefreshMonitor.Report(
            fetchedAt: snapshot?.measurements.incomplete == false ? snapshot?.fetchedAt : nil,
            warning: stale || current?.warning == true || (request == nil && !connecting), cached: current?.isFromCache == true
        ) : nil
        card(current, fullScreen: false)
            .onGeometryChange(for: Visibility.self) { geometry in
                guard let viewport = geometry.bounds(of: .scrollView(axis: .vertical)) else { return .hidden }
                let bounds = CGRect(origin: .zero, size: geometry.size)
                if viewport.intersects(bounds) { return .visible }
                return viewport.insetBy(dx: 0, dy: -viewport.height * 0.5).intersects(bounds) ? .nearby : .hidden
            } action: { visibility = $0 }
            .onChange(of: report, initial: true) { _, value in monitor.visible[instance] = value }
            .onDisappear { monitor.visible[instance] = nil }
            .fullScreenCover(isPresented: fullScreenPresentation) {
                VStack(spacing: 4) {
                    HStack {
                        if let dates = snapshot?.dates {
                            let style = Date.FormatStyle(date: .abbreviated, time: .shortened,
                                                         timeZone: GrafanaLiveTime.timeZone(timeZone))
                            Text(dates.lowerBound.formatted(style) + " – " + dates.upperBound.formatted(style))
                                .font(.subheadline)
                                .foregroundStyle(GrafanaTheme.subdued)
                        }
                        Spacer()
                        Button("Fertig") { monitor.fullScreen = nil }
                            .keyboardShortcut(.cancelAction)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("grafana-fullscreen-close")
                    }
                    .padding(.horizontal, 12)
                    card(current, fullScreen: true)
                }
                .padding(8)
                .background(GrafanaTheme.canvas.ignoresSafeArea())
                .preferredColorScheme(.dark)
                .onDisappear {
                    if showsFullScreen { monitor.fullScreen = nil }
                }
                .task(id: refreshKey(active ? .visible : .hidden)) {
                    if active { await update(.visible) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("grafana-viewer-panel-\(panel.id ?? 0)")
            .task(id: refreshKey(visible)) { await update(visible) }
            .task(id: isReporting ? expiry(snapshot) : nil) {
                stale = false
                guard isReporting, let date = expiry(snapshot) else { return }
                do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) } catch { return }
                stale = true
            }
            .task(id: widgetGraph == nil ? nil : snapshot?.id) {
                if let widgetGraph, let snapshot {
                    await GrafanaViewerWidget.publish(snapshot, graph: widgetGraph, panel: panel, trend: current?.trend?.model)
                }
            }
    }

    private func expiry(_ snapshot: GrafanaViewerPanelSnapshot?) -> Date? {
        guard let interval, let snapshot else { return nil }
        return snapshot.fetchedAt.addingTimeInterval(Double(interval * 2))
    }

    private func refreshKey(_ visibility: Visibility) -> RefreshKey {
        RefreshKey(panel: key, requestID: request?.id, visibility: visibility, interval: interval, retryAt: retryAt)
    }

    private func update(_ visibility: Visibility) async {
        guard visibility != .hidden else {
            // A large grid can keep all its cards alive even far outside the viewport.
            guard self.visibility == .hidden, displayed != nil, !showsFullScreen else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if self.visibility == .hidden && !showsFullScreen { displayed = nil }
            return
        }
        let current = displayed?.key == key ? displayed : nil
        guard visibility == .visible, let request else {
            if current == nil || (visibility == .visible && current?.isFromCache == false) {
                await load(current, at: nil)
            }
            return
        }

        // Do not start a network operation for every card passed during a fast scroll.
        if current == nil { await load(nil, at: nil) }
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        let schedule = GrafanaViewerSchedule(start: request.startedAt, seconds: interval)
        while !Task.isCancelled {
            let cycle = schedule.cycle(at: .now)
            let date = max(cycle, retryAt ?? cycle)
            let previous = displayed?.key == key ? displayed : nil
            await load(previous, at: date)
            guard !Task.isCancelled, let next = schedule.next(after: .now) else { return }
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) } catch { return }
            if displayed?.needsLogin == true {
                reconnect()
                return
            }
        }
    }

    private func publish(_ next: Displayed) {
        guard !Task.isCancelled, displayed != next else { return }
        displayed = next
    }

    private func load(_ current: Displayed?, at date: Date?) async {
        guard panel.isSupported, !panel.isText else { return }
        let previous: GrafanaViewerPanelSnapshot?
        if let current {
            previous = current.snapshot
        } else {
            previous = await cache.panel(for: key, panelID: panel.id)
        }
        let previousTrend: GrafanaViewerPreparedTrend?
        if let prepared = current?.trend {
            previousTrend = prepared
        } else if let previous, !Task.isCancelled {
            previousTrend = await cache.trendPreparation.trend(for: previous, panel: panel, key: key, timeZone: timeZone)
        } else {
            previousTrend = nil
        }
        guard !Task.isCancelled else { return }

        if let date, let previous, previous.fetchedAt >= date,
           !previous.measurements.incomplete {
            publish(Displayed(key: key, snapshot: previous, trend: previousTrend))
            return
        }
        if let current, current.snapshot != nil, date != nil {
            // Keep the visible panel steady until the refresh produces an outcome.
            publish(Displayed(key: key, snapshot: previous, trend: previousTrend,
                              error: current.error, isFromCache: current.isFromCache))
        } else {
            publish(Displayed(key: key, snapshot: previous, trend: previousTrend, isFromCache: previous != nil))
        }
        guard let request, let date else { return }

        do {
            let dates = try GrafanaLiveTime.range(range, panel: panel.liveQuery, now: date, zone: timeZone)
            let measurements = try await GrafanaRenderSignposts.measureWait("Fetch panel data", panelID: panel.id) {
                try await request.session.limiter.run {
                    try await request.session.api.measurements(for: panel.liveQuery, in: dates)
                }
            }
            try Task.checkCancellation()
            if measurements.incomplete, let previous, !previous.measurements.incomplete {
                publish(Displayed(key: key, snapshot: previous, trend: previousTrend,
                                  error: "Ein Teil der Abfragen konnte nicht aktualisiert werden.", isFromCache: true))
                return
            }

            let fresh = GrafanaViewerPanelSnapshot(dates: dates, fetchedAt: .now, measurements: measurements)
            let trend = await cache.trendPreparation.trend(for: fresh, panel: panel, key: key, timeZone: timeZone)
            try Task.checkCancellation()
            publish(Displayed(key: key, snapshot: fresh, trend: trend))
            do {
                try await cache.storePanel(fresh, for: key, panelID: panel.id)
            } catch where !Task.isCancelled {
                publish(Displayed(key: key, snapshot: fresh, trend: trend, error: "Der Datenstand konnte nicht gespeichert werden."))
            }
        } catch {
            guard !Task.isCancelled else { return }
            switch error {
            case GrafanaLiveError.unauthorized, GrafanaLiveError.forbidden:
                try? await cache.removePanel(for: key)
                guard !Task.isCancelled else { return }
                if let widgetGraph { GrafanaViewerWidget.removeSnapshot(for: widgetGraph) }
                let unauthorized = if case GrafanaLiveError.unauthorized = error { true } else { false }
                publish(Displayed(key: key, snapshot: nil, error: error.localizedDescription, needsLogin: unauthorized))
            default:
                publish(Displayed(key: key, snapshot: previous, trend: previousTrend, error: grafanaViewerErrorMessage(error),
                                  isFromCache: previous != nil))
            }
        }
    }
}

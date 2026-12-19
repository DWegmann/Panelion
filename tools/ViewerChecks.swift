import Foundation

@main
enum ViewerChecks {
    static func main() async throws {
        let catalog = [GrafanaDashboardLink(uid: "a", title: "A", folderTitle: nil),
                       GrafanaDashboardLink(uid: "b", title: "B", folderTitle: nil)]
        precondition(GrafanaOrigin.defaultServer.isEmpty && GrafanaOrigin.defaultDashboardUID == nil)
        precondition(GrafanaOrigin.initialDashboard(in: nil) == nil)
        precondition(GrafanaOrigin.initialDashboard(in: []) == nil)
        precondition(GrafanaOrigin.initialDashboard(in: catalog) == "a")
        precondition(GrafanaOrigin.initialDashboard(in: catalog, preferred: "b") == "b")
        precondition(GrafanaOrigin.initialDashboard(in: catalog, preferred: "missing") == "a")

        let classic = try GrafanaConverter.dashboard(from: Data(#"""
        {"refresh":"30s","panels":[
          {"type":"row","title":"Klima","id":45,"collapsed":true,"panels":[
            {"type":"timeseries","title":"Küche","id":8,"gridPos":{"y":9}},
            {"type":"gauge","title":"Küche","id":4,"gridPos":{"y":1},"timeFrom":"1h"}
          ]}
        ]}
        """#.utf8))
        let panels = GrafanaPanelDestination.index(classic.layout)
        precondition(panels.count == 2 && panels[0].id != panels[1].id)
        precondition(panels[0].matches(" #4 ") && panels[0].matches("GAUGE"))
        precondition(panels.allSatisfy { $0.matches("kuche") && $0.matches("klima") && $0.rows == ["/row-45"] })
        precondition(!panels[1].matches("Solar"))
        guard case .groups(let groups, _) = classic.layout, case .grid(let entries) = groups[0].layout else {
            preconditionFailure("Zeile fehlt")
        }

        let tabs = try GrafanaConverter.dashboard(from: Data(#"""
        {"spec":{"timeSettings":{"timezone":"Europe/Berlin","autoRefresh":"5m"},"elements":{"temp":{"spec":{"title":"Balkon"}}},
          "layout":{"kind":"TabsLayout","spec":{"tabs":[
            {"spec":{"title":"Leer","layout":{"kind":"GridLayout"}}},
            {"spec":{"title":"Garten","layout":{"kind":"RowsLayout","spec":{"rows":[
              {"spec":{"title":"Außen","collapse":true,"layout":{"kind":"GridLayout","spec":{"items":[
                {"spec":{"element":{"name":"temp"}}},{"spec":{"element":{"name":"temp"}}}
              ]}}}}
            ]}}}}
          ]}}}}
        """#.utf8))
        let destinations = GrafanaPanelDestination.index(tabs.layout)
        precondition(destinations.count == 2 && destinations[0].id != destinations[1].id)
        precondition(destinations.allSatisfy {
            $0.tabs == ["": 1] && $0.rows == ["/group-1/group-0"] && $0.matches("Garten") && $0.matches("Balkon")
        })
        precondition(tabs.timeZone == "Europe/Berlin")

        let formatter = ISO8601DateFormatter()
        func range(_ period: GrafanaViewerPeriod, _ now: String, override: Bool = false) throws -> ClosedRange<Date> {
            let query = entries[override ? 1 : 0].panel.liveQuery
            return try GrafanaLiveTime.range(period.range(defaultTime: nil), panel: query,
                                             now: formatter.date(from: now)!, zone: tabs.timeZone)
        }
        let spring = "2026-03-30T12:00:00Z"
        for (period, seconds) in [(GrafanaViewerPeriod.quarterHour, 900), (.hour, 3600), (.sixHours, 21600)] {
            let dates = try range(period, spring)
            precondition(dates.upperBound.timeIntervalSince(dates.lowerBound) == Double(seconds))
        }
        let yesterday = try range(.yesterday, spring, override: true)
        let autumn = try range(.yesterday, "2026-10-26T12:00:00Z")
        precondition(yesterday.upperBound.timeIntervalSince(yesterday.lowerBound) == 23 * 3600)
        precondition(autumn.upperBound.timeIntervalSince(autumn.lowerBound) == 25 * 3600)
        let today = try range(.today, spring, override: true)
        precondition(today.lowerBound == yesterday.upperBound && today.upperBound == formatter.date(from: spring))
        let relative = try range(.day, spring, override: true)
        precondition(relative.upperBound.timeIntervalSince(relative.lowerBound) == 3600)
        for period in GrafanaViewerPeriod.allCases {
            let decoded = try JSONDecoder().decode(GrafanaViewerPeriod.self, from: JSONEncoder().encode(period))
            precondition(decoded == period)
        }
        let option = GrafanaViewerRefreshOption.dashboard
        precondition(option.seconds(classic.refreshInterval) == 30)
        precondition(option.seconds(tabs.refreshInterval) == 300)
        precondition(option.seconds("5s") == 30 && option.seconds("1h") == 3600)
        for value in [nil, "", "off", "0s", "-30s", "now-5m", "5ms", "30"] {
            precondition(option.seconds(value) == nil)
        }
        precondition(GrafanaViewerRefreshOption.off.seconds("30s") == nil)
        precondition(GrafanaViewerRefreshOption.minutes30.seconds(nil) == 1800)
        let start = Date(timeIntervalSince1970: 12345)
        let schedule = GrafanaViewerSchedule(start: start, seconds: 30)
        precondition(schedule.cycle(at: start.addingTimeInterval(29)) == start)
        precondition(schedule.cycle(at: start.addingTimeInterval(30)) == start.addingTimeInterval(30))
        precondition(schedule.next(after: start.addingTimeInterval(94)) == start.addingTimeInterval(120))
        precondition(GrafanaViewerSchedule(start: start, seconds: nil).next(after: start) == nil)
        try await checkLimiter()
        print("OK – Suche, Zeiträume, Aktualisierungsintervalle und parallele Abrufe")
    }

    private actor Counter {
        var running = 0
        var peak = 0
        func start() { running += 1; peak = max(peak, running) }
        func end() { running -= 1 }
    }

    private static func checkLimiter() async throws {
        let limiter = GrafanaPanelLimiter()
        let counter = Counter()
        let jobs = (0..<24).map { _ in
            Task {
                try await limiter.run {
                    await counter.start()
                    try? await Task.sleep(for: .milliseconds(30))
                    await counter.end()
                }
            }
        }
        for job in jobs.suffix(4) { job.cancel() }
        for job in jobs { _ = try? await job.value }
        let peak = await counter.peak
        let running = await counter.running
        precondition(peak == 4 && running == 0)
        let result = try await limiter.run { 42 }
        precondition(result == 42)
    }
}

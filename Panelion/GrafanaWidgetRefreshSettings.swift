import SwiftUI
import UniformTypeIdentifiers

struct GrafanaWidgetRefreshSettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(GrafanaWidgetRefresh.activityKey) private var activity = Data()
    @State private var refreshing = false
    @State private var copied = false

    var body: some View {
        let report = (try? JSONDecoder().decode(GrafanaWidgetRefreshActivity.self, from: activity))
            ?? GrafanaWidgetRefreshActivity()
        NavigationStack {
            Form {
                Section {
                    stamp("Frühester Start", date: report.earliestStart)
                    stamp("Letzter iPadOS-Start", date: report.lastSystemStart)
                    stamp("Letzter erfolgreicher Abruf", date: report.lastSuccess)
                    if let message = report.schedulingIssue { Text(message).foregroundStyle(.secondary) }
                    if let result = report.result { Text(result).foregroundStyle(.secondary) }
                    Button("Widgets jetzt aktualisieren") { refreshing = true }
                        .disabled(refreshing)
                        .accessibilityIdentifier("grafana-widget-refresh-now")
                } footer: {
                    Text("Widgets verwenden deine Grafana-Anmeldung. Wenn die Sitzung abläuft, erneuert Panelion sie beim nächsten Öffnen.")
                }
                Section("Diagnoseprotokoll") {
                    Button(copied ? "Protokoll kopiert" : "Protokoll kopieren", systemImage: copied ? "checkmark" : "document.on.document") {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: export(report)]], options: [.localOnly: true])
                        copied = true
                    }
                    .accessibilityIdentifier("grafana-widget-copy-diagnostics")
                    ForEach(Array((report.events ?? []).suffix(12).reversed())) { event in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(event.date, format: .dateTime.day().month().hour().minute().second())
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(event.message).font(.footnote)
                        }
                    }
                }
            }
            .navigationTitle("Widget-Aktualisierung")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fertig") { dismiss() } } }
        }
        .task { GrafanaWidgetRefresh.updateSchedule(.settingsOpened) }
        .task(id: refreshing) {
            guard refreshing else { return }
            defer { refreshing = false }
            _ = await GrafanaWidgetRefresh.refresh()
        }
    }

    private func stamp(_ title: String, date: Date?) -> some View {
        LabeledContent(title) {
            Text(date?.formatted(.dateTime.day().month().hour().minute()) ?? "–")
        }
    }

    private func export(_ report: GrafanaWidgetRefreshActivity) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let header = [
            "Widget-Diagnose · Version \(version) · iPadOS \(UIDevice.current.systemVersion)",
            "Kopiert \(Date.now.formatted(.iso8601))",
            "Frühester Start \(report.earliestStart?.formatted(.iso8601) ?? "–")",
            "Letzter iPadOS-Start \(report.lastSystemStart?.formatted(.iso8601) ?? "–")",
            "Letzter erfolgreicher Abruf \(report.lastSuccess?.formatted(.iso8601) ?? "–")"
        ]
        let timeline = GrafanaWidgetSize.allCases.flatMap { size -> [String] in
            do {
                guard let entry = try GrafanaWidgetStore.timelineDiagnostic(for: size) else { return [] }
                let snapshot = entry.snapshotDate?.formatted(.iso8601) ?? "–"
                var lines = ["\(entry.date.formatted(.iso8601)) [WidgetKit \(size.rawValue)] \(entry.result). Datenstand \(snapshot)."]
                if let issue = try GrafanaWidgetStore.timelineIssue(for: size), issue.date != entry.date {
                    lines.append("\(issue.date.formatted(.iso8601)) [WidgetKit \(size.rawValue)] Letzte Störung: \(issue.result).")
                }
                return lines
            } catch {
                return ["[WidgetKit \(size.rawValue)] Diagnose konnte nicht gelesen werden: \(GrafanaWidgetRefresh.diagnosticError(error))."]
            }
        }
        let events = (report.events ?? []).map { "\($0.date.formatted(.iso8601)) \($0.message)" }
        let readings = timeline.isEmpty ? ["Keine Timeline-Lesevorgänge protokolliert."] : timeline
        return (header + ["", "WidgetKit-Timelines"] + readings + ["", "App-Verlauf"] + events).joined(separator: "\n")
    }
}

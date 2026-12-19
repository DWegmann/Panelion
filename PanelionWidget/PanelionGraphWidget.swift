import AppIntents
import os
import SwiftUI
import WidgetKit

struct GrafanaWidgetEntry: TimelineEntry {
    let date: Date
    let graph: GrafanaWidgetGraph?
    var snapshotDate: Date? = nil
    var image: UIImage? = nil
    var preview = false
    var retry = false
}

struct GrafanaWidgetProvider: AppIntentTimelineProvider {
    private static let log = Logger(subsystem: "eu.dwegmann.Kurvenlabor", category: "WidgetTimeline")

    func placeholder(in context: Context) -> GrafanaWidgetEntry {
        GrafanaWidgetEntry(date: .now, graph: nil, preview: true)
    }

    func snapshot(for configuration: GrafanaWidgetConfiguration, in context: Context) async -> GrafanaWidgetEntry {
        let (entry, _) = entry(for: configuration, size: size(for: context.family))
        return context.isPreview && entry.graph == nil ? placeholder(in: context) : entry
    }

    func timeline(for configuration: GrafanaWidgetConfiguration, in context: Context) async -> Timeline<GrafanaWidgetEntry> {
        let size = size(for: context.family)
        let (entry, result) = entry(for: configuration, size: size)
        if !context.isPreview {
            let diagnostic = GrafanaWidgetTimelineDiagnostic(date: entry.date, snapshotDate: entry.snapshotDate, result: result)
            Self.log.notice("Timeline gelesen, Größe \(size.rawValue, privacy: .public): \(result, privacy: .public)")
            do {
                try GrafanaWidgetStore.saveTimelineDiagnostic(diagnostic, for: size)
                if entry.retry {
                    try GrafanaWidgetStore.saveTimelineIssue(diagnostic, for: size)
                }
            } catch {
                Self.log.error("Timeline-Diagnose konnte nicht gespeichert werden")
            }
        }
        let policy: TimelineReloadPolicy = entry.retry ? .after(entry.date.addingTimeInterval(15 * 60)) : .never
        return Timeline(entries: [entry], policy: policy)
    }

    private func size(for family: WidgetFamily) -> GrafanaWidgetSize {
        switch family {
        case .systemSmall: .small
        case .systemLarge: .large
        case .systemExtraLarge: .extraLarge
        default: .medium
        }
    }

    private func entry(for configuration: GrafanaWidgetConfiguration, size: GrafanaWidgetSize) -> (GrafanaWidgetEntry, String) {
        let graphs: [GrafanaWidgetGraph]
        do {
            graphs = try GrafanaWidgetStore.catalog()?.graphs ?? []
        } catch {
            return (GrafanaWidgetEntry(date: .now, graph: nil, retry: true), "Widget-Katalog konnte nicht gelesen werden" + errorCode(error))
        }
        let graph = configuration.selectedGraph(in: graphs)
        guard let graph else {
            let reason = graphs.isEmpty ? "Katalog leer" : "Kein gültiges Panel ausgewählt"
            return (GrafanaWidgetEntry(date: .now, graph: nil), reason)
        }
        var issue: String?
        var snapshot: GrafanaWidgetSnapshot?
        do {
            snapshot = try GrafanaWidgetStore.snapshot(for: graph.id, size: size)
        } catch {
            issue = "Vorschau konnte nicht gelesen werden" + errorCode(error)
        }
        var fallback = false
        if snapshot == nil, size != .medium {
            do {
                snapshot = try GrafanaWidgetStore.snapshot(for: graph.id)
                fallback = snapshot != nil
            } catch {
                issue = "Mittlere Ersatzvorschau konnte nicht gelesen werden" + errorCode(error)
            }
        }
        guard let snapshot else {
            return (GrafanaWidgetEntry(date: .now, graph: graph, retry: true), issue ?? "Keine Vorschau gespeichert")
        }
        let image = snapshot.displayImage.flatMap { image in
            image.cgImage.map(GrafanaWidgetSnapshot.hasVisibleContent) == true ? image : nil
        }
        let result = if image != nil {
            fallback ? "Mittlere Ersatzvorschau mit Bild gelesen" : "Vorschau mit Bild gelesen"
        } else {
            snapshot.image == nil ? "Vorschau ohne Messwerte gelesen" : "Vorschaubild ist leer oder konnte nicht dekodiert werden"
        }
        return (GrafanaWidgetEntry(date: .now, graph: graph, snapshotDate: snapshot.fetchedAt,
                                   image: image, retry: image == nil && snapshot.image != nil), result)
    }

    private func errorCode(_ error: Error) -> String {
        guard let status = (error as? GrafanaWidgetStore.Failure)?.status else { return "" }
        return " (Schlüsselbund \(status))"
    }
}

private struct GrafanaWidgetView: View {
    let entry: GrafanaWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redactionReasons

    var body: some View {
        Group {
            if redactionReasons.contains(.privacy) {
                Label("Zum Anzeigen entsperren", systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .unredacted()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content.privacySensitive()
            }
        }
        .foregroundStyle(.white)
        .containerBackground(Color(red: 0.094, green: 0.106, blue: 0.122), for: .widget)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.graph?.title ?? "Panelion-Graph")
                .font((family == .systemSmall ? Font.caption : .subheadline).weight(.semibold))
                .lineLimit(1)
            if let image = entry.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Diagramm")
                    .privacySensitive()
            } else if entry.preview {
                Image(systemName: "chart.xyaxis.line")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.green)
                    .padding(22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            } else {
                Text(entry.retry ? "Vorschau gerade nicht verfügbar." :
                        entry.graph == nil ? "Graph in der App markieren und im Widget auswählen." : "Keine Messwerte im geladenen Zeitraum.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            if let snapshotDate = entry.snapshotDate, !entry.retry {
                Text("Stand \(snapshotDate.formatted(.dateTime.day().month(.twoDigits).hour().minute()))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

@main
struct PanelionGraphWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: GrafanaWidgetStore.kind, intent: GrafanaWidgetConfiguration.self,
                               provider: GrafanaWidgetProvider()) { entry in
            GrafanaWidgetView(entry: entry)
        }
        .configurationDisplayName("Panelion-Graph")
        .description("Zeigt einen markierten Graphen aus Panelion.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

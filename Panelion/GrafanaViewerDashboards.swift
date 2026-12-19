import SwiftUI

struct GrafanaViewerDashboardPreferences: Codable {
    var selectedUID: String?
    private(set) var favoriteUIDs: [String] = []
    private var refreshOptions: [String: GrafanaViewerRefreshOption]?
    private var periods: [String: GrafanaViewerPeriod]?
    private var widgetGraphs: [GrafanaWidgetGraph]?
    private var expandedRows: [String: [String: Bool]]?

    var starredGraphs: [GrafanaWidgetGraph] { widgetGraphs ?? [] }

    static func load(key: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let preferences = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return preferences
    }

    func save(key: String) {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    mutating func toggleFavorite(_ uid: String) {
        if let index = favoriteUIDs.firstIndex(of: uid) {
            favoriteUIDs.remove(at: index)
        } else {
            favoriteUIDs.append(uid)
        }
    }

    func favorites(in catalog: [GrafanaDashboardLink]) -> [GrafanaDashboardLink] {
        let links = Dictionary(catalog.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        return favoriteUIDs.compactMap { links[$0] }
    }

    func refreshOption(for uid: String) -> GrafanaViewerRefreshOption {
        refreshOptions?[uid] ?? .dashboard
    }

    mutating func setRefreshOption(_ option: GrafanaViewerRefreshOption, for uid: String) {
        var choices = refreshOptions ?? [:]
        choices[uid] = option == .dashboard ? nil : option
        refreshOptions = choices
    }

    func period(for uid: String) -> GrafanaViewerPeriod {
        periods?[uid] ?? .dashboard
    }

    func rowExpansion(for uid: String) -> [String: Bool] {
        expandedRows?[uid] ?? [:]
    }

    mutating func setRowExpansion(_ rows: [String: Bool], for uid: String) {
        var choices = expandedRows ?? [:]
        choices[uid] = rows
        expandedRows = choices
    }

    mutating func setPeriod(_ period: GrafanaViewerPeriod, for uid: String) {
        var choices = periods ?? [:]
        choices[uid] = period == .dashboard ? nil : period
        periods = choices
    }

    mutating func migratePeriod(_ previousPeriod: GrafanaViewerPeriod, to uid: String) -> Bool {
        guard periods == nil else { return false }
        setPeriod(previousPeriod, for: uid)
        return true
    }

    mutating func toggleWidgetGraph(_ graph: GrafanaWidgetGraph) {
        var graphs = starredGraphs
        if let index = graphs.firstIndex(where: { $0.id == graph.id }) {
            graphs.remove(at: index)
        } else {
            graphs.append(graph)
        }
        widgetGraphs = graphs
    }
}

struct GrafanaViewerDashboardSettings: View {
    let catalog: [GrafanaDashboardLink]?
    let favoriteUIDs: Set<String>
    let selectedUID: String?
    let loading: Bool
    let issue: String?
    let open: (String) -> Void
    let toggleFavorite: (String) -> Void
    let refresh: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                if let issue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(matches) { entry in
                    HStack(spacing: 8) {
                        Button {
                            open(entry.uid)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title)
                                    if let folder = entry.folderTitle, !folder.isEmpty {
                                        Text(folder)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                if selectedUID == entry.uid {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedUID == entry.uid ? .isSelected : [])
                        .accessibilityIdentifier("grafana-dashboard-open-\(entry.uid)")

                        let favorite = favoriteUIDs.contains(entry.uid)
                        Button {
                            toggleFavorite(entry.uid)
                        } label: {
                            Image(systemName: favorite ? "star.fill" : "star")
                                .font(.title3)
                                .foregroundStyle(favorite ? Color.yellow : Color.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(favorite ? "Favorit entfernen" : "Als Favorit markieren")
                        .accessibilityValue(entry.title)
                        .accessibilityIdentifier("grafana-dashboard-star-\(entry.uid)")
                    }
                }
            }
            .overlay {
                if catalog == nil, loading {
                    ProgressView("Dashboards werden geladen")
                } else if catalog == nil, issue == nil {
                    ContentUnavailableView("Dashboard-Liste nicht verfügbar", systemImage: "wifi.slash")
                } else if let catalog, catalog.isEmpty, issue == nil {
                    ContentUnavailableView("Keine Dashboards verfügbar", systemImage: "rectangle.grid.2x2")
                } else if catalog?.isEmpty == false, matches.isEmpty, issue == nil {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchable(text: $search, prompt: "Dashboards suchen")
            .refreshable { await refresh() }
            .navigationTitle("Dashboards")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fertig") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Dashboards aktualisieren", systemImage: "arrow.clockwise") {
                        Task { await refresh() }
                    }
                    .disabled(loading)
                }
            }
        }
    }

    private var matches: [GrafanaDashboardLink] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = catalog ?? []
        guard !query.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedStandardContains(query) || $0.folderTitle?.localizedStandardContains(query) == true
        }
    }
}

struct GrafanaViewerDashboardSwitcher: View {
    let favorites: [GrafanaDashboardLink]
    let selectedUID: String?
    let open: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            buttons.fixedSize(horizontal: true, vertical: false)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) { buttons }
                    .scrollIndicators(.hidden)
                    .onChange(of: selectedUID, initial: true) { _, uid in
                        if let uid { proxy.scrollTo(uid, anchor: .center) }
                    }
            }
        }
        .modifier(DashboardGlass())
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dashboard-Favoriten")
        .accessibilityIdentifier("grafana-dashboard-switcher")
    }

    private var buttons: some View {
        HStack(spacing: 4) {
            ForEach(favorites) { entry in
                let selected = entry.uid == selectedUID
                Button {
                    open(entry.uid)
                } label: {
                    Text(entry.title)
                        .font(.subheadline.weight(selected ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 240)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(selected ? Color.white.opacity(0.20) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("grafana-dashboard-favorite-\(entry.uid)")
                .id(entry.uid)
            }
        }
        .padding(4)
    }

    private struct DashboardGlass: ViewModifier {
        func body(content: Content) -> some View {
            if #available(iOS 26, *) {
                content.glassEffect(.regular, in: .capsule)
            } else {
                content
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.16)).allowsHitTesting(false) }
            }
        }
    }
}

@Observable
final class GrafanaViewerRefreshMonitor {
    struct Report: Equatable {
        let fetchedAt: Date?
        let warning: Bool
        let cached: Bool
    }

    var fullScreen: UUID?
    var visible: [UUID: Report] = [:]
}

struct GrafanaViewerRefreshStatus: View {
    let monitor: GrafanaViewerRefreshMonitor
    let configured: String?
    @Binding var option: GrafanaViewerRefreshOption

    var body: some View {
        let reports = monitor.visible.values
        let last = reports.compactMap(\.fetchedAt).max()
        let warnings = reports.filter(\.warning).count
        let cached = reports.filter(\.cached).count
        let interval = option.seconds(configured)
        Menu {
            Section("Sichtbare Panels") {
                if let last { Text("Letzter erfolgreicher Abruf \(last.formatted(date: .abbreviated, time: .standard))") }
                if cached > 0 { Text("Aus dem Cache: \(cached)") }
                if warnings > 0 { Text("Mit Warnung: \(warnings)") }
            }
            Picker("Automatisch aktualisieren", selection: $option) {
                ForEach(GrafanaViewerRefreshOption.allCases, id: \.self) { item in
                    Text(item.title(configured)).tag(item)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: warnings > 0 ? "exclamationmark.triangle.fill" : "arrow.triangle.2.circlepath")
                if let last {
                    Text(last, format: .dateTime.hour().minute().second())
                        .monospacedDigit()
                }
                Text("· \(GrafanaViewerRefreshOption.label(interval))")
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.caption)
            .foregroundStyle(warnings > 0 ? GrafanaTheme.warning : GrafanaTheme.subdued)
            .lineLimit(1)
            .frame(minHeight: 23)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Datenstand und automatische Aktualisierung")
        .accessibilityValue(option.title(configured))
        .accessibilityIdentifier("grafana-viewer-refresh-status")
    }
}

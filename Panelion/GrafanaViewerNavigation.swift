import SwiftUI

private struct GrafanaPanelSearch: View {
    let panels: [GrafanaPanelDestination]
    let select: (GrafanaPanelDestination) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let matches = panels.filter { $0.matches(query) }
        NavigationStack {
            List(matches) { panel in
                Button {
                    select(panel)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(panel.title)
                        Text(panel.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("grafana-search-\(panel.id)")
            }
            .overlay {
                if matches.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .navigationTitle("Panel suchen")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Titel, Bereich, Typ oder Nummer")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
        }
    }
}

struct GrafanaViewerNavigation<Content: View>: View {
    let layout: GrafanaLayout
    let storageKey: String
    @Binding var showsSearch: Bool
    @Binding var rowExpansion: [String: Bool]
    let content: (GrafanaLayoutNavigation) -> Content

    @Environment(\.scenePhase) private var scenePhase
    @State private var tabs: [String: Int] = [:]
    @State private var selection: GrafanaPanelDestination?
    @State private var route: [String] = []
    @State private var highlight: String?
    @State private var restored = false
    @State private var position = Position()

    // Keep scrolling out of SwiftUI state updates and write only when leaving the dashboard.
    private final class Position {
        var path: String?
        func save(key: String) {
            UserDefaults.standard.set(path, forKey: key)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            content(GrafanaLayoutNavigation(tabs: $tabs, destination: route.first, highlight: highlight,
                                            reached: advance, record: { position.path = $0 }))
                .onAppear {
                    guard !restored else { return }
                    restored = true
                    if let path = UserDefaults.standard.string(forKey: storageKey),
                       let target = GrafanaPanelDestination.index(layout).first(where: { $0.id == path }),
                       !target.rows.contains(where: { rowExpansion[$0] == false }) {
                        navigate(to: target, searching: false)
                    }
                }
                .onDisappear { position.save(key: storageKey) }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { position.save(key: storageKey) }
                }
                .sheet(isPresented: $showsSearch, onDismiss: {
                    if let selection {
                        navigate(to: selection, searching: true)
                        self.selection = nil
                    }
                }) {
                    GrafanaPanelSearch(panels: GrafanaPanelDestination.index(layout)) { selection = $0 }
                }
                .task(id: route.first) {
                    guard let next = route.first else { return }
                    // A lazy row must exist before its nested row or panel can be addressed.
                    proxy.scrollTo(next, anchor: .top)
                    if route.count == 1 { advance(next) }
                }
                .task(id: highlight) {
                    guard highlight != nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { highlight = nil }
                }
        }
    }

    private func advance(_ path: String) {
        guard route.first == path else { return }
        route.removeFirst()
    }

    private func navigate(to panel: GrafanaPanelDestination, searching: Bool) {
        if searching {
            var rows = rowExpansion
            for path in panel.rows { rows[path] = true }
            if rows != rowExpansion { rowExpansion = rows }
            highlight = panel.id
        }
        tabs.merge(panel.tabs) { _, new in new }
        route = panel.rows + [panel.id]
    }
}

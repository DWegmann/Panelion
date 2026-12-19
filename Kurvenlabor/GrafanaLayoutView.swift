import SwiftUI

struct GrafanaLayoutNavigation {
    let tabs: Binding<[String: Int]>
    let destination: String?
    let highlight: String?
    let reached: (String) -> Void
    let record: (String?) -> Void
}

struct GrafanaLayoutView<Card: View>: View {
    let layout: GrafanaLayout
    var usesDashboardGrid = false
    var dashboardRowHeight: CGFloat = 30
    var dashboardScale: CGFloat = 1
    var rowExpansion: Binding<[String: Bool]>? = nil
    var navigation: GrafanaLayoutNavigation? = nil
    var groupPath = ""
    let card: (GrafanaPanel) -> Card
    @State private var selected = 0

    var body: some View {
        switch layout {
        case .grid(let entries):
            if entries.isEmpty {
                ContentUnavailableView("Keine Panels in diesem Bereich", systemImage: "rectangle.dashed")
                    .grafanaScaled(by: dashboardScale)
            } else {
                let ordered = usesDashboardGrid ? entries.sorted { ($0.y, $0.x, $0.id) < ($1.y, $1.x, $1.id) } : entries
                GrafanaGrid(entries: ordered, usesDashboardGrid: usesDashboardGrid, dashboardRowHeight: dashboardRowHeight) {
                    ForEach(ordered) { entry in
                        if let navigation {
                            let path = entry.path(in: groupPath)
                            card(entry.panel)
                                .overlay {
                                    if navigation.highlight == path {
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(GrafanaTheme.accent, lineWidth: 3)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .onGeometryChange(for: Bool.self) { geometry in
                                    let frame = geometry.frame(in: .scrollView(axis: .vertical))
                                    return frame.minY <= 16 && frame.maxY > 16
                                } action: { atTop in
                                    if atTop { navigation.record(path) }
                                }
                                .id(path)
                        } else {
                            card(entry.panel)
                        }
                    }
                }
                .grafanaScaled(by: dashboardScale)
            }
        case .groups(let groups, let tabs):
            if tabs {
                let activeID = navigation?.tabs.wrappedValue[groupPath] ?? selected
                VStack(alignment: .leading, spacing: 10 * dashboardScale) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 16) {
                            ForEach(groups) { group in
                                Button(group.title) {
                                    if let navigation {
                                        navigation.tabs.wrappedValue[groupPath] = group.id
                                    } else {
                                        selected = group.id
                                    }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(activeID == group.id ? .white : GrafanaTheme.subdued)
                                .padding(.vertical, 9)
                                .background(alignment: .bottom) {
                                    if activeID == group.id { GrafanaTheme.accent.frame(height: 2) }
                                }
                                .accessibilityAddTraits(activeID == group.id ? [.isSelected] : [])
                            }
                        }
                        .grafanaScaled(by: dashboardScale)
                    }
                    .scrollIndicators(.hidden)
                    if let active = groups.first(where: { $0.id == activeID }) ?? groups.first {
                        GrafanaLayoutView(layout: active.layout, usesDashboardGrid: usesDashboardGrid,
                                          dashboardRowHeight: dashboardRowHeight, dashboardScale: dashboardScale,
                                          rowExpansion: rowExpansion, navigation: navigation,
                                          groupPath: active.path(in: groupPath), card: card)
                            .id(active.id)
                    }
                }
            } else {
                // Scale the grids and headers so the lazy stack estimates heights in scroll-view coordinates.
                LazyVStack(alignment: .leading, spacing: (usesDashboardGrid ? 8 : 9) * dashboardScale) {
                    ForEach(groups) { group in
                        let path = group.path(in: groupPath)
                        GrafanaRowView(group: group, usesDashboardGrid: usesDashboardGrid,
                                       dashboardRowHeight: dashboardRowHeight, dashboardScale: dashboardScale,
                                       rowExpansion: rowExpansion,
                                       navigation: navigation, groupPath: path, card: card)
                            .id(path)
                            .task(id: navigation?.destination == path) {
                                if navigation?.destination == path { navigation?.reached(path) }
                            }
                    }
                }
            }
        }
    }
}

private struct GrafanaRowView<Card: View>: View {
    let group: GrafanaGroup
    let usesDashboardGrid: Bool
    let dashboardRowHeight: CGFloat
    let dashboardScale: CGFloat
    let rowExpansion: Binding<[String: Bool]>?
    let navigation: GrafanaLayoutNavigation?
    let groupPath: String
    let card: (GrafanaPanel) -> Card
    @State private var localExpansion: Bool

    init(group: GrafanaGroup, usesDashboardGrid: Bool, dashboardRowHeight: CGFloat, dashboardScale: CGFloat,
         rowExpansion: Binding<[String: Bool]>?, navigation: GrafanaLayoutNavigation?,
         groupPath: String, card: @escaping (GrafanaPanel) -> Card) {
        self.group = group
        self.usesDashboardGrid = usesDashboardGrid
        self.dashboardRowHeight = dashboardRowHeight
        self.dashboardScale = dashboardScale
        self.card = card
        self.rowExpansion = rowExpansion
        self.navigation = navigation
        self.groupPath = groupPath
        _localExpansion = State(initialValue: group.expanded)
    }

    private var expansion: Binding<Bool> {
        guard let rowExpansion else { return $localExpansion }
        return Binding {
            rowExpansion.wrappedValue[groupPath] ?? group.expanded
        } set: { expanded in
            rowExpansion.wrappedValue[groupPath] = expanded
        }
    }

    var body: some View {
        let expanded = expansion.wrappedValue
        if group.title.isEmpty {
            contents
        } else if usesDashboardGrid {
            VStack(alignment: .leading, spacing: 8 * dashboardScale) {
                Button {
                    expansion.wrappedValue.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 14)
                            .accessibilityHidden(true)
                        Text(group.title).font(.system(size: 14, weight: .semibold))
                        if !expanded {
                            Text("(\(group.layout.panelCount) Panels)")
                                .font(.caption)
                                .foregroundStyle(GrafanaTheme.subdued)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Ausgeklappt" : "Eingeklappt")
                .accessibilityIdentifier("grafana-live-row-\(group.id)")
                .grafanaScaled(by: dashboardScale)
                if expanded { contents }
            }
        } else {
            DisclosureGroup(group.title, isExpanded: expansion) {
                contents.padding(.top, 8)
            }
            .font(.system(size: 13, weight: .semibold))
        }
    }

    private var contents: some View {
        GrafanaLayoutView(layout: group.layout, usesDashboardGrid: usesDashboardGrid,
                          dashboardRowHeight: dashboardRowHeight, dashboardScale: dashboardScale,
                          rowExpansion: rowExpansion, navigation: navigation,
                          groupPath: groupPath, card: card)
    }
}

private extension View {
    func grafanaScaled(by scale: CGFloat) -> some View {
        GrafanaScaledLayout(scale: scale) {
            scaleEffect(scale, anchor: .topLeading)
        }
    }
}

private struct GrafanaScaledLayout: Layout {
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(unscaled(proposal))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: unscaled(proposal))
    }

    private func unscaled(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width.map { $0 / scale }, height: proposal.height.map { $0 / scale })
    }
}

private struct GrafanaGrid: Layout {
    let entries: [GrafanaPlacement]
    let usesDashboardGrid: Bool
    var dashboardRowHeight: CGFloat = 30
    private var gap: CGFloat { usesDashboardGrid ? 8 : 7 }
    private var row: CGFloat { usesDashboardGrid ? dashboardRowHeight + gap : 26 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 800
        return GrafanaRenderSignposts.measure("Measure panel grid") {
            CGSize(width: width, height: boxes(width: width).map(\.maxY).max() ?? 0)
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        GrafanaRenderSignposts.measure("Place panel grid") {
            for (box, view) in zip(boxes(width: bounds.width), subviews) {
                view.place(at: CGPoint(x: bounds.minX + box.minX, y: bounds.minY + box.minY),
                           anchor: .topLeading, proposal: ProposedViewSize(box.size))
            }
        }
    }

    private func boxes(width: CGFloat) -> [CGRect] {
        if width < (usesDashboardGrid ? 768 : 600) {
            var top: CGFloat = 0
            return entries.map { entry in
                let height = usesDashboardGrid ? CGFloat(entry.height) * row - gap : max(100, CGFloat(entry.height) * row)
                defer { top += height + gap }
                return CGRect(x: 0, y: top, width: width, height: height)
            }
        }
        let unit = (width + gap) / 24
        let origin = entries.map(\.y).min() ?? 0
        return entries.map { entry in
            CGRect(x: CGFloat(entry.x) * unit, y: CGFloat(entry.y - origin) * row,
                   width: max(1, CGFloat(entry.width) * unit - gap),
                   height: max(18, CGFloat(entry.height) * row - gap))
        }
    }
}

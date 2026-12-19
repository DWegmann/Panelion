import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

@main
struct KurvenlaborApp: App {
    var body: some Scene {
        WindowGroup {
            LabView()
                .preferredColorScheme(.dark)
                #if os(macOS)
                .frame(minWidth: 630, minHeight: 620)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1240, height: 860)
        .windowToolbarStyle(.unifiedCompact)
        #endif
    }
}

struct Preference: Codable, Equatable {
    var favorite: String?
    var favoriteRenderer: String?
    var note: String = ""

    var isEmpty: Bool { favorite == nil && favoriteRenderer == nil && note.isEmpty }
}

enum ComparisonSlot: String, CaseIterable {
    case a = "A"
    case b = "B"

    var description: String { "Ansicht \(rawValue)" }
    var color: Color { self == .a ? LabColor.mint : LabColor.violet }
}

struct LabView: View {
    @State private var scenario: Scenario = .climate
    @State private var visibleRanges: [Scenario: LabRange] = [:]
    @State private var firstStyles: [Scenario: ChartStyle] = [:]
    @State private var secondStyles: [Scenario: ChartStyle] = [:]
    @State private var comparesRenderers = true
    @State private var sharedStyles: [Scenario: ChartStyle] = [:]
    @State private var renderers: [ComparisonSlot: TrendRenderer] = [:]
    @State private var cursor = TrendCursorState()
    @State private var compares = true
    @State private var showsGrafana = false
    @State private var editsFeedback = false
    @State private var copied = false
    @AppStorage("kurvenlabor.feedback.v1") private var feedbackJSON = "{}"

    private var range: LabRange { visibleRanges[scenario] ?? scenario.ranges[1] }
    private var showsRendererComparison: Bool { comparesRenderers && scenario.supportsRendererComparison }
    private var sharedStyle: ChartStyle { sharedStyles[scenario] ?? scenario.styles[0] }
    private var preferences: [String: Preference] {
        let data = Data(feedbackJSON.utf8)
        return (try? JSONDecoder().decode([String: Preference].self, from: data)) ?? [:]
    }
    private var preference: Preference { preferences[scenario.id] ?? Preference() }

    var body: some View {
        Group {
            if showsGrafana {
                GrafanaWorkspace { showsGrafana = false }
            } else {
                laboratory
            }
        }
        .background(LabColor.canvas)
        .foregroundStyle(LabColor.white)
        .tint(LabColor.mint)
        .sheet(isPresented: $editsFeedback) {
            FeedbackEditor(
                scenario: scenario,
                preference: preference,
                save: { updatePreference($0) }
            )
            .preferredColorScheme(.dark)
        }
        .onChange(of: scenario) { _, _ in
            cursor.pin(nil)
            copied = false
        }
    }

    private var laboratory: some View {
        GeometryReader { proxy in
            let showsSidebar = proxy.size.width >= 980
            let horizontalInset: CGFloat = showsSidebar ? 30 : 18
            let contentWidth = proxy.size.width - (showsSidebar ? 206 : 0) - 2 * horizontalInset
            HStack(spacing: 0) {
                if showsSidebar {
                    sidebar
                        .frame(width: 205)
                    Rectangle()
                        .fill(LabColor.border)
                        .frame(width: 1)
                        .accessibilityHidden(true)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if !showsSidebar {
                            compactNavigation
                        }
                        header
                        summaryStrip(width: contentWidth)
                        comparisonSection(sideBySide: contentWidth >= 720)
                        feedbackSection
                    }
                    .frame(maxWidth: 1380)
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, showsSidebar ? 27 : 18)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.top)
                .scrollIndicators(.visible)
                .id(scenario)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            brand
                .padding(.bottom, 40)

            Text("Datensätze")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LabColor.secondary)
                .padding(.leading, 10)
                .padding(.bottom, 9)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 5) {
                ForEach(Scenario.allCases) { item in
                    Button {
                        scenario = item
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 20)
                                .foregroundStyle(scenario == item ? LabColor.mint : LabColor.secondary)
                            Text(item.title)
                                .font(.system(size: 14, weight: .semibold))
                            Spacer(minLength: 0)
                            if let saved = preferences[item.id], saved.favorite != nil || saved.favoriteRenderer != nil {
                                Image(systemName: "bookmark.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(LabColor.mint)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 44)
                        .background(scenario == item ? LabColor.mint.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(scenario == item ? LabColor.mint.opacity(0.26) : .clear)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("scenario-\(item.id)")
                    .accessibilityAddTraits(scenario == item ? [.isSelected] : [])
                }
            }

            grafanaButton
                .padding(.horizontal, 4)
                .padding(.top, 16)

            Spacer(minLength: 20)

            Rectangle()
                .fill(LabColor.border)
                .frame(height: 1)
                .padding(.bottom, 14)
            Label("Synthetische Daten", systemImage: "externaldrive")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LabColor.secondary)
                .padding(.leading, 4)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 26)
        .background(LabColor.sidebar)
    }

    private var brand: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform.path")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(LabColor.canvas)
                .frame(width: 36, height: 36)
                .background(LabColor.mint, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text("Kurvenlabor")
                .font(.system(size: 18, weight: .semibold))
        }
    }

    private var compactNavigation: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                brand
                Spacer()
                grafanaButton
            }
            ScrollView(.horizontal) {
                HStack(spacing: 7) {
                    ForEach(Scenario.allCases) { item in
                        LabChip(
                            title: item.title,
                            active: item == scenario,
                            accessibilityID: "scenario-\(item.id)"
                        ) {
                            scenario = item
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var grafanaButton: some View {
        Button {
            cursor.clearPreview()
            showsGrafana = true
        } label: {
            Label("Grafana", systemImage: "chart.xyaxis.line")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 9)
                .frame(minHeight: 40)
                .foregroundStyle(LabColor.mint)
                .background(LabColor.mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("grafana-workspace")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(scenario.topic)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(LabColor.mint)
            Text(scenario.title)
                .font(.system(size: 43, weight: .semibold))
                .tracking(-1.7)
                .accessibilityAddTraits(.isHeader)
            Text(scenario.description)
                .font(.system(size: 15))
                .foregroundStyle(LabColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summaryStrip(width: CGFloat) -> some View {
        let items = LabData.summary(for: scenario, range: range)
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: width >= 490 ? 3 : 1),
            spacing: 8
        ) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(LabColor.secondary)
                    Text(item.value)
                        .font(.system(size: 24, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(LabColor.inset, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(LabColor.border) }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func comparisonSection(sideBySide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    chartSectionTitle
                    Spacer(minLength: 0)
                    rangeButtons
                    compareButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    chartSectionTitle
                    HStack(spacing: 8) {
                        rangeButtons
                        compareButton
                    }
                }
            }
            if scenario.supportsRendererComparison {
                comparisonMode
            }
            let layout = sideBySide && compares
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))

            layout {
                comparisonPanel(.a)
                if compares {
                    comparisonPanel(.b)
                }
            }
        }
    }

    private var comparisonMode: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                modeButtons
                if showsRendererComparison {
                    Spacer(minLength: 0)
                    sharedStyleButtons
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                modeButtons
                if showsRendererComparison {
                    sharedStyleButtons
                }
            }
        }
    }

    private var modeButtons: some View {
        HStack(spacing: 4) {
            LabChip(title: "Diagrammformen", active: !comparesRenderers, accessibilityID: "compare-forms") {
                cursor.clearPreview()
                comparesRenderers = false
            }
            LabChip(title: "Zeichenverfahren", active: comparesRenderers, accessibilityID: "compare-renderers") {
                cursor.clearPreview()
                comparesRenderers = true
            }
        }
        .padding(.horizontal, 4)
        .background(LabColor.inset, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(LabColor.border).allowsHitTesting(false) }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Vergleich nach")
    }

    private var sharedStyleButtons: some View {
        HStack(spacing: 4) {
            Text("Form für beide")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LabColor.secondary)
                .padding(.trailing, 4)
            ForEach(scenario.styles) { candidate in
                LabChip(title: candidate.title, active: candidate == sharedStyle, accessibilityID: "shape-\(candidate.id)") {
                    cursor.clearPreview()
                    sharedStyles[scenario] = candidate
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Form für beide Ansichten")
    }

    private var chartSectionTitle: some View {
        Text("Darstellungen")
            .font(.system(size: 21, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
            .fixedSize()
    }

    private var rangeButtons: some View {
        HStack(spacing: 3) {
            ForEach(scenario.ranges, id: \.self) { item in
                LabChip(title: item.label, active: range == item, accessibilityID: "range-\(item.count)") {
                    visibleRanges[scenario] = item
                    cursor.pin(nil)
                }
            }
        }
        .padding(3)
        .background(LabColor.inset, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(LabColor.border) }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zeitraum")
    }

    private var compareButton: some View {
        LabChip(
            title: "Vergleich",
            symbol: compares ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
            active: compares,
            accessibilityID: "compare"
        ) {
            compares.toggle()
        }
        .fixedSize()
        .accessibilityHint("Zweite Darstellung ein- oder ausblenden")
    }

    private func comparisonPanel(_ slot: ComparisonSlot) -> some View {
        let style = showsRendererComparison ? sharedStyle : selectedStyle(in: slot)
        let renderer = showsRendererComparison ? selectedRenderer(in: slot) : .swiftCharts
        let optionTitle = showsRendererComparison ? renderer.title : style.title
        let isFavorite = showsRendererComparison ? preference.favoriteRenderer == renderer.id : preference.favorite == style.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                HStack(spacing: 7) {
                    Text(slot.rawValue)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(slot.color)
                        .frame(width: 24, height: 24)
                        .background(slot.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                    Text(slot.description)
                        .font(.system(size: 14, weight: .semibold))
                }
                Spacer()
                Button {
                    var updated = preference
                    if showsRendererComparison {
                        updated.favoriteRenderer = isFavorite ? nil : renderer.id
                    } else {
                        updated.favorite = isFavorite ? nil : style.id
                    }
                    updatePreference(updated)
                } label: {
                    Label(isFavorite ? "Gemerkt" : "Merken", systemImage: isFavorite ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isFavorite ? LabColor.mint : LabColor.secondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("favorite-\(slot.rawValue)")
                .accessibilityLabel(isFavorite ? "\(optionTitle) als Favorit entfernen" : "\(optionTitle) als Favorit merken")
            }

            if showsRendererComparison {
                rendererMenu(slot, renderer: renderer)
            } else {
                HStack(spacing: 4) {
                    ForEach(scenario.styles) { candidate in
                        LabChip(
                            title: candidate.title,
                            active: candidate == style,
                            accessibilityID: "style-\(slot.rawValue)-\(candidate.id)"
                        ) {
                            setStyle(candidate, in: slot)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Darstellung für \(slot.description)")
            }

            ChartFigure(scenario: scenario, style: style, range: range, renderer: renderer, cursor: $cursor)

            Text(showsRendererComparison ? renderer.description : style.description(for: scenario))
                .font(.system(size: 12))
                .foregroundStyle(LabColor.secondary)
                .frame(minHeight: 32, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LabColor.panel, in: RoundedRectangle(cornerRadius: 15))
        .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(LabColor.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(slot.description)
    }

    private func rendererMenu(_ slot: ComparisonSlot, renderer: TrendRenderer) -> some View {
        Menu {
            ForEach(TrendRenderer.allCases) { candidate in
                Button {
                    cursor.clearPreview()
                    renderers[slot] = candidate
                } label: {
                    if candidate == renderer {
                        Label(candidate.title, systemImage: "checkmark")
                    } else {
                        Text(candidate.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 7) {
                Text(renderer.title)
                    .font(.system(size: 13, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(LabColor.mint)
            .padding(.horizontal, 9)
            .frame(minHeight: 38)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        #if os(macOS)
        .menuIndicator(.hidden)
        #endif
        .fixedSize()
        .background(LabColor.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityLabel("Zeichenverfahren für \(slot.description)")
        .accessibilityValue(renderer.title)
        .accessibilityIdentifier("renderer-menu-\(slot.rawValue)")
    }

    private var feedbackSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("Feedback", systemImage: "square.and.pencil")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Notiz \(preference.note.isEmpty ? "hinzufügen" : "bearbeiten")") {
                    editsFeedback = true
                }
                .accessibilityIdentifier("edit-feedback")
                .buttonStyle(.borderless)
            }

            if let favorite = preference.favorite.flatMap(ChartStyle.init(rawValue:)) {
                Label("Bevorzugte Form · \(favorite.title)", systemImage: "bookmark.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(LabColor.mint)
            }
            if let favorite = preference.favoriteRenderer.flatMap(TrendRenderer.init(rawValue:)) {
                Label("Bevorzugtes Zeichenverfahren · \(favorite.title)", systemImage: "bookmark.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(LabColor.mint)
            }
            if preference.favorite == nil && preference.favoriteRenderer == nil {
                Text("Mit „Merken“ speicherst du einen Favoriten für diesen Datensatz.")
                    .font(.system(size: 13))
                    .foregroundStyle(LabColor.secondary)
            }

            if !preference.note.isEmpty {
                Text(preference.note)
                    .font(.system(size: 13))
                    .foregroundStyle(LabColor.secondary)
            }

            if preferences.values.contains(where: { !$0.isEmpty }) {
                Button {
                    copyFeedback()
                } label: {
                    Label(copied ? "Feedback kopiert" : "Gesamtes Feedback kopieren", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("copy-feedback")
                .padding(.top, 4)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LabColor.inset, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(LabColor.border) }
    }

    private func selectedStyle(in slot: ComparisonSlot) -> ChartStyle {
        switch slot {
        case .a: firstStyles[scenario] ?? scenario.styles[0]
        case .b: secondStyles[scenario] ?? scenario.styles[1]
        }
    }

    private func setStyle(_ style: ChartStyle, in slot: ComparisonSlot) {
        cursor.clearPreview()
        switch slot {
        case .a: firstStyles[scenario] = style
        case .b: secondStyles[scenario] = style
        }
    }

    private func selectedRenderer(in slot: ComparisonSlot) -> TrendRenderer {
        renderers[slot] ?? (slot == .a ? .coreAnimation : .webSVG)
    }

    private func updatePreference(_ preference: Preference) {
        var all = preferences
        if preference.isEmpty {
            all.removeValue(forKey: scenario.id)
        } else {
            all[scenario.id] = preference
        }
        if let data = try? JSONEncoder().encode(all), let json = String(data: data, encoding: .utf8) {
            feedbackJSON = json
            copied = false
        }
    }

    private func copyFeedback() {
        let report = Scenario.allCases.compactMap { item -> String? in
            guard let saved = preferences[item.id] else { return nil }
            let favorite = saved.favorite.flatMap(ChartStyle.init(rawValue:))?.title
            let renderer = saved.favoriteRenderer.flatMap(TrendRenderer.init(rawValue:))?.title
            let details = [
                favorite.map { "Diagrammform: \($0)" },
                renderer.map { "Zeichenverfahren: \($0)" },
                saved.note.isEmpty ? nil : "Notiz: \(saved.note)"
            ]
            return ([item.title] + details.compactMap { $0 }).joined(separator: "\n")
        }.joined(separator: "\n\n")
        #if os(iOS)
        UIPasteboard.general.string = report
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        #endif
        copied = true
    }
}

struct LabChip: View {
    let title: String
    var symbol: String?
    let active: Bool
    let accessibilityID: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(active ? LabColor.mint : LabColor.secondary)
            .padding(.horizontal, 9)
            .frame(minHeight: 38)
            .background(active ? LabColor.mint.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityID)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}

private struct FeedbackEditor: View {
    @Environment(\.dismiss) private var dismiss
    let scenario: Scenario
    @State var preference: Preference
    let save: (Preference) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Notiz · \(scenario.title)")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            Text("Was erkennst du schneller? Was fehlt?")
                .font(.subheadline)
                .foregroundStyle(LabColor.secondary)

            TextEditor(text: $preference.note)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(7)
                .background(LabColor.inset, in: RoundedRectangle(cornerRadius: 8))
                .frame(minHeight: 140)
                .accessibilityLabel("Notiz")
                .accessibilityIdentifier("feedback-note")

            HStack {
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Speichern") {
                    preference.note = preference.note.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(preference)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(LabColor.mint)
                .foregroundStyle(LabColor.canvas)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("save-feedback")
            }
        }
        .padding(24)
        .padding(.top, 7)
        .frame(minWidth: 320, maxWidth: 540)
        .padding(.bottom, 4)
        .background(LabColor.panel)
    }
}

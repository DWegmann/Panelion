import CryptoKit
import os
import SwiftUI
import WidgetKit

extension GrafanaWidgetGraph {
    init?(panel: GrafanaPanel, dashboardUID: String, dashboardTitle: String, accountScope: String) {
        guard let panelID = panel.id, Self.supports(panel) else { return nil }
        let scope = Data([accountScope, dashboardUID, String(panelID)].joined(separator: "\0").utf8)
        id = SHA256.hash(data: scope).map { String(format: "%02x", $0) }.joined()
        self.dashboardUID = dashboardUID
        self.panelID = panelID
        title = panel.title.isEmpty ? "Graph \(panelID)" : panel.title
        self.dashboardTitle = dashboardTitle
    }

    static func supports(_ panel: GrafanaPanel) -> Bool {
        panel.id != nil && ["timeseries", "graph", "barchart", "gauge", "bargauge", "stat"].contains(panel.type)
    }
}

@MainActor
enum GrafanaViewerWidget {
    private static let log = Logger(subsystem: "eu.dwegmann.Kurvenlabor", category: "Widget")
    private static let renderingVersion = GrafanaWidgetSnapshot.transparentRenderingVersion + 8

    static func publish(_ catalog: GrafanaWidgetCatalog) throws {
        let existing = try GrafanaWidgetStore.catalog()
        guard existing != catalog, existing != nil || !catalog.graphs.isEmpty else { return }
        if let existing, existing.accountScope != catalog.accountScope {
            try GrafanaWidgetStore.clear()
        }
        try GrafanaWidgetStore.save(catalog)
        GrafanaWidgetRefresh.updateSchedule(.catalogChanged)
        reload()
        if let existing, existing.accountScope == catalog.accountScope {
            let retained = Set(catalog.graphs.map(\.id))
            for graph in existing.graphs where !retained.contains(graph.id) {
                removeSnapshot(for: graph)
            }
        }
    }

    static func clear() throws {
        try GrafanaWidgetStore.clear()
        GrafanaWidgetRefresh.cancel()
        reload()
    }

    static func removeSnapshot(for graph: GrafanaWidgetGraph) {
        do {
            try GrafanaWidgetStore.removeSnapshot(for: graph.id)
            reload()
        } catch {
            log.error("Could not remove widget snapshot: \(error.localizedDescription, privacy: .private)")
        }
    }

    @discardableResult
    static func publish(_ snapshot: GrafanaViewerPanelSnapshot, graph: GrafanaWidgetGraph, panel: GrafanaPanel,
                        trend: GrafanaTrendData?, diagnostic: ((String) -> Void)? = nil) async -> Bool {
        guard panel.id == graph.panelID else {
            diagnostic?("Vorschau verworfen. Panel und Widget-Auswahl stimmen nicht überein.")
            return false
        }
        guard !snapshot.measurements.incomplete else {
            diagnostic?("Vorschau wegen unvollständiger Abfrage beibehalten.")
            return false
        }
        var saved = 0
        var withoutImage = 0
        var currentSize: GrafanaWidgetSize?
        defer {
            if saved > 0 {
                reload()
                diagnostic?("WidgetKit-Neuladen angefordert. Größen gespeichert: \(saved), davon ohne Bild: \(withoutImage).")
            }
        }
        do {
            for size in GrafanaWidgetSize.allCases {
                currentSize = size
                try Task.checkCancellation()
                guard try needsSnapshot(graph, fetchedAt: snapshot.fetchedAt, size: size) else { continue }
                let image = try await image(for: snapshot, panel: panel, graphID: graph.id, trend: trend, size: size)
                try Task.checkCancellation()
                guard try needsSnapshot(graph, fetchedAt: snapshot.fetchedAt, size: size) else { continue }
                let entry = GrafanaWidgetSnapshot(fetchedAt: snapshot.fetchedAt, image: image, renderingVersion: renderingVersion)
                try GrafanaWidgetStore.save(entry, for: graph.id, size: size)
                saved += 1
                if image == nil { withoutImage += 1 }
            }
            if saved == 0 { diagnostic?("Keine Vorschau geschrieben. Auswahl geändert oder aktuellerer Stand vorhanden.") }
            return true
        } catch is CancellationError {
            diagnostic?("Vorschau-Erstellung abgebrochen.")
            return false
        } catch SnapshotFailure.emptyImage {
            diagnostic?("Vorschau für Größe \(currentSize?.rawValue ?? "unbekannt") leer gerendert. Bisherige Vorschau beibehalten.")
            return false
        } catch {
            let reason = GrafanaWidgetRefresh.diagnosticError(error)
            log.error("Could not publish widget snapshot: \(reason, privacy: .public)")
            diagnostic?("Vorschau für Größe \(currentSize?.rawValue ?? "unbekannt") fehlgeschlagen: \(reason).")
            return false
        }
    }

    private static func needsSnapshot(_ graph: GrafanaWidgetGraph, fetchedAt: Date, size: GrafanaWidgetSize) throws -> Bool {
        guard try GrafanaWidgetStore.catalog()?.graphs.contains(where: { $0.id == graph.id }) == true else { return false }
        guard let entry = try GrafanaWidgetStore.snapshot(for: graph.id, size: size) else { return true }
        return entry.fetchedAt < fetchedAt || (entry.fetchedAt == fetchedAt && entry.renderingVersion != renderingVersion)
    }

    private static func image(for snapshot: GrafanaViewerPanelSnapshot, panel: GrafanaPanel,
                              graphID: String, trend: GrafanaTrendData?, size: GrafanaWidgetSize) async throws -> Data? {
        if ["gauge", "bargauge", "stat"].contains(panel.type) {
            let frames = snapshot.measurements.frames
            guard !frames.isEmpty else { return nil }
            let time = GrafanaLiveTime.displayRange(snapshot.dates)
            let values = GrafanaValueView(panel: panel, frames: frames, time: time, live: true)
            let content = values.widgetContent(barLimit: size.barLimit, statGrid: size.statGrid, compact: size == .small)
            return try imageData(for: content, size: size.plotSize, graphID: graphID)
        }
        guard let drawing = await drawing(for: panel, frames: snapshot.measurements.frames, trend: trend, size: size),
              !Task.isCancelled else { return nil }
        return try imageData(for: TrendDrawingSurface(renderer: .nativeCanvas, drawing: drawing), size: size.plotSize, graphID: graphID)
    }

    private static func drawing(for panel: GrafanaPanel, frames: [GrafanaFrame], trend: GrafanaTrendData?,
                                size: GrafanaWidgetSize) async -> TrendDrawing? {
        let plotSize = size.plotSize
        if panel.type == "barchart" {
            return GrafanaBarView(panel: panel, frames: frames, native: true).widgetDrawing(size: plotSize)
        }
        guard let trend, trend.series.contains(where: { !$0.points.isEmpty }) else { return nil }
        let layout = GrafanaDrawingLayout(size: plotSize, model: trend, displayScale: 1.5, compact: size == .small)
        guard let plot = await GrafanaTrendShapeWorker.shared.completePlot(in: layout, series: trend.series,
                                                                          form: .original, axes: layout.axisMarks(),
                                                                          panelID: panel.id) else { return nil }
        var drawing = TrendDrawing(size: plotSize)
        drawing.backdrop = GrafanaTheme.panelInk
        drawing.labelInk = GrafanaTheme.labelInk
        drawing.labelFont = .grafana
        drawing.plot = plot
        return drawing
    }

    private static func imageData(for content: some View, size: CGSize, graphID: String) throws -> Data {
        let renderer = ImageRenderer(content:
            content
                .id(graphID)
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
        )
        for scale: CGFloat in [3, 2, 1.5, 1, 0.75, 0.5] {
            try Task.checkCancellation()
            var bitmap: CGImage?
            renderer.render(rasterizationScale: scale) { size, draw in
                let width = Int((size.width * scale).rounded(.up))
                let height = Int((size.height * scale).rounded(.up))
                guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.scaleBy(x: scale, y: scale)
                draw(context)
                bitmap = context.makeImage()
            }
            if let bitmap, let data = UIImage(cgImage: bitmap).pngData(), data.count < 64_000 {
                guard GrafanaWidgetSnapshot.hasVisibleContent(bitmap) else { throw SnapshotFailure.emptyImage }
                return data
            }
        }
        throw SnapshotFailure.encoding
    }

    private static func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: GrafanaWidgetStore.kind)
    }

    private enum SnapshotFailure: Error { case emptyImage, encoding }
}

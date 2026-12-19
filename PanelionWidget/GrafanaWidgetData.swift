import AppIntents
import Foundation
import Security
import UIKit

struct GrafanaWidgetGraph: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let dashboardUID: String
    let panelID: Int
    let title: String
    let dashboardTitle: String
}

struct GrafanaWidgetCatalog: Codable, Equatable {
    let accountScope: String
    let graphs: [GrafanaWidgetGraph]
}

enum GrafanaWidgetSize: String, CaseIterable {
    case medium, small, large, extraLarge

    var plotSize: CGSize {
        switch self {
        case .small: CGSize(width: 132, height: 94)
        case .medium: CGSize(width: 300, height: 100)
        case .large: CGSize(width: 300, height: 266)
        case .extraLarge: CGSize(width: 660, height: 266)
        }
    }

    var barLimit: Int {
        switch self {
        case .small: 2
        case .medium: 4
        case .large, .extraLarge: 9
        }
    }

    var statGrid: (columns: Int, rows: Int) {
        switch self {
        case .small: (2, 2)
        case .medium: (4, 1)
        case .large: (3, 2)
        case .extraLarge: (4, 2)
        }
    }
}

struct GrafanaWidgetChoice: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Graph")
    static let defaultQuery = Query()

    let graph: GrafanaWidgetGraph
    var id: String { graph.id }
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(graph.title)", subtitle: "\(graph.dashboardTitle)")
    }

    struct Query: EntityQuery {
        func entities(for identifiers: [String]) async throws -> [GrafanaWidgetChoice] {
            let entries = Dictionary(suggested().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return identifiers.compactMap { entries[$0] }
        }

        func suggestedEntities() async throws -> [GrafanaWidgetChoice] {
            suggested()
        }

        private func suggested() -> [GrafanaWidgetChoice] {
            let catalog = try? GrafanaWidgetStore.catalog()
            return (catalog?.graphs ?? []).map(GrafanaWidgetChoice.init(graph:))
        }
    }
}

struct GrafanaWidgetConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Panelion-Graph"

    @Parameter(title: "Graph")
    var graph: GrafanaWidgetChoice?

    func selectedGraph(in graphs: [GrafanaWidgetGraph]) -> GrafanaWidgetGraph? {
        if let id = graph?.id { return graphs.first { $0.id == id } }
        return graphs.count == 1 ? graphs.first : nil
    }
}

struct GrafanaWidgetSnapshot: Codable, Sendable {
    static let transparentRenderingVersion = 3

    let fetchedAt: Date
    let image: Data?
    var renderingVersion: Int? = nil

    var displayImage: UIImage? {
        guard let image, let preview = UIImage(data: image) else { return nil }
        guard (renderingVersion ?? 0) < Self.transparentRenderingVersion,
              let bitmap = preview.cgImage, bitmap.colorSpace?.model == .rgb else { return preview }

        // Older JPEG previews have Grafana's opaque #181B1F panel background.
        let background: [CGFloat] = [19, 29, 22, 32, 26, 36]
        guard let masked = bitmap.copy(maskingColorComponents: background) else { return preview }
        return UIImage(cgImage: masked, scale: preview.scale, orientation: preview.imageOrientation)
    }

    static func hasVisibleContent(_ image: CGImage) -> Bool {
        let width = min(image.width, 64)
        let height = min(image.height, 64)
        let rowBytes = width * 4
        var pixels = [UInt32](repeating: 0, count: width * height)
        guard pixels.withUnsafeMutableBytes({ bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: rowBytes, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }), let first = pixels.first else { return false }
        return pixels.dropFirst().contains(where: { $0 != first })
    }
}

struct GrafanaWidgetTimelineDiagnostic: Codable {
    let date: Date
    let snapshotDate: Date?
    let result: String
}

enum GrafanaWidgetStore {
    static let kind = "GrafanaGraph"

    static func catalog() throws -> GrafanaWidgetCatalog? {
        try read("catalog")
    }

    static func snapshot(for id: String, size: GrafanaWidgetSize = .medium) throws -> GrafanaWidgetSnapshot? {
        try read(snapshotKey(id, size: size))
    }

    static func save(_ catalog: GrafanaWidgetCatalog) throws {
        try write(catalog, key: "catalog")
    }

    static func save(_ snapshot: GrafanaWidgetSnapshot, for id: String, size: GrafanaWidgetSize) throws {
        try write(snapshot, key: snapshotKey(id, size: size))
    }

    static func timelineDiagnostic(for size: GrafanaWidgetSize) throws -> GrafanaWidgetTimelineDiagnostic? {
        try read("diagnostics.timeline." + size.rawValue)
    }

    static func saveTimelineDiagnostic(_ diagnostic: GrafanaWidgetTimelineDiagnostic, for size: GrafanaWidgetSize) throws {
        try write(diagnostic, key: "diagnostics.timeline." + size.rawValue)
    }

    static func timelineIssue(for size: GrafanaWidgetSize) throws -> GrafanaWidgetTimelineDiagnostic? {
        try read("diagnostics.timelineIssue." + size.rawValue)
    }

    static func saveTimelineIssue(_ diagnostic: GrafanaWidgetTimelineDiagnostic, for size: GrafanaWidgetSize) throws {
        try write(diagnostic, key: "diagnostics.timelineIssue." + size.rawValue)
    }

    static func removeSnapshot(for id: String) throws {
        for size in GrafanaWidgetSize.allCases {
            try check(SecItemDelete(query(snapshotKey(id, size: size)) as CFDictionary), allowingMissing: true)
        }
    }

    static func clear() throws {
        try check(SecItemDelete(query(nil) as CFDictionary), allowingMissing: true)
    }

    private static func snapshotKey(_ id: String, size: GrafanaWidgetSize) -> String {
        size == .medium ? "graph." + id : "graph." + size.rawValue + "." + id
    }

    private static func query(_ key: String?) throws -> [String: Any] {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "GrafanaWidgetAccessGroup") as? String,
              !group.isEmpty else { throw Failure() }
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: "GrafanaWidgetSnapshots"
        ]
        attributes[kSecAttrAccount as String] = key
        return attributes
    }

    private static func read<Value: Decodable>(_ key: String) throws -> Value? {
        var attributes = try query(key)
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        attributes[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data else { throw Failure() }
        return try PropertyListDecoder().decode(Value.self, from: data)
    }

    private static func write<Value: Encodable>(_ value: Value, key: String) throws {
        let query = try query(key)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(value)
        let changes = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        guard status == errSecItemNotFound else { return try check(status) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        if added == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, changes as CFDictionary))
        } else {
            try check(added)
        }
    }

    private static func check(_ status: OSStatus, allowingMissing: Bool = false) throws {
        guard status == errSecSuccess || (allowingMissing && status == errSecItemNotFound) else {
            throw Failure(status: status)
        }
    }

    struct Failure: Error {
        var status: OSStatus? = nil
    }
}

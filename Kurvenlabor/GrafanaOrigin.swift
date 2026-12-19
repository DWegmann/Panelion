import Foundation

enum GrafanaOrigin {
    static let defaultServer = Bundle.main.object(forInfoDictionaryKey: "PanelionServer") as? String ?? ""
    static let defaultDashboardUID = (Bundle.main.object(forInfoDictionaryKey: "PanelionDashboard") as? String)
        .flatMap { isDashboardUID($0) ? $0 : nil }

    static func initialDashboard(in catalog: [GrafanaDashboardLink]?, preferred: String? = defaultDashboardUID) -> String? {
        guard let catalog else { return preferred }
        if let preferred, catalog.contains(where: { $0.uid == preferred }) { return preferred }
        return catalog.first?.uid
    }

    static func dashboard(server: String, uid: String, panelID: Int? = nil, time: GrafanaTimeRange? = nil) -> URL? {
        guard isDashboardUID(uid), var url = base(server) else { return nil }

        let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        url.path = path + "/d/" + uid
        url.queryItems = [URLQueryItem(name: "kiosk", value: nil)] + (time?.urlParameters ?? [])
        if let panelID { url.queryItems?.append(URLQueryItem(name: "viewPanel", value: String(panelID))) }
        return url.url
    }

    static func isDashboardUID(_ uid: String) -> Bool {
        !uid.isEmpty && uid.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func base(_ server: String) -> URLComponents? {
        guard let url = URLComponents(string: server.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", !(url.host ?? "").isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }
}

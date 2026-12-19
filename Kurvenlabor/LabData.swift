import Foundation
import SwiftUI

enum Scenario: String, CaseIterable, Identifiable {
    case climate, solar, costs, services

    var id: String { rawValue }
    var title: String {
        switch self {
        case .climate: "Raumklima"
        case .solar: "Solarleistung"
        case .costs: "Monatskosten"
        case .services: "Dienstestatus"
        }
    }

    var topic: String {
        switch self {
        case .climate: "Beispiel · Raumklima"
        case .solar: "Beispiel · Energie"
        case .costs: "Codex · Kosten"
        case .services: "Windows · Monitoring"
        }
    }

    var description: String {
        switch self {
        case .climate: "Temperaturverläufe in drei Räumen vergleichen."
        case .solar: "Erzeugung und Spitzen im Tagesverlauf erkennen."
        case .costs: "Gesamtkosten und Projektanteile über Monate vergleichen."
        case .services: "Ausfälle, Warnungen und ihre Dauer erkennen."
        }
    }

    var symbol: String {
        switch self {
        case .climate: "thermometer.medium"
        case .solar: "sun.max"
        case .costs: "chart.bar.xaxis"
        case .services: "point.3.connected.trianglepath.dotted"
        }
    }

    var styles: [ChartStyle] {
        switch self {
        case .climate: [.line, .area, .multiples]
        case .solar: [.line, .area, .columns]
        case .costs: [.stacked, .grouped, .table]
        case .services: [.timeline, .matrix, .duration]
        }
    }

    var supportsRendererComparison: Bool { self == .climate || self == .solar }

    var ranges: [LabRange] {
        switch self {
        case .climate, .solar: [.init(12, "12 Std."), .init(24, "24 Std."), .init(48, "48 Std.")]
        case .costs: [.init(3, "3 Mon."), .init(6, "6 Mon."), .init(12, "12 Mon.")]
        case .services: [.init(6, "6 Std."), .init(12, "12 Std."), .init(24, "24 Std.")]
        }
    }
}

struct LabRange: Hashable {
    let count: Int
    let label: String

    init(_ count: Int, _ label: String) {
        self.count = count
        self.label = label
    }
}

enum ChartStyle: String, Identifiable {
    case line, area, multiples, columns, stacked, grouped, table, timeline, matrix, duration

    var id: String { rawValue }
    var title: String {
        switch self {
        case .line: "Linien"
        case .area: "Flächen"
        case .multiples: "Einzelkurven"
        case .columns: "Säulen"
        case .stacked: "Gestapelt"
        case .grouped: "Gruppiert"
        case .table: "Tabelle"
        case .timeline: "Zeitbänder"
        case .matrix: "Raster"
        case .duration: "Dauer"
        }
    }

    func description(for scenario: Scenario) -> String {
        switch self {
        case .line: "Direkter Vergleich auf einer gemeinsamen Skala."
        case .area:
            scenario == .solar
                ? "Die Fläche bis zur Nulllinie betont das Erzeugungsprofil."
                : "Transparente Flächen ab der unteren Achsengrenze."
        case .multiples: "Ein Diagramm pro Raum, gleicher Maßstab."
        case .columns: "Ein Balken pro Stundenmittel."
        case .stacked: "Die Höhe zeigt die Monatssumme, die Segmente die Projektanteile."
        case .grouped: "Projekte stehen pro Monat nebeneinander."
        case .table: "Monatssummen und Projektwerte zum Nachlesen."
        case .timeline: "Zeigt Beginn und Ende jeder Zustandsphase."
        case .matrix: "Ein Feld pro Stunde. Der kritischste Zustand zählt."
        case .duration: "Summiert die Zeit je Zustand für jeden Dienst."
        }
    }
}

struct SeriesInfo: Identifiable {
    let name: String
    let ink: ChartInk
    var color: Color { ink.color }
    var id: String { name }
}

struct TrendPoint: Identifiable {
    let hour: Int
    let value: Double
    let series: String
    var id: String { "\(series)-\(hour)" }
}

struct CostMonth: Identifiable {
    let id: Int
    let label: String
    let amounts: [Double]
    var total: Double { amounts.reduce(0, +) }
}

enum ServiceState: String, CaseIterable, Identifiable {
    case running = "Läuft"
    case degraded = "Warnung"
    case offline = "Ausfall"

    var id: String { rawValue }
    var severity: Int {
        switch self {
        case .running: 0
        case .degraded: 1
        case .offline: 2
        }
    }

    var color: Color {
        switch self {
        case .running: LabColor.mint
        case .degraded: LabColor.amber
        case .offline: LabColor.coral
        }
    }

    var glyph: String {
        switch self {
        case .running: ""
        case .degraded: "!"
        case .offline: "×"
        }
    }
}

struct StatusSpan: Identifiable {
    let service: String
    let start: Double
    let end: Double
    let state: ServiceState
    var id: String { "\(service)-\(start)" }
}

struct StatusCell: Identifiable {
    let service: String
    let hour: Int
    let state: ServiceState
    var id: String { "\(service)-\(hour)" }
}

struct StatusDuration: Identifiable {
    let service: String
    let start: Double
    let end: Double
    let state: ServiceState
    var id: String { "\(service)-\(state.id)" }
}

struct SummaryValue: Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

enum LabData {
    static let rooms = [
        SeriesInfo(name: "Wohnzimmer", ink: .mint),
        SeriesInfo(name: "Schlafzimmer", ink: .violet),
        SeriesInfo(name: "Bad", ink: .amber)
    ]
    static let solar = [SeriesInfo(name: "PV-Leistung", ink: .mint)]
    static let projects = [
        SeriesInfo(name: "Smart Home", ink: .mint),
        SeriesInfo(name: "Monitoring", ink: .violet),
        SeriesInfo(name: "Andere", ink: .amber)
    ]
    static let services = ["Telegraf", "Backup", "Sync", "Webserver"]

    static func trends(for scenario: Scenario, range: Int) -> [TrendPoint] {
        let hours = (48 - range)..<48
        if scenario == .solar {
            return hours.map { hour in
                let light = max(0, sin((Double(hour % 24) - 6.5) * .pi / 12))
                let clouds = 0.79 + 0.17 * sin(Double(hour) * 1.21) + 0.06 * cos(Double(hour) * 2.19)
                return TrendPoint(hour: hour, value: (light * clouds * (hour < 24 ? 660 : 770)).rounded(), series: solar[0].name)
            }
        }
        return rooms.enumerated().flatMap { index, room in
            hours.map { hour in
                let angle = Double(hour % 24) * .pi / 12
                let base = [21.0, 19.5, 21.3][index]
                let swing = [0.87, 0.62, 1.02][index]
                let drift = sin((Double(hour) + Double(index) * 3) * 0.88) * 0.17
                let heat = index == 2 ? max(0, sin(angle + 0.3)) * 0.95 : 0
                let value = base - cos(angle - Double(index) * 0.44) * swing + drift + heat
                return TrendPoint(hour: hour, value: (value * 10).rounded() / 10, series: room.name)
            }
        }
    }

    static func costMonths(range: Int) -> [CostMonth] {
        let labels = ["Jan", "Feb", "Mär", "Apr", "Mai", "Jun", "Jul", "Aug", "Sep", "Okt", "Nov", "Dez"]
        let amounts: [[Double]] = [
            [6.8, 3.2, 1.5], [8.4, 3.9, 2.1], [6.3, 5.2, 1.6], [9.6, 4.7, 2.0],
            [8.8, 5.7, 2.8], [12.4, 5.1, 2.3], [9.8, 5.6, 3.2], [12.6, 7.4, 3.1],
            [10.4, 9.2, 2.6], [16.2, 6.5, 4.3], [12.5, 10.1, 3.0], [17.5, 8.6, 3.8]
        ]
        return ((12 - range)..<12).map { .init(id: $0, label: labels[$0], amounts: amounts[$0]) }
    }

    static func statusSpans(range: Int) -> [StatusSpan] {
        let schedule: [[(Double, ServiceState)]] = [
            [(0, .running), (3, .degraded), (5, .running), (13.5, .offline), (15, .running), (21.5, .degraded), (23, .running)],
            [(0, .running), (8.5, .offline), (10.2, .degraded), (11, .running), (18.2, .degraded), (20, .running)],
            [(0, .running), (7.5, .degraded), (8, .running), (16, .degraded), (17.7, .running), (21, .offline), (22, .running)],
            [(0, .running), (1.5, .degraded), (3.1, .running), (11.4, .offline), (12, .running), (22.5, .degraded), (23.3, .running)]
        ]
        let first = Double(24 - range)
        return zip(services, schedule).flatMap { service, phases in
            phases.enumerated().compactMap { index, phase in
                let start = max(first, phase.0)
                let end = index + 1 < phases.count ? phases[index + 1].0 : 24
                guard start < end else { return nil }
                return StatusSpan(service: service, start: start, end: end, state: phase.1)
            }
        }
    }

    static func statusCells(range: Int, spans: [StatusSpan]) -> [StatusCell] {
        services.flatMap { service in
            ((24 - range)..<24).map { hour in
                let state = spans
                    .filter { $0.service == service && $0.start < Double(hour + 1) && $0.end > Double(hour) }
                    .map(\.state)
                    .max { $0.severity < $1.severity } ?? .running
                return StatusCell(service: service, hour: hour, state: state)
            }
        }
    }

    static func statusDurations(spans: [StatusSpan]) -> [StatusDuration] {
        services.flatMap { service in
            var start = 0.0
            return ServiceState.allCases.compactMap { state -> StatusDuration? in
                let duration = spans
                    .filter { $0.service == service && $0.state == state }
                    .reduce(0) { $0 + $1.end - $1.start }
                guard duration > 0 else { return nil }
                defer { start += duration }
                return StatusDuration(service: service, start: start, end: start + duration, state: state)
            }
        }
    }

    static func summary(for scenario: Scenario, range: LabRange) -> [SummaryValue] {
        switch scenario {
        case .climate:
            let points = trends(for: scenario, range: range.count)
            return rooms.map { room in
                let last = points.last { $0.series == room.name }?.value ?? 0
                return .init(label: room.name + " · zuletzt", value: number(last, digits: 1) + " °C")
            }
        case .solar:
            let values = trends(for: scenario, range: range.count).map(\.value)
            return [
                .init(label: "Höchstes Stundenmittel", value: number(values.max() ?? 0) + " W"),
                .init(label: "Geschätzter Ertrag", value: number(values.reduce(0, +) / 1000, digits: 2) + " kWh"),
                .init(label: "Stunden mit Erzeugung", value: "\(values.filter { $0 > 0 }.count) Std.")
            ]
        case .costs:
            let months = costMonths(range: range.count)
            let sum = months.reduce(0) { $0 + $1.total }
            return [
                .init(label: "Gesamt im Zeitraum", value: money(sum)),
                .init(label: "Ø pro Monat", value: money(sum / Double(months.count))),
                .init(label: "Teuerster Monat", value: months.max { $0.total < $1.total }?.label ?? "–")
            ]
        case .services:
            let spans = statusSpans(range: range.count)
            let incidents = spans.filter { $0.state == .offline }
            let offlineHours = incidents.reduce(0) { $0 + $1.end - $1.start }
            return [
                .init(label: "Dienste", value: "\(services.count)"),
                .init(label: "Ausfallphasen", value: "\(incidents.count)"),
                .init(label: "Ausfallzeit über alle Dienste", value: number(offlineHours, digits: 1) + " Std.")
            ]
        }
    }

    static func number(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "de_DE")))
    }

    static func money(_ value: Double) -> String { number(value, digits: 2) + " $" }

    static func clock(_ hour: Int) -> String { "\(String(format: "%02d", hour % 24)):00" }

    static func timeLabel(_ hour: Int, range: Int) -> String {
        if hour == 48 { return "24:00" }
        guard range == 48, hour == 0 || hour == 24 else { return clock(hour) }
        return hour == 0 ? "Tag 1" : "Tag 2"
    }
}

import SwiftUI

struct TrendCursorState: Equatable {
    private struct Hover: Equatable {
        let hour: Int
        let source: UUID
    }

    private(set) var pinnedHour: Int?
    private var hover: Hover?

    var visibleHour: Int? { hover?.hour ?? pinnedHour }
    var isPreviewing: Bool { hover != nil }

    mutating func pin(_ hour: Int?) {
        pinnedHour = hour
        hover = nil
    }

    mutating func preview(_ hour: Int?, from source: UUID) {
        if let hour {
            hover = Hover(hour: hour, source: source)
        } else if hover?.source == source {
            hover = nil
        }
    }

    mutating func clearPreview() {
        hover = nil
    }
}

struct TrendPlotInteraction: ViewModifier {
    @Binding var cursor: TrendCursorState
    let hourAt: (CGPoint) -> Int?
    var allowsDragging = true
    @State private var hoverSource = UUID()

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let movement = gesture.translation
                        guard abs(movement.height) < 10 || abs(movement.width) >= abs(movement.height),
                              let hour = hourAt(gesture.location) else { return }
                        if cursor.pinnedHour != hour || cursor.visibleHour != hour {
                            cursor.pin(hour)
                        }
                    },
                including: allowsDragging ? .all : .none
            )
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { tap in
                        if let hour = hourAt(tap.location) { cursor.pin(hour) }
                    },
                including: allowsDragging ? .none : .all
            )
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let location):
                    showPreview(hourAt(location))
                case .ended:
                    showPreview(nil)
                @unknown default:
                    showPreview(nil)
                }
            }
            .onDisappear {
                showPreview(nil)
            }
            .accessibilityHidden(true)
    }

    private func showPreview(_ hour: Int?) {
        let previous = cursor
        var updated = previous
        updated.preview(hour, from: hoverSource)
        if updated != previous {
            cursor = updated
        }
    }
}

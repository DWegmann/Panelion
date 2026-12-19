import QuartzCore
import SwiftUI
#if os(iOS)
import UIKit
private typealias LayerViewRepresentable = UIViewRepresentable
private typealias PlatformColor = UIColor
#elseif os(macOS)
import AppKit
private typealias LayerViewRepresentable = NSViewRepresentable
private typealias PlatformColor = NSColor
#endif

struct LayerTrendView: LayerViewRepresentable {
    let drawing: TrendDrawing
    var panelID: Int? = nil

    func makeCoordinator() -> PlotLayers { PlotLayers() }

    #if os(iOS)
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.layer.addSublayer(context.coordinator.root)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.update(drawing, displayScale: context.environment.displayScale, panelID: panelID)
    }
    #elseif os(macOS)
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(context.coordinator.root)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.update(drawing, displayScale: context.environment.displayScale, panelID: panelID)
    }
    #endif

    @MainActor
    final class PlotLayers {
        let root = CALayer()
        private let plotLayer = CALayer()
        private let cursorLayer = CALayer()
        private var previous: TrendDrawing?
        private var previousDisplayScale: CGFloat?

        init() {
            root.masksToBounds = true
            root.addSublayer(plotLayer)
            root.addSublayer(cursorLayer)
        }

        func update(_ drawing: TrendDrawing, displayScale: CGFloat, panelID: Int? = nil) {
            GrafanaRenderSignposts.measure("Update chart layers", panelID: panelID) {
                apply(drawing, displayScale: displayScale)
            }
        }

        private func apply(_ drawing: TrendDrawing, displayScale: CGFloat) {
            guard drawing != previous || displayScale != previousDisplayScale else { return }
            let bounds = CGRect(x: 0, y: 0, width: drawing.width, height: drawing.height)
            let geometryChanged = drawing.width != previous?.width || drawing.height != previous?.height
            let scaleChanged = displayScale != previousDisplayScale

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            root.frame = bounds
            plotLayer.frame = bounds
            cursorLayer.frame = bounds
            let typographyChanged = drawing.labelFont != previous?.labelFont || drawing.labelInk != previous?.labelInk
            if geometryChanged || scaleChanged || typographyChanged || drawing.plot != previous?.plot {
                plotLayer.sublayers = layers(for: drawing.plot, in: bounds, displayScale: displayScale, drawing: drawing)
            }
            if geometryChanged || scaleChanged || typographyChanged || drawing.cursor != previous?.cursor {
                cursorLayer.sublayers = layers(for: drawing.cursor, in: bounds, displayScale: displayScale, drawing: drawing)
            }
            CATransaction.commit()

            previous = drawing
            previousDisplayScale = displayScale
        }

        private func layers(for marks: DrawingMarks, in bounds: CGRect, displayScale: CGFloat, drawing: TrendDrawing) -> [CALayer] {
            var layers: [CALayer] = []
            var rectangles: (path: CGMutablePath, ink: ChartInk, opacity: Double, rightEdge: CGFloat)?

            for shape in marks.paths {
                guard let first = shape.points.first else { continue }
                let rectangle = filledRectangle(for: shape, height: bounds.height)
                // Keep overlapping fills in separate layers so their opacity still blends in order.
                if let rectangle, let batch = rectangles, batch.ink == shape.ink,
                   batch.opacity == shape.opacity, batch.rightEdge <= rectangle.minX {
                    batch.path.addRect(rectangle)
                    rectangles?.rightEdge = rectangle.maxX
                    continue
                }
                if let batch = rectangles {
                    layers.append(fill(batch.path, ink: batch.ink, opacity: batch.opacity, in: bounds))
                    rectangles = nil
                }
                if let rectangle {
                    let path = CGMutablePath()
                    path.addRect(rectangle)
                    rectangles = (path, shape.ink, shape.opacity, rectangle.maxX)
                    continue
                }

                let path = CGMutablePath()
                path.move(to: position(first, height: bounds.height))
                for point in shape.points.dropFirst() {
                    path.addLine(to: position(point, height: bounds.height))
                }
                if shape.filled {
                    path.closeSubpath()
                    layers.append(fill(path, ink: shape.ink, opacity: shape.opacity, in: bounds))
                } else {
                    let layer = CAShapeLayer()
                    layer.frame = bounds
                    layer.opacity = Float(shape.opacity)
                    layer.fillColor = nil
                    layer.strokeColor = PlatformColor(shape.ink.color).cgColor
                    layer.lineWidth = shape.width
                    layer.lineCap = .round
                    layer.lineJoin = .round
                    layer.lineDashPattern = shape.dash.map { NSNumber(value: Double($0)) }
                    layer.path = path
                    layers.append(layer)
                }
            }
            if let batch = rectangles {
                layers.append(fill(batch.path, ink: batch.ink, opacity: batch.opacity, in: bounds))
            }

            var dots = CGMutablePath()
            var dotInk: ChartInk?
            for dot in marks.dots {
                if let dotInk, dotInk != dot.ink {
                    layers.append(fill(dots, ink: dotInk, opacity: 1, in: bounds))
                    dots = CGMutablePath()
                }
                dotInk = dot.ink
                let center = position(dot.point, height: bounds.height)
                dots.addEllipse(in: CGRect(
                    x: center.x - dot.radius, y: center.y - dot.radius,
                    width: dot.radius * 2, height: dot.radius * 2
                ))
            }
            if let dotInk {
                layers.append(fill(dots, ink: dotInk, opacity: 1, in: bounds))
            }

            let captionColor = PlatformColor(drawing.labelInk.color)
            let font = drawing.labelFont.native
            for label in marks.labels {
                let text = NSAttributedString(string: label.text, attributes: [
                    .font: font,
                    .foregroundColor: captionColor
                ])
                let size = text.size()
                let layer = CATextLayer()
                layer.string = text
                layer.contentsScale = displayScale
                layer.bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 1, height: ceil(size.height) + 1)
                layer.anchorPoint = switch label.alignment {
                case .left: CGPoint(x: 0, y: 0.5)
                case .right: CGPoint(x: 1, y: 0.5)
                case .center: CGPoint(x: 0.5, y: 0.5)
                }
                layer.position = position(label.point, height: bounds.height)
                #if os(macOS)
                layer.setAffineTransform(CGAffineTransform(rotationAngle: -label.rotation * .pi / 180))
                #else
                layer.setAffineTransform(CGAffineTransform(rotationAngle: label.rotation * .pi / 180))
                #endif
                layers.append(layer)
            }
            return layers
        }

        private func filledRectangle(for shape: DrawingPath, height: CGFloat) -> CGRect? {
            guard shape.filled, shape.points.count == 4 else { return nil }
            let topLeft = shape.points[0]
            let topRight = shape.points[1]
            let bottomRight = shape.points[2]
            let bottomLeft = shape.points[3]
            guard topLeft.x < topRight.x, topLeft.y < bottomLeft.y,
                  topLeft.y == topRight.y, bottomLeft.y == bottomRight.y,
                  topLeft.x == bottomLeft.x, topRight.x == bottomRight.x else { return nil }
            let y = min(position(topLeft, height: height).y, position(bottomLeft, height: height).y)
            return CGRect(x: topLeft.x, y: y, width: topRight.x - topLeft.x, height: bottomLeft.y - topLeft.y)
        }

        private func fill(_ path: CGPath, ink: ChartInk, opacity: Double, in bounds: CGRect) -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.frame = bounds
            layer.opacity = Float(opacity)
            layer.fillColor = PlatformColor(ink.color).cgColor
            layer.path = path
            return layer
        }

        private func position(_ point: DrawingPoint, height: CGFloat) -> CGPoint {
            #if os(macOS)
            CGPoint(x: point.x, y: height - point.y)
            #else
            point.cgPoint
            #endif
        }
    }
}

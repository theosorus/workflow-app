import CoreGraphics

/// Shared by the SwiftUI title bar and the .icns generator. The origin is top left.
enum StudioMark {
    static func paint(in context: CGContext, square: CGRect, applicationIcon: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        let side = min(square.width, square.height)
        context.translateBy(x: square.midX - side / 2, y: square.midY - side / 2)
        context.scaleBy(x: side / 100, y: side / 100)

        let tile = CGMutablePath()
        tile.move(to: CGPoint(x: 50, y: 0))
        // Rotate a smooth corner through each quadrant of the tile.
        for i in 0..<4 {
            var transform = CGAffineTransform(translationX: 50, y: 50).rotated(by: CGFloat(i) * .pi / 2)
            transform = transform.translatedBy(x: -50, y: -50)
            tile.addCurve(to: CGPoint(x: 93, y: 7), control1: CGPoint(x: 74, y: 0), control2: CGPoint(x: 85.5, y: 0), transform: transform)
            tile.addCurve(to: CGPoint(x: 100, y: 50), control1: CGPoint(x: 100, y: 14.5), control2: CGPoint(x: 100, y: 26), transform: transform)
        }
        tile.closeSubpath()

        let ink = CGColor(srgbRed: 0.059, green: 0.071, blue: 0.145, alpha: 1)
        let violet = CGColor(srgbRed: 0.78, green: 0.68, blue: 1, alpha: 1)
        let blue = CGColor(srgbRed: 0.60, green: 0.75, blue: 1, alpha: 1)
        let sky = CGColor(srgbRed: 0.42, green: 0.88, blue: 1, alpha: 1)
        let colors = CGColorSpace(name: CGColorSpace.sRGB)!
        let fill = CGGradient(colorsSpace: colors, colors: [violet, blue, sky] as CFArray, locations: [0, 0.54, 1])!
        if applicationIcon {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -side * 0.025), blur: side * 0.037,
                              color: CGColor(gray: 0, alpha: 0.30))
            context.setFillColor(ink)
            context.addPath(tile)
            context.fillPath()
            context.restoreGState()
        }
        context.addPath(tile)
        context.clip()
        context.drawLinearGradient(fill, start: .zero, end: CGPoint(x: 87, y: 100), options: .drawsAfterEndLocation)
        if applicationIcon {
            let gloss = [CGColor(gray: 1, alpha: 0.4), CGColor(gray: 1, alpha: 0)]
            let light = CGGradient(colorsSpace: colors, colors: gloss as CFArray, locations: [0, 1])!
            let origin = CGPoint(x: 22, y: -10)
            context.drawRadialGradient(light, startCenter: origin, startRadius: 0,
                                       endCenter: origin, endRadius: 90, options: [])
            context.addPath(tile)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.38))
            context.setLineWidth(2)
            context.strokePath()
        }

        context.setStrokeColor(ink)
        context.setFillColor(ink)
        context.setLineWidth(6)
        context.setLineCap(.round)
        let left = CGPoint(x: 20, y: 50), right = CGPoint(x: 80, y: 50)
        let branches = [CGPoint(x: 50, y: 25), CGPoint(x: 50, y: 75)]
        for mid in branches {
            context.move(to: left)
            context.addCurve(to: mid, control1: CGPoint(x: 32, y: 50), control2: CGPoint(x: 32, y: mid.y))
            context.addCurve(to: right, control1: CGPoint(x: 68, y: mid.y), control2: CGPoint(x: 68, y: 50))
            context.strokePath()
        }
        for node in [left, right] + branches {
            context.fillEllipse(in: CGRect(x: node.x - 8.2, y: node.y - 8.2, width: 16.4, height: 16.4))
        }

        // The same four-point sparkle identifies the agents on the graph.
        context.move(to: CGPoint(x: 50, y: 38))
        context.addCurve(to: CGPoint(x: 62, y: 50), control1: CGPoint(x: 52, y: 47), control2: CGPoint(x: 53, y: 48))
        context.addCurve(to: CGPoint(x: 50, y: 62), control1: CGPoint(x: 53, y: 52), control2: CGPoint(x: 52, y: 53))
        context.addCurve(to: CGPoint(x: 38, y: 50), control1: CGPoint(x: 48, y: 53), control2: CGPoint(x: 47, y: 52))
        context.addCurve(to: CGPoint(x: 50, y: 38), control1: CGPoint(x: 47, y: 48), control2: CGPoint(x: 48, y: 47))
        context.fillPath()
    }
}

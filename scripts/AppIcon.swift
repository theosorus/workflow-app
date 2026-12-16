import AppKit
import CoreGraphics
import Foundation

func icon(size: Int) -> Data {
    let canvas = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    canvas.scaleBy(x: CGFloat(size) / 1_024, y: CGFloat(size) / 1_024)
    let ink = CGColor(red: 0.075, green: 0.11, blue: 0.15, alpha: 1)
    let outline = CGColor(red: 0.19, green: 0.28, blue: 0.34, alpha: 1)
    let mint = CGColor(red: 0.56, green: 0.92, blue: 0.77, alpha: 1)
    let violet = CGColor(red: 0.72, green: 0.68, blue: 0.96, alpha: 1)
    let rect = CGRect(x: 76, y: 76, width: 872, height: 872)
    let background = CGPath(roundedRect: rect, cornerWidth: 194, cornerHeight: 194, transform: nil)
    canvas.setFillColor(ink)
    canvas.addPath(background)
    canvas.fillPath()
    canvas.setStrokeColor(outline)
    canvas.setLineWidth(8)
    canvas.addPath(background)
    canvas.strokePath()

    let top = CGPoint(x: 512, y: 741)
    let left = CGPoint(x: 335, y: 493)
    let right = CGPoint(x: 689, y: 493)
    let bottom = CGPoint(x: 512, y: 275)
    canvas.setLineWidth(28)
    canvas.setLineCap(.round)
    canvas.setLineJoin(.round)
    canvas.setStrokeColor(mint)
    canvas.addLines(between: [left, CGPoint(x: 335, y: 617), CGPoint(x: 689, y: 617), right])
    canvas.move(to: top)
    canvas.addLine(to: CGPoint(x: 512, y: 617))
    canvas.strokePath()
    canvas.setStrokeColor(violet)
    canvas.addLines(between: [left, CGPoint(x: 335, y: 377), CGPoint(x: 689, y: 377), right])
    canvas.move(to: CGPoint(x: 512, y: 377))
    canvas.addLine(to: bottom)
    canvas.strokePath()

    for (point, color) in [(top, mint), (left, mint), (right, mint), (bottom, violet)] {
        let frame = CGRect(x: point.x - 56, y: point.y - 56, width: 112, height: 112)
        canvas.setFillColor(ink)
        canvas.fillEllipse(in: frame)
        canvas.setStrokeColor(color)
        canvas.setLineWidth(24)
        canvas.strokeEllipse(in: frame)
    }
    return NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:])!
}

func word(_ value: Int) -> Data {
    var integer = UInt32(value).bigEndian
    return withUnsafeBytes(of: &integer) { Data($0) }
}

var chunks = Data()
for (type, size) in [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256),
                     ("ic09", 512), ("ic10", 1_024), ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)] {
    let png = icon(size: size)
    chunks.append(Data(type.utf8))
    chunks.append(word(png.count + 8))
    chunks.append(png)
}

var file = Data("icns".utf8)
file.append(word(chunks.count + 8))
file.append(chunks)
try file.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

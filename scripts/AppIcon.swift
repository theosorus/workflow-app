import AppKit
import CoreGraphics
import Foundation

func icon(size: Int) -> Data {
    let canvas = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let edge = CGFloat(size)
    canvas.translateBy(x: 0, y: edge)
    canvas.scaleBy(x: 1, y: -1)
    let inset = (edge * 100 / 1_024).rounded()
    let square = CGRect(x: 0, y: 0, width: edge, height: edge).insetBy(dx: inset, dy: inset)
    StudioMark.paint(in: canvas, square: square, applicationIcon: true)
    return NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:])!
}

@main
struct IconGenerator {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in 1...2 {
                let filename = "icon_\(size)x\(size)" + (scale == 1 ? ".png" : "@2x.png")
                try icon(size: size * scale).write(to: directory.appendingPathComponent(filename))
            }
        }
    }
}

import AppKit
import Foundation
import Vision

// Usage: swift ocr.swift image.png... ; prints "file<TAB>line" for each recognized text line.
for path in CommandLine.arguments.dropFirst() {
    guard let image = NSImage(contentsOfFile: path),
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        FileHandle.standardError.write(Data("illisible: \(path)\n".utf8))
        continue
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["fr-FR", "en-US"]
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: cgImage).perform([request])
    let name = URL(fileURLWithPath: path).lastPathComponent
    for observation in request.results ?? [] {
        if let text = observation.topCandidates(1).first?.string { print("\(name)\t\(text)") }
    }
}

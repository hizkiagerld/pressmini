import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

private let dpi = 300.0
private let pageWidth = 2_480
private let pageHeight = 3_508

private let samples = [
    (points: 8.0, text: "REGISTRASI PM-482761 / 2026"),
    (points: 6.0, text: "REFERENSI MN-736204 / 14-08-2026"),
    (points: 5.0, text: "VERIFIKASI KT-584392 / 07-11-2026"),
]

private enum CheckError: LocalizedError {
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .failed(let message): message
        }
    }
}

private func makeScan(at url: URL) throws {
    guard let page = CGContext(
        data: nil, width: pageWidth, height: pageHeight, bitsPerComponent: 8,
        bytesPerRow: pageWidth, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue
    ), let buffer = page.data?.assumingMemoryBound(to: UInt8.self) else {
        throw CheckError.failed("Could not allocate the scan.")
    }
    // Reproduce subtle scanner grain so the input exercises JPEG compression.
    var random: UInt32 = 2026
    for index in 0..<(page.bytesPerRow * pageHeight) {
        random = 1_664_525 &* random &+ 1_013_904_223
        buffer[index] = 230 + UInt8((random >> 24) % 25)
    }

    func draw(_ text: String, points: Double, x: CGFloat, y: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String):
                CTFontCreateWithName("Helvetica" as CFString, points * dpi / 72, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                CGColor(gray: 0.14, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        page.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, page)
    }

    page.setStrokeColor(CGColor(gray: 0.32, alpha: 1))
    page.setLineWidth(4)
    page.stroke(CGRect(x: 150, y: 160, width: 2_180, height: 3_190))
    draw("DOKUMEN UJI PRESSMINI", points: 22, x: 260, y: 3_075)
    draw("LEMBAR SIMULASI LAMPIRAN LAMARAN", points: 12, x: 260, y: 2_960)
    draw("Pemohon: Contoh Fiktif", points: 10, x: 260, y: 2_770)
    draw("Status: Data sintetis untuk uji keterbacaan", points: 10, x: 260, y: 2_680)

    for number in 1...18 {
        let baseline = CGFloat(2_530 - number * 72)
        page.stroke(CGRect(x: 260, y: baseline - 20, width: 1_950, height: 72))
        draw("Lampiran \(number)     Salinan dokumen untuk verifikasi administrasi", points: 9, x: 285, y: baseline)
    }
    for (index, sample) in samples.enumerated() {
        draw(sample.text, points: sample.points, x: 260, y: CGFloat(650 - index * 68))
    }
    guard let image = page.makeImage(),
          let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
          ) else { throw CheckError.failed("Could not create the scan JPEG.") }
    let properties = [
        kCGImageDestinationLossyCompressionQuality: 1.0,
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi,
    ] as CFDictionary
    CGImageDestinationAddImage(destination, image, properties)
    guard CGImageDestinationFinalize(destination) else {
        throw CheckError.failed("Could not save the scan JPEG.")
    }
}

private func checkScan(at url: URL) throws -> Bool {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(url: url).perform([request])
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }

    print(url.lastPathComponent)
    var passed = true
    for sample in samples {
        let match = lines.contains(sample.text)
        print("  \(Int(sample.points)) pt | \(match ? "exact match" : "not found") | \(sample.text)")
        passed = passed && match
    }
    if !passed {
        print("  OCR text: \(lines.joined(separator: " | "))")
    }
    return passed
}

let arguments = CommandLine.arguments
do {
    switch arguments.dropFirst().first {
    case "make" where arguments.count == 3:
        try makeScan(at: URL(fileURLWithPath: arguments[2]))
    case "check" where arguments.count >= 3:
        var passed = true
        for path in arguments.dropFirst(2) {
            let matches = try checkScan(at: URL(fileURLWithPath: path))
            passed = passed && matches
        }
        if !passed { exit(1) }
    default:
        throw CheckError.failed("Usage: check-scan make <scan.jpg> | check-scan check <scan.jpg> [...]")
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}

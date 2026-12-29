import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
@MainActor
struct FinderBatchTests {
    static func main() async throws {
        try checkActivationRule()
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }

        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8,
            samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        )!
        let jpeg = image.representation(using: .jpeg, properties: [:])!
        let urls = try (1...51).map { index in
            let url = directory.appendingPathComponent("Photo \(index).JPEG")
            try jpeg.write(to: url)
            return url
        }

        // No valid PDF reaches the engine in these tests.
        let engine = directory.appendingPathComponent("Unused")
        do {
            _ = try await FinderCompression.run(urls, engine: engine) { _ in preconditionFailure() }
            preconditionFailure("Accepted an oversized selection")
        } catch {
            precondition(error.localizedDescription == CompressionBatch.limitMessage)
        }
        let initial = try manager.contentsOfDirectory(atPath: directory.path)
        precondition(initial.count == 51)

        var updates: [FinderCompression.Progress] = []
        let batch = try await FinderCompression.run(
            Array(urls.prefix(50)), engine: engine, onProgress: { updates.append($0) }
        ) { _ in preconditionFailure() }
        precondition(batch.saved == 50 && !batch.hasFailures)
        precondition(updates.map(\.percent) == Array(stride(from: 0, through: 100, by: 2)))
        precondition(updates.dropLast().allSatisfy { !$0.isFinished } && updates.last!.isFinished)
        for index in 1...50 {
            let copy = directory.appendingPathComponent("Photo \(index)_compressed.JPEG")
            precondition(batch.savedURLs.contains(copy))
            let saved = try Data(contentsOf: copy)
            precondition(saved == jpeg)
        }

        let other = directory.appendingPathComponent("Other", isDirectory: true)
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        let second = other.appendingPathComponent(urls[0].lastPathComponent)
        try jpeg.write(to: second)
        let oversized = directory.appendingPathComponent("Large.pdf")
        try Data(count: CompressionFile.Format.pdf.inputByteLimit + 1).write(to: oversized)
        let invalid = directory.appendingPathComponent("Broken.jpg")
        try Data("not an image".utf8).write(to: invalid)

        var warnings: [FinderCompression.SizeWarning] = []
        let single = try await FinderCompression.run(
            [oversized], engine: engine, onProgress: { _ in preconditionFailure("No eligible files") }
        ) { warnings.append($0) }
        precondition(single.skipped == 1 && !single.hasFailures && single.saved == 0)
        precondition(warnings.count == 1 && warnings[0].title == "One PDF exceeds the 10 MB limit")
        precondition(warnings[0].remaining == 0 && warnings[0].detail.contains("Large.pdf"))

        updates = []
        let mixed = try await FinderCompression.run(
            [oversized, urls[0], invalid, second], engine: engine, onProgress: {
                precondition(warnings.count == 2)
                updates.append($0)
            }
        ) {
            precondition(!manager.fileExists(atPath: other.appendingPathComponent("Photo 1_compressed.JPEG").path))
            warnings.append($0)
        }
        precondition(warnings.count == 2 && warnings[1].remaining == 3)
        precondition(mixed.saved == 2 && mixed.failures.count == 1 && mixed.skipped == 1)
        precondition(mixed.detail.contains("Broken.jpg"))
        precondition(Set(mixed.savedURLs) == [
            directory.appendingPathComponent("Photo 1 (2)_compressed.JPEG"),
            other.appendingPathComponent("Photo 1_compressed.JPEG"),
        ])
        precondition(updates.count == 4 && updates.first!.percent == 0)
        precondition(updates.last!.percent == 50 && updates.last!.isFinished)
        precondition(updates.last!.failed == 1 && updates.last!.skipped == 1)

        updates = []
        let missing = try await FinderCompression.run(
            [invalid], engine: engine, unavailable: 1, onProgress: { updates.append($0) }
        ) { _ in preconditionFailure() }
        precondition(missing.savedURLs.isEmpty && missing.hasFailures)
        precondition(updates.map(\.percent) == [0, 0] && updates.last!.isFinished)
        precondition(updates.last!.failed == 2)

        updates = []
        let one = try await FinderCompression.run(
            [urls[1]], engine: engine, onProgress: { updates.append($0) }
        ) { _ in preconditionFailure() }
        precondition(one.savedURLs == [directory.appendingPathComponent("Photo 2 (2)_compressed.JPEG")])
        precondition(updates.map(\.percent) == [0, 100] && updates.last!.isFinished)

        let atLimit = directory.appendingPathComponent("Exactly.pdf")
        try Data(count: CompressionFile.Format.pdf.inputByteLimit).write(to: atLimit)
        let boundary = try await FinderCompression.run([atLimit], engine: engine) { _ in preconditionFailure() }
        precondition(boundary.skipped == 0 && boundary.failures.count == 1)
        let names = try manager.contentsOfDirectory(atPath: directory.path)
        precondition(names.contains("Photo 1 (2)_compressed.JPEG"))
        precondition(!names.contains("Large_compressed.pdf") && !names.contains("Broken_compressed.jpg"))
        let otherCopy = try Data(contentsOf: other.appendingPathComponent("Photo 1_compressed.JPEG"))
        precondition(otherCopy == jpeg)
        let enginePath = CommandLine.arguments.dropFirst().first ?? "build/PressMini PDF.app/Contents/Resources/Engine"
        try await checkMixedPNG(directory: directory, jpeg: urls[0], engine: URL(fileURLWithPath: enginePath))
        print("Finder activation, selection limits, progress, partial failures and output paths passed.")
    }

    private static func checkMixedPNG(directory: URL, jpeg: URL, engine: URL) async throws {
        let png = directory.appendingPathComponent("Transparent.png")
        let oversized = directory.appendingPathComponent("Oversized.png")
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 900, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bitmapFormat: .alphaNonpremultiplied, bytesPerRow: 0, bitsPerPixel: 0
        )!
        let pixels = bitmap.bitmapData!
        var state: UInt32 = 1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let index = y * bitmap.bytesPerRow + x * 4
                for channel in 0..<3 {
                    state = 1_664_525 &* state &+ 1_013_904_223
                    pixels[index + channel] = UInt8(truncatingIfNeeded: state >> 24)
                }
                pixels[index + 3] = x < 80 ? 0 : 128
            }
        }
        let original = bitmap.representation(using: .png, properties: [:])!
        precondition(original.count >= CompressionFile.byteLimit)
        try original.write(to: png)
        try Data(count: CompressionFile.Format.png.inputByteLimit + 1).write(to: oversized)

        let summary = try await FinderCompression.run([png, jpeg, oversized], engine: engine) {
            precondition($0.title == "One PNG exceeds the 20 MB limit")
        }
        precondition(summary.saved == 2 && summary.skipped == 1 && !summary.hasFailures, summary.detail)
        let copy = directory.appendingPathComponent("Transparent_compressed.png")
        let data = try Data(contentsOf: copy)
        precondition(data.count < CompressionFile.byteLimit)
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        precondition(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        precondition(image.alphaInfo != .none && image.alphaInfo != .noneSkipFirst && image.alphaInfo != .noneSkipLast)
        let originalAfter = try Data(contentsOf: png)
        precondition(original == originalAfter)
    }

    private static func checkActivationRule() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "macos/FinderAction/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as! NSDictionary
        let path = "NSExtension.NSExtensionAttributes.NSExtensionActivationRule"
        let rule = NSPredicate(format: info.value(forKeyPath: path) as! String)
        func accepts(_ groups: [[String]]) -> Bool {
            let items = groups.map { types in
                ["attachments": types.map { type in
                    ["registeredTypeIdentifiers": type == "public.file-url" ? [type] : [type, "public.file-url"]]
                }]
            }
            return rule.evaluate(with: ["extensionItems": items])
        }
        precondition(accepts([["com.adobe.pdf"]]))
        precondition(accepts([["com.adobe.pdf", "public.jpeg", "public.png"]]))
        precondition(accepts([["public.jpeg"], ["com.adobe.pdf"]]))
        let selection = NSExtensionItem()
        selection.attachments = ["Report.pdf", "Photo.jpeg"].map {
            NSItemProvider(object: URL(fileURLWithPath: $0) as NSURL)
        }
        precondition(rule.evaluate(with: ["extensionItems": [selection]]))
        precondition(accepts([["public.file-url"], ["com.adobe.pdf"]]))
        precondition(!accepts([]) && !accepts([[]]))
        precondition(!accepts([["public.jpeg", "com.compuserve.gif"]]))
    }
}

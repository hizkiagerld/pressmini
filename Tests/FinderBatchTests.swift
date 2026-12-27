import AppKit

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

        let batch = try await FinderCompression.run(Array(urls.prefix(50)), engine: engine) { _ in preconditionFailure() }
        precondition(batch.saved == 50 && !batch.hasFailures)
        for index in 1...50 {
            let copy = directory.appendingPathComponent("Photo \(index)_compressed.JPEG")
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
        let single = try await FinderCompression.run([oversized], engine: engine) { warnings.append($0) }
        precondition(single.skipped == 1 && !single.hasFailures && single.saved == 0)
        precondition(warnings.count == 1 && warnings[0].title == "One PDF exceeds the 10 MB limit")
        precondition(warnings[0].remaining == 0 && warnings[0].detail.contains("Large.pdf"))

        let mixed = try await FinderCompression.run([oversized, urls[0], invalid, second], engine: engine) {
            precondition(!manager.fileExists(atPath: other.appendingPathComponent("Photo 1_compressed.JPEG").path))
            warnings.append($0)
        }
        precondition(warnings.count == 2 && warnings[1].remaining == 3)
        precondition(mixed.saved == 2 && mixed.failures.count == 1 && mixed.skipped == 1)
        precondition(mixed.detail.contains("Broken.jpg"))

        let atLimit = directory.appendingPathComponent("Exactly.pdf")
        try Data(count: CompressionFile.Format.pdf.inputByteLimit).write(to: atLimit)
        let boundary = try await FinderCompression.run([atLimit], engine: engine) { _ in preconditionFailure() }
        precondition(boundary.skipped == 0 && boundary.failures.count == 1)
        let names = try manager.contentsOfDirectory(atPath: directory.path)
        precondition(names.contains("Photo 1 (2)_compressed.JPEG"))
        precondition(!names.contains("Large_compressed.pdf") && !names.contains("Broken_compressed.jpg"))
        let otherCopy = try Data(contentsOf: other.appendingPathComponent("Photo 1_compressed.JPEG"))
        precondition(otherCopy == jpeg)
        print("Finder activation, selection limits, partial failures and output paths passed.")
    }

    private static func checkActivationRule() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "FinderAction/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as! NSDictionary
        let path = "NSExtension.NSExtensionAttributes.NSExtensionActivationRule"
        let rule = NSPredicate(format: info.value(forKeyPath: path) as! String)
        func accepts(_ groups: [[String]]) -> Bool {
            let items = groups.map { types in
                ["attachments": types.map { ["registeredTypeIdentifiers": [$0, "public.file-url"]] }]
            }
            return rule.evaluate(with: ["extensionItems": items])
        }
        precondition(accepts([["com.adobe.pdf"]]))
        precondition(accepts([["com.adobe.pdf", "public.jpeg"]]))
        precondition(accepts([["public.jpeg"], ["com.adobe.pdf"]]))
        let selection = NSExtensionItem()
        selection.attachments = ["Report.pdf", "Photo.jpeg"].map {
            NSItemProvider(object: URL(fileURLWithPath: $0) as NSURL)
        }
        precondition(rule.evaluate(with: ["extensionItems": [selection]]))
        precondition(accepts([["public.file-url"], ["com.adobe.pdf"]]))
        precondition(!accepts([]) && !accepts([[]]))
        precondition(!accepts([["public.jpeg", "public.png"]]))
    }
}

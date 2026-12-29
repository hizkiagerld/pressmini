import AppKit

struct CompressionSelection: Sendable {
    private static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
    ]

    private(set) var files: [(file: CompressionFile, size: Int?)] = []
    private(set) var isBatch: Bool
    private(set) var underLimitCount = 0
    private var unsupportedCount = 0
    private var unreadableFolders = 0

    var exceedsFileLimit: Bool { files.count + underLimitCount > CompressionBatch.maximumFileCount }

    init(urls: [URL]) {
        isBatch = urls.count > 1
        var seen: Set<URL> = []
        for url in urls {
            guard !Task.isCancelled, !exceedsFileLimit else { return }
            let values = Self.values(for: url)
            if values?.isDirectory == true && values?.isPackage != true {
                isBatch = true
                do {
                    let children = try FileManager.default.contentsOfDirectory(
                        at: url, includingPropertiesForKeys: Array(Self.resourceKeys), options: [.skipsHiddenFiles]
                    )
                    for child in children {
                        guard !Task.isCancelled, !exceedsFileLimit else { return }
                        addFile(child, values: Self.values(for: child), seen: &seen, countUnsupported: false)
                    }
                } catch {
                    unreadableFolders += 1
                }
            } else {
                addFile(url, values: values, seen: &seen, countUnsupported: true)
            }
        }
    }

    var feedback: String? {
        var messages: [String] = []
        if underLimitCount > 0 && files.isEmpty {
            messages.append(Self.underLimitMessage(for: underLimitCount))
        }
        if unsupportedCount > 0 {
            messages.append(unsupportedCount == 1 ? "1 unavailable or unsupported file skipped." : "\(unsupportedCount) unavailable or unsupported files skipped.")
        }
        if unreadableFolders > 0 {
            messages.append(unreadableFolders == 1 ? "1 folder could not be opened." : "\(unreadableFolders) folders could not be opened.")
        }
        if messages.isEmpty {
            return files.isEmpty ? "No PDFs, JPEGs, or PNGs found in the selected folders." : nil
        }
        return messages.joined(separator: " ")
    }

    static func canChoose(_ url: URL) -> Bool {
        guard let values = values(for: url) else { return false }
        if values.isDirectory == true { return values.isPackage != true }
        return values.isRegularFile == true && !isUnderLimit(values.fileSize) && CompressionFile(url) != nil
    }

    static func underLimitMessage(for count: Int) -> String {
        count == 1 ? "Your selected file is already under 1 MB." : "\(count) selected files are already under 1 MB."
    }

    private mutating func addFile(
        _ url: URL, values: URLResourceValues?, seen: inout Set<URL>, countUnsupported: Bool
    ) {
        guard seen.insert(url.standardizedFileURL).inserted else { return }
        guard values?.isRegularFile == true, let file = CompressionFile(url) else {
            if countUnsupported { unsupportedCount += 1 }
            return
        }
        let size = values?.fileSize
        if Self.isUnderLimit(size) {
            underLimitCount += 1
        } else {
            files.append((file, size))
        }
    }

    private static func isUnderLimit(_ size: Int?) -> Bool {
        size.map { $0 < CompressionFile.byteLimit } ?? false
    }

    private static func values(for url: URL) -> URLResourceValues? {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: resourceKeys) else { return nil }
        if values.isSymbolicLink == true {
            return try? url.resolvingSymlinksInPath().resourceValues(forKeys: resourceKeys)
        }
        return values
    }
}

@MainActor
final class CompressionPickerDelegate: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        CompressionSelection.canChoose(url)
    }
}

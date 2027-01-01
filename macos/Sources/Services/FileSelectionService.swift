import Foundation

enum FileSelectionService {
    private static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey
    ]

    static func scan(_ urls: [URL]) -> CompressionSelection {
        var selection = CompressionSelection(isBatch: urls.count > 1)
        var seen: Set<URL> = []
        for url in urls {
            guard !Task.isCancelled, !selection.exceedsFileLimit else { return selection }
            let values = Self.values(for: url)
            if values?.isDirectory == true && values?.isPackage != true {
                selection.isBatch = true
                do {
                    let children = try FileManager.default.contentsOfDirectory(
                        at: url, includingPropertiesForKeys: Array(Self.resourceKeys), options: [.skipsHiddenFiles]
                    )
                    for child in children {
                        guard !Task.isCancelled, !selection.exceedsFileLimit else { return selection }
                        addFile(child, values: Self.values(for: child), to: &selection, seen: &seen, countUnsupported: false)
                    }
                } catch {
                    selection.unreadableFolders += 1
                }
            } else {
                addFile(url, values: values, to: &selection, seen: &seen, countUnsupported: true)
            }
        }
        return selection
    }

    static func canChoose(_ url: URL) -> Bool {
        guard let values = values(for: url) else { return false }
        if values.isDirectory == true { return values.isPackage != true }
        return values.isRegularFile == true && !isUnderLimit(values.fileSize) && CompressionFile(url) != nil
    }

    private static func addFile(
        _ url: URL, values: URLResourceValues?, to selection: inout CompressionSelection,
        seen: inout Set<URL>, countUnsupported: Bool
    ) {
        guard seen.insert(url.standardizedFileURL).inserted else { return }
        guard values?.isRegularFile == true, let file = CompressionFile(url) else {
            if countUnsupported { selection.unsupportedCount += 1 }
            return
        }
        let size = values?.fileSize
        if Self.isUnderLimit(size) {
            selection.underLimitCount += 1
        } else {
            selection.files.append((file, size))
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

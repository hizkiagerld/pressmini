import Darwin
import Foundation

@main
struct CopyPermissionsTests {
    static func main() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }

        try checkBothSavePaths(in: directory, sourceMode: 0o644, expectedMode: 0o600)
        try checkBothSavePaths(in: directory, sourceMode: 0o600, expectedMode: 0o600)
        try checkBothSavePaths(in: directory, sourceMode: 0o440, expectedMode: 0o400)
        try checkOwnerWriteDenial(in: directory)
        try checkBatchDestination(in: directory)
        try await checkConcurrentCopies(in: directory)
        print("Copy permissions tests passed.")
    }

    private static func checkBothSavePaths(in directory: URL, sourceMode: Int, expectedMode: Int) throws {
        let manager = FileManager.default
        let name = "Source-\(sourceMode)"
        let source = directory.appendingPathComponent("\(name).pdf")
        let manual = directory.appendingPathComponent("\(name)-manual.pdf")
        let quickAction = directory.appendingPathComponent("\(name)_compressed.pdf")
        let originalData = Data("original".utf8)
        let compressedData = Data("compressed".utf8)
        try originalData.write(to: source)
        try manager.setAttributes([.posixPermissions: sourceMode], ofItemAtPath: source.path)
        try originalData.write(to: manual)
        try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: manual.path)

        let file = CompressionFile(source)!
        let contents = try FileStorageService.readInput(source, as: .pdf)
        try FileStorageService.saveCopy(contents.replacingData(with: compressedData), from: file, to: manual)
        try FileStorageService.saveCompressedCopy(contents, from: file)

        try checkFile(source, data: originalData, mode: sourceMode)
        try checkFile(manual, data: compressedData, mode: expectedMode)
        try checkFile(quickAction, data: originalData, mode: expectedMode)
    }

    private static func checkOwnerWriteDenial(in directory: URL) throws {
        let source = directory.appendingPathComponent("ACL.pdf")
        let manual = directory.appendingPathComponent("ACL-manual.pdf")
        let quickAction = directory.appendingPathComponent("ACL_compressed.pdf")
        let original = Data("original".utf8)
        try original.write(to: source)
        try original.write(to: manual)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
        try addACL("\(NSUserName()) deny write,append", to: source)
        try addACL("everyone allow read", to: manual)

        let file = CompressionFile(source)!
        let contents = try FileStorageService.readInput(source, as: .pdf)
        try FileStorageService.saveCopy(contents, from: file, to: manual)
        try FileStorageService.saveCompressedCopy(contents, from: file)

        try checkFile(manual, data: original, mode: 0o400)
        try checkFile(quickAction, data: original, mode: 0o400)
        for url in [manual, quickAction] {
            if let acl = acl_get_file(url.path, ACL_TYPE_EXTENDED) {
                defer { acl_free(UnsafeMutableRawPointer(acl)) }
                var entry: acl_entry_t?
                let firstEntry = Int32(ACL_FIRST_ENTRY.rawValue)
                precondition(acl_get_entry(acl, firstEntry, &entry) != 0, "Unexpected ACL on the copy")
            } else {
                precondition(errno == ENOENT, "Could not verify that the copy has no ACL")
            }
        }
    }

    private static func addACL(_ rule: String, to url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/chmod")
        process.arguments = ["+a", rule, url.path]
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0, "Could not set test ACL")
    }

    private static func checkBatchDestination(in directory: URL) throws {
        let manager = FileManager.default
        let firstFolder = directory.appendingPathComponent("First", isDirectory: true)
        let secondFolder = directory.appendingPathComponent("Second", isDirectory: true)
        let destination = directory.appendingPathComponent("Batch", isDirectory: true)
        for folder in [firstFolder, secondFolder, destination] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        }

        let first = firstFolder.appendingPathComponent("Photo.jpg")
        let second = secondFolder.appendingPathComponent("Photo.jpg")
        let existing = destination.appendingPathComponent("Photo_compressed.jpg")
        let existingData = Data("Existing file".utf8)
        try existingData.write(to: existing)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: existing.path)

        for (index, source) in [first, second].enumerated() {
            let original = Data("Original \(index)".utf8)
            let compressed = Data("Compressed \(index)".utf8)
            try original.write(to: source)
            try manager.setAttributes([.posixPermissions: 0o440], ofItemAtPath: source.path)
            let input = try FileStorageService.readInput(source, as: .jpeg)
            let copy = try FileStorageService.saveCompressedCopy(
                input.replacingData(with: compressed), from: CompressionFile(source)!, in: destination
            )
            precondition(copy == destination.appendingPathComponent("Photo (\(index + 2))_compressed.jpg"))
            try checkFile(copy, data: compressed, mode: 0o400)
            try checkFile(source, data: original, mode: 0o440)
        }
        try checkFile(existing, data: existingData, mode: 0o600)
    }

    private static func checkConcurrentCopies(in directory: URL) async throws {
        let source = directory.appendingPathComponent("Concurrent.jpg")
        let firstCopy = directory.appendingPathComponent("Concurrent_compressed.jpg")
        let originalData = Data("original".utf8)
        let existingCopy = Data("existing".utf8)
        try originalData.write(to: source)
        try existingCopy.write(to: firstCopy)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: firstCopy.path)

        let file = CompressionFile(source)!
        let input = try FileStorageService.readInput(source, as: .jpeg)
        let contents = input.replacingData(with: Data("compressed".utf8))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 1...4 {
                group.addTask { try FileStorageService.saveCompressedCopy(contents, from: file) }
            }
            try await group.waitForAll()
        }

        try checkFile(firstCopy, data: existingCopy, mode: 0o600)
        for number in 2...5 {
            let copy = directory.appendingPathComponent("Concurrent (\(number))_compressed.jpg")
            try checkFile(copy, data: contents.data, mode: 0o600)
        }
    }

    private static func checkFile(_ url: URL, data: Data, mode: Int) throws {
        let stored = try Data(contentsOf: url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        precondition(stored == data, "Unexpected file contents for \(url.lastPathComponent)")
        precondition(attributes[.posixPermissions] as? Int == mode, "Unexpected permissions for \(url.lastPathComponent)")
    }
}

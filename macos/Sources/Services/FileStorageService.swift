import Darwin
import Foundation

// Keep the permission metadata private to the service that reads and writes it.
struct FileContents: Sendable {
    let data: Data
    fileprivate let copyPermissions: mode_t

    func replacingData(with data: Data) -> Self {
        Self(data: data, copyPermissions: copyPermissions)
    }
}

enum FileStorageService {
    enum InputError: LocalizedError {
        case unreadable
        case inputTooLarge(CompressionFile.Format)

        var errorDescription: String? {
            switch self {
            case .unreadable: "This file could not be opened for reading."
            case .inputTooLarge(let format): format.inputLimitMessage
            }
        }
    }

    static func readInput(_ url: URL, as format: CompressionFile.Format) throws -> FileContents {
        let inputByteLimit = format.inputByteLimit
        let descriptor = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { throw InputError.unreadable }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }

        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw InputError.unreadable
        }
        guard info.st_size <= inputByteLimit else { throw InputError.inputTooLarge(format) }

        // Bound the read even if the file grows after the size check.
        guard let data = try? file.read(upToCount: inputByteLimit + 1) else {
            throw InputError.unreadable
        }
        guard data.count <= inputByteLimit else { throw InputError.inputTooLarge(format) }
        let permissions = info.st_mode & (canRetainWritePermission(descriptor) ? 0o600 : 0o400)
        return FileContents(data: data, copyPermissions: permissions)
    }

    private static func canRetainWritePermission(_ descriptor: Int32) -> Bool {
        guard let acl = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else {
            return errno == ENOENT || errno == ENOTSUP
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }

        // Preserve write restrictions conservatively without copying ACL grants.
        var entry: acl_entry_t?
        var index = Int32(ACL_FIRST_ENTRY.rawValue)
        while acl_get_entry(acl, index, &entry) == 0 {
            guard let entry else { return false }
            index = Int32(ACL_NEXT_ENTRY.rawValue)
            var tag = ACL_UNDEFINED_TAG
            guard acl_get_tag_type(entry, &tag) == 0 else { return false }
            if tag != ACL_EXTENDED_DENY { continue }
            var permissions: acl_permset_t?
            guard acl_get_permset(entry, &permissions) == 0, let permissions,
                  acl_get_perm_np(permissions, ACL_WRITE_DATA) == 0,
                  acl_get_perm_np(permissions, ACL_APPEND_DATA) == 0 else { return false }
        }
        return errno == EINVAL
    }

    static func saveCopy(_ contents: FileContents, from source: CompressionFile, to destination: URL) throws {
        let url = source.url
        let resolvedSource = url.standardizedFileURL.resolvingSymlinksInPath()
        let resolvedDestination = destination.standardizedFileURL.resolvingSymlinksInPath()
        let sourceID = try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let destinationID = try? destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        guard resolvedSource != resolvedDestination, sourceID?.isEqual(destinationID) != true else {
            throw SaveError.wouldReplaceOriginal
        }
        do {
            try Self.withPrivateStagedCopy(contents, in: destination.deletingLastPathComponent()) { staged in
                try Self.publish(staged, at: destination, replacingExisting: true)
            }
        } catch let error as SaveError {
            throw error
        } catch {
            throw SaveError.saveFailed
        }
    }

    private static func compressedCopyName(for source: CompressionFile, number: Int) -> String {
        let url = source.url
        let format = source.format
        let base = url.deletingPathExtension().lastPathComponent
        let originalExtension = url.pathExtension
        let useDefaultExtension = originalExtension.isEmpty || (format == .png && originalExtension.lowercased() != "png")
        let fileExtension = useDefaultExtension ? format.copyExtension : originalExtension
        let suffix = number == 1 ? "" : " (\(number))"
        return "\(base)\(suffix)_compressed.\(fileExtension)"
    }

    static func suggestedCopyName(for source: CompressionFile) -> String {
        let directory = source.url.deletingLastPathComponent()
        var number = 1
        while true {
            let name = compressedCopyName(for: source, number: number)
            let candidate = directory.appendingPathComponent(name, isDirectory: false)
            if !FileManager.default.fileExists(atPath: candidate.path) { return name }
            number += 1
        }
    }

    @discardableResult
    static func saveCompressedCopy(
        _ contents: FileContents, from source: CompressionFile, in directory: URL? = nil
    ) throws -> URL {
        let directory = directory ?? source.url.deletingLastPathComponent()
        return try Self.withPrivateStagedCopy(contents, in: directory) { staged in
            var copy = 1
            while true {
                let name = compressedCopyName(for: source, number: copy)
                let destination = directory.appendingPathComponent(name, isDirectory: false)
                do {
                    try Self.publish(staged, at: destination, replacingExisting: false)
                    return destination
                } catch let error as POSIXError where error.code == .EEXIST {
                    copy += 1
                }
            }
        }
    }

    private static func withPrivateStagedCopy<Result>(
        _ contents: FileContents, in destinationDirectory: URL, publish: (URL) throws -> Result
    ) throws -> Result {
        let fileManager = FileManager.default
        let stagingDirectory = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: destinationDirectory, create: true
        )
        defer { try? fileManager.removeItem(at: stagingDirectory) }
        let directoryDescriptor = stagingDirectory.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard directoryDescriptor >= 0 else { throw SaveError.permissionsFailed }
        defer { close(directoryDescriptor) }
        try setPrivatePermissions(0o700, on: directoryDescriptor)

        let staged = stagingDirectory.appendingPathComponent("Output")
        let descriptor = staged.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        }
        guard descriptor >= 0 else { throw SaveError.saveFailed }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        try setPrivatePermissions(contents.copyPermissions, on: descriptor)
        try handle.write(contentsOf: contents.data)
        try handle.close()
        return try publish(staged)
    }

    private static func setPrivatePermissions(_ permissions: mode_t, on descriptor: Int32) throws {
        // An inherited ACL can grant access independently of the POSIX mode.
        try clearExtendedACL(descriptor)
        var info = stat()
        guard fchmod(descriptor, permissions) == 0,
              fstat(descriptor, &info) == 0,
              info.st_mode & 0o777 == permissions else {
            throw SaveError.permissionsFailed
        }
    }

    private static func clearExtendedACL(_ descriptor: Int32) throws {
        guard let inherited = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else {
            if errno == ENOENT || errno == ENOTSUP { return }
            throw SaveError.permissionsFailed
        }
        acl_free(UnsafeMutableRawPointer(inherited))
        guard let empty = acl_init(0) else { throw SaveError.permissionsFailed }
        defer { acl_free(UnsafeMutableRawPointer(empty)) }
        guard acl_set_fd_np(descriptor, empty, ACL_TYPE_EXTENDED) == 0 else {
            throw SaveError.permissionsFailed
        }
    }

    private static func publish(_ staged: URL, at destination: URL, replacingExisting: Bool) throws {
        let result = staged.withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return EINVAL }
                let status = replacingExisting ? rename(from, to) : renamex_np(from, to, UInt32(RENAME_EXCL))
                return status == 0 ? 0 : errno
            }
        }
        if result != 0 { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO) }
    }

    private enum SaveError: LocalizedError {
        case wouldReplaceOriginal
        case saveFailed
        case permissionsFailed

        var errorDescription: String? {
            switch self {
            case .wouldReplaceOriginal:
                "Choose a different name or location to keep the original file."
            case .saveFailed:
                "The copy could not be saved. Choose a writable location and try again."
            case .permissionsFailed:
                "The copy could not be saved with private file permissions."
            }
        }
    }
}

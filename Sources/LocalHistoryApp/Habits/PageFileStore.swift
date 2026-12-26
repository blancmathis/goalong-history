#if os(macOS)
import Darwin
import Foundation
import LocalHistoryCore

/// What a page writes whole: a version, and a check of its content.
protocol PageBook: Codable, Equatable {
    static var current: Int { get }
    var version: Int { get set }
    var isValid: Bool { get }
    init()
}

/// One small file of a page in its own folder of LocalHistory (`Habits/`, `Goals/`). Owner only, no symbolic link
/// followed, written in one step; the copy before the last write stays beside it. A file that cannot be read is set
/// aside under another name, never deleted.
struct PageFileStore<Book: PageBook> {
    private struct Version: Decodable { let version: Int }
    enum Failure: Error, Equatable {
        /// The disk or its rights refused: nothing was changed.
        case storage
        /// Written by a later Goalong: left as it is, and not written over.
        case newer
        case invalid
    }
    /// Which copy was read.
    enum Origin: Equatable {
        case file, none
        /// The file was damaged and set aside; its previous copy was read, or there was none.
        case previous, lost
    }

    let directory: URL
    /// « habits » for `habits.json`.
    let name: String
    static var maximumBytes: Int { 4 * 1024 * 1024 }

    /// The channel's own folder: `LocalHistory-Dev` in Goalong Dev.
    static func standard(folder: String, name: String) -> Self {
        Self(directory: GoalongBuildChannel.current.dataRoot(base: GoalongBuildChannel.applicationSupportBase).appendingPathComponent(folder),
             name: name)
    }

    private var fileName: String { name + ".json" }
    private var previousName: String { name + ".previous.json" }

    func load() throws -> (book: Book, origin: Origin) {
        guard let folder = try open(create: false) else { return (Book(), .none) }
        defer { close(folder) }
        let data = try read(fileName, folder)
        if let data, let book = try decode(data) { return (book, .file) }
        if data != nil { try setAside(fileName, folder) }
        // No file at all: only a write cut in the middle leaves a previous copy alone.
        if let data = try read(previousName, folder), let book = try decode(data) { return (book, .previous) }
        return (Book(), data == nil ? .none : .lost)
    }

    func save(_ book: Book) throws {
        guard book.isValid, book.version == Book.current else { throw Failure.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(book)
        guard data.count <= Self.maximumBytes, let folder = try open(create: true) else { throw Failure.invalid }
        defer { close(folder) }
        if let old = try read(fileName, folder) {
            // Never over a file of a later version, nor over one that was not read.
            guard try decode(old) != nil else { throw Failure.storage }
            if old != data { try write(old, previousName, folder) } else { return }
        }
        try write(data, fileName, folder)
    }

    /// Nil: damaged. A later version is not damaged.
    private func decode(_ data: Data) throws -> Book? {
        guard let version = try? JSONDecoder().decode(Version.self, from: data).version else { return nil }
        if version > Book.current { throw Failure.newer }
        guard let book = try? JSONDecoder().decode(Book.self, from: data), book.isValid else { return nil }
        return book
    }

    // MARK: Disk

    private func open(create: Bool) throws -> Int32? {
        guard directory.isFileURL, directory.path.hasPrefix("/"), !directory.pathComponents.contains("..") else { throw Failure.storage }
        var fd = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.storage }
        for part in directory.pathComponents.dropFirst() {
            var next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if next < 0, errno == ENOENT {
                guard create else { close(fd); return nil }
                guard mkdirat(fd, part, 0o700) == 0 || errno == EEXIST else { close(fd); throw Failure.storage }
                next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            close(fd)
            guard next >= 0 else { throw Failure.storage }
            fd = next
        }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { close(fd); throw Failure.storage }
        return fd
    }

    private func read(_ file: String, _ folder: Int32) throws -> Data? {
        let fd = openat(folder, file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw Failure.storage }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_size <= Self.maximumBytes else { throw Failure.storage }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0, data.count + count <= Self.maximumBytes else { throw Failure.storage }
            if count == 0 { return data }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    private func write(_ data: Data, _ file: String, _ folder: Int32) throws {
        let temporary = ".page-" + UUID().uuidString
        let fd = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.storage }
        defer { close(fd); unlinkat(folder, temporary, 0) }
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw Failure.storage }
                offset += count
            }
        }
        guard fsync(fd) == 0, renameat(folder, temporary, folder, file) == 0, fsync(folder) == 0 else { throw Failure.storage }
    }

    /// « habits.damaged-1798313400.json »: another name if that one exists.
    private func setAside(_ file: String, _ folder: Int32) throws {
        let stamp = Int(Date().timeIntervalSince1970) // wall: a name, not a measure
        for index in 0..<20 {
            let target = "\(name).damaged-\(stamp)\(index == 0 ? "" : "-\(index)").json"
            if renameatx_np(folder, file, folder, target, UInt32(RENAME_EXCL)) == 0 { fsync(folder); return }
            guard errno == EEXIST else { throw Failure.storage }
        }
        throw Failure.storage
    }
}
#endif

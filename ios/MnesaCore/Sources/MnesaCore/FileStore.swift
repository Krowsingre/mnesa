import Foundation

/// The file operations a store needs, so tests can make any of them fail.
public protocol FileAccess: Sendable {
    func exists(_ url: URL) -> Bool
    func read(_ url: URL) throws -> Data
    func write(_ data: Data, to url: URL) throws
    /// Replaces `destination` in one step.
    func rename(_ source: URL, to destination: URL) throws
}

public struct DiskFiles: FileAccess {
    public init() {}
    public func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    public func read(_ url: URL) throws -> Data { try Data(contentsOf: url) }
    public func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        // Readable after the first unlock, so a locked phone does not look like a missing file.
        try data.write(to: url, options: .completeFileProtectionUntilFirstUserAuthentication)
        #else
        try data.write(to: url)
        #endif
    }
    public func rename(_ source: URL, to destination: URL) throws {
        guard Foundation.rename(source.path, destination.path) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
    }
}

public enum LoadResult<Value: Sendable>: Sendable {
    case empty
    case loaded(Value)
    /// The main file was damaged or missing, and the previous valid copy was used.
    case recovered(Value)
    /// Neither copy could be read. The damaged file is kept beside the original.
    case damaged
    /// The phone has not been unlocked since it restarted. Try again later.
    case locked
}

/// One versioned JSON file with a checksum and the previous valid copy.
public struct FileStore<Value: Codable & Sendable>: Sendable {
    /// Turns the JSON of one version into the JSON of the next.
    public typealias Migration = @Sendable (Any) throws -> Any

    struct Header: Codable { var schema: Int; var checksum: String }
    enum Problem: Error { case checksum, version, verification }

    public let url: URL
    let version: Int
    let migrations: [Int: Migration]
    let files: any FileAccess

    public var backupURL: URL { url.appendingPathExtension("previous") }
    var temporaryURL: URL { url.appendingPathExtension("new") }
    var damagedURL: URL { url.appendingPathExtension("damaged") }

    public init(url: URL, version: Int, migrations: [Int: Migration] = [:], files: any FileAccess = DiskFiles()) {
        self.url = url
        self.version = version
        self.migrations = migrations
        self.files = files
    }

    /// Line one is the header, line two the value.
    func encode(_ value: Value) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = try encoder.encode(value)
        return try encoder.encode(Header(schema: version, checksum: Self.checksum(body))) + Data("\n".utf8) + body
    }

    func decode(_ data: Data) throws -> Value {
        guard let newline = data.firstIndex(of: 0x0A) else { throw Problem.checksum }
        let header = try JSONDecoder().decode(Header.self, from: Data(data[..<newline]))
        var body = Data(data[data.index(after: newline)...])
        guard header.checksum == Self.checksum(body) else { throw Problem.checksum }
        guard header.schema <= version else { throw Problem.version }
        if header.schema < version {
            var json = try JSONSerialization.jsonObject(with: body)
            for step in header.schema..<version {
                guard let migrate = migrations[step] else { throw Problem.version }
                json = try migrate(json)
            }
            body = try JSONSerialization.data(withJSONObject: json)
        }
        return try JSONDecoder().decode(Value.self, from: body)
    }

    /// FNV-1a. It detects damage, not tampering.
    static func checksum(_ data: Data) -> String {
        String(data.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, radix: 16)
    }

    /// Writes and checks a new file before it replaces the old one, which becomes the backup.
    public func save(_ value: Value) throws {
        let data = try encode(value)
        try files.write(data, to: temporaryURL)
        guard try files.read(temporaryURL) == data else { throw Problem.verification }
        if files.exists(url), let current = try? files.read(url), (try? decode(current)) != nil {
            let staged = backupURL.appendingPathExtension("new")
            try files.write(current, to: staged)
            try files.rename(staged, to: backupURL)
        }
        try files.rename(temporaryURL, to: url)
    }

    public func load() -> LoadResult<Value> {
        let hasMain = files.exists(url), hasBackup = files.exists(backupURL)
        guard hasMain || hasBackup else { return .empty }
        if hasMain {
            do {
                let data = try files.read(url)
                if let value = try? decode(data) { return .loaded(value) }
                try? files.write(data, to: damagedURL)
            } catch where Self.isLocked(error) {
                return .locked
            } catch {}
        }
        do {
            return .recovered(try decode(files.read(backupURL)))
        } catch {
            return Self.isLocked(error) ? .locked : .damaged
        }
    }

    static func isLocked(_ error: any Error) -> Bool {
        (error as? CocoaError)?.code == .fileReadNoPermission
    }
}

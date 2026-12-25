import Foundation

public struct PendingAlert: Equatable, Sendable {
    public var id: String
    public var fingerprint: String
    public init(id: String, fingerprint: String) {
        self.id = id
        self.fingerprint = fingerprint
    }
}

public struct DeliveredAlert: Equatable, Sendable {
    public var requestID: String
    public var date: Date
    public init(requestID: String, date: Date) {
        self.requestID = requestID
        self.date = date
    }
}

/// The only way the engine reaches iOS notifications.
public protocol NotificationGateway: Sendable {
    func isAllowed() async -> Bool
    /// Shows the system question the first time, and does nothing after that.
    func askIfNeeded() async
    /// Adds a request, or replaces the pending one with the same ID.
    func add(_ request: ScheduledRequest) async throws
    /// What iOS really holds. An `add` that returned is not proof.
    func pending() async -> [PendingAlert]
    func delivered() async -> [DeliveredAlert]
    func removePending(ids: [String]) async
    func removeDelivered(ids: [String]) async
}

extension ScheduledRequest {
    /// Tells two versions of a request with the same ID apart.
    public var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var parts = [try? encoder.encode(content), try? encoder.encode(trigger)]
        if followsClock == true { parts.append(Data("clock".utf8)) }
        return FileStore<Int>.checksum(parts.reduce(Data()) { $0 + ($1 ?? Data()) })
    }
}

/// For previews and tests of the screens: nothing is scheduled, and the app says so.
public struct NoNotifications: NotificationGateway {
    struct Unavailable: Error {}
    public init() {}
    public func isAllowed() async -> Bool { false }
    public func askIfNeeded() async {}
    public func add(_ request: ScheduledRequest) async throws { throw Unavailable() }
    public func pending() async -> [PendingAlert] { [] }
    public func delivered() async -> [DeliveredAlert] { [] }
    public func removePending(ids: [String]) async {}
    public func removeDelivered(ids: [String]) async {}
}
